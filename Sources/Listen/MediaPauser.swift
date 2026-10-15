import AppKit
import CoreAudio
import ListenKit

/// Pauses whatever is playing (Spotify in a browser, Music, a YouTube tab…) while you
/// dictate and resumes it afterwards.
///
/// Only acts on media apps (MediaApps) that are audibly playing, measuring each app on its
/// own (ProcessTap), and checks every step by listening again:
/// 1. Press the playing app's own Pause control (PlayerControls), native players before
///    browsers: it can't reach the wrong app. If the sound doesn't stop, it was the wrong
///    control, so Listen presses it again to put it back.
/// 2. Otherwise press the Play/Pause key. macOS sends it to its "Now Playing" app, which
///    another app can claim, so if nothing went quiet Listen presses it again to undo.
/// 3. Silence whatever still plays with a muted tap (Silencer) until you finish. The tap
///    starts alongside steps 1 and 2 and is lifted if they pause everything, so music they
///    miss isn't heard for the second or two their checks take. It covers every app
///    playing to the output, so other sounds are muted for that moment too.
/// Resuming follows the same rules as pausing: the control's label, if it reads
/// differently from while the music played, or the same "still paused" level.
/// Needs Accessibility (controls and key) and System Audio Recording (measuring, muting).
@MainActor
final class MediaPauser {
    /// One app that's playing, with all its audio processes: a browser's tabs share one.
    struct Player: Sendable {
        let objects: [AudioObjectID]
        /// The app to look for controls in; nil for WebKit's shared audio process (Safari).
        let app: String?
        let name: String

        var native: Bool { app.map { !MediaApps.isBrowser(bundleID: $0) } ?? false }
    }

    private enum Paused {
        /// `playingLabel`: what the control said while the music played, kept only if
        /// pressing it changes that ("Pause" to "Play"). Reading it later then says whether
        /// the music is still paused: it is unless the label reads as it did while playing.
        /// nil means listen instead.
        case control(PlayerControls.Control, player: Player, quiet: Float, playingLabel: String?)
        /// `verified` stays false until Listen has heard whether the key reached `player`.
        case key(player: Player, quiet: Float, verified: Bool, pressedAt: ContinuousClock.Instant)
    }

    /// A resume that hasn't pressed anything yet can be taken over by the next dictation.
    /// Once it has, nothing cancels it: the next dictation waits for it to finish instead,
    /// so none of its presses can land on that dictation.
    private final class Resuming {
        let state: Paused
        var task: Task<Void, Never>?
        /// Set before pressing: from then on the music may be starting again. The resume
        /// then waits for the player to react before it finishes.
        var pressed = false

        init(_ state: Paused) { self.state = state }
    }

    /// How much quieter than before counts as paused, for a native player: a paused one is
    /// silent, so a tenth is plenty.
    private static let pausedRatio: Float = 0.1
    /// The same for a browser, whose tabs share one measurement (and Safari's, all of
    /// WebKit's): another tab playing more quietly mustn't hide that the music paused.
    private static let sharedPausedRatio: Float = 0.25
    private static let firstListen = Duration.milliseconds(300)
    /// Players take a moment to stop.
    private static let reaction = Duration.milliseconds(400)
    /// Long enough that a pause between sentences in a video or podcast isn't taken for a
    /// paused player.
    private static let checkListen = Duration.milliseconds(600)
    /// Likewise, so a gap in music you restarted yourself isn't taken for it still being
    /// paused, which would pause it again.
    private static let resumeListen = Duration.milliseconds(500)

    private var paused: Paused?
    private var silencer: Silencer?
    private var work: Task<Void, Never>?
    private var resuming: Resuming?
    /// What the last pause attempt saw and did, for the test log. No audio or text.
    private(set) var lastDecision = "not run"

    /// Call when recording starts. `front` is the app you're typing in.
    func pause(front: pid_t?) {
        guard Settings.pauseMedia, work == nil, paused == nil, silencer == nil, Paster.allowed else {
            lastDecision = "skipped: setting \(Settings.pauseMedia), busy \(work != nil || paused != nil || silencer != nil), accessibility \(Paster.allowed)"
            return
        }
        lastDecision = ""
        if let pending = resuming {
            if pending.pressed {
                // The last dictation's resume has started pressing, so the music may be
                // starting again. Let it finish, then look afresh. Cancelled now, a press
                // that failed would leave the music paused with nothing to restart it, or
                // its fallback key could land after this dictation had listened. It ends
                // only once the player has had time to start again after its press.
                lastDecision = "waited for the last dictation's resume, "
                work = Task {
                    await pending.task?.value
                    guard !Task.isCancelled else { return }
                    let players = Self.players()
                    note("media apps making sound: \(players.count)")
                    guard !players.isEmpty else { return }
                    await silence(players, front: front, alreadyPaused: false)
                }
                return
            }
            // A dictation started while the last one's resume was still waiting: the music
            // is still paused, so keep it that way instead of looking for it again.
            pending.task?.cancel()
            resuming = nil
            paused = pending.state
            lastDecision = "kept paused from the last dictation, "
        }
        let players = Self.players()
        lastDecision += "media apps making sound: \(players.count)"
        guard !players.isEmpty else { return }
        let alreadyPaused = paused != nil
        work = Task { await silence(players, front: front, alreadyPaused: alreadyPaused) }
    }

    private func silence(_ players: [Player], front: pid_t?, alreadyPaused: Bool) async {
        let levels = await Self.measure(players, for: Self.firstListen)
        note(", " + Self.describe(players, levels))
        // Loudest first, but native players before browsers: their controls are menu items,
        // while a web page's Pause button may belong to something else.
        var playing = zip(players, levels.map(\.peak))
            .filter { $0.1 > ProcessTap.threshold }
            .sorted { ($0.0.native ? 1 : 0, $0.1) > ($1.0.native ? 1 : 0, $1.1) }
            .map { (player: $0.0, peak: $0.1) }
        guard !playing.isEmpty, !Task.isCancelled else { return }

        // 3 starts now, while 1 and 2 are pressed and checked: if they miss, the music
        // would otherwise play out loud (into the microphone, on speakers) for the second
        // or two their checks take. Paused music is silent anyway.
        // The checks still hear the muted apps: a muted tap silences only what reaches the
        // output, not what other taps hear. On a Mac where SoloVolume keeps its own muted
        // tap on the same apps, Listen's measuring taps read peaks of 0.4 to 0.99 in the
        // test log, so a pause that failed can't pass for one that worked.
        async let muting = mute()
        if !alreadyPaused { playing = await pausePlayers(playing, front: front) }
        let problem = await muting
        guard !Task.isCancelled else { return }
        if playing.isEmpty {
            // Everything paused, so nothing needs muting after all.
            if let silencer {
                self.silencer = nil
                silencer.stopInBackground()
            }
        } else {
            note(problem.map { ", mute \($0)" } ?? ", muted")
        }
    }

    /// Steps 1 and 2. Returns the players still playing; check for cancellation after.
    private func pausePlayers(_ playing: [(player: Player, peak: Float)], front: pid_t?) async
        -> [(player: Player, peak: Float)] {
        var playing = playing

        // 1. A playing app's own Pause control.
        let candidates = playing.map(\.player)
        let found = await Self.offMain { () -> (Int, PlayerControls.Control, String?)? in
            for (index, player) in candidates.enumerated() {
                if let app = player.app, let control = PlayerControls.find(.pause, inApp: app, front: front) {
                    return (index, control, control.label)
                }
            }
            return nil
        }
        guard !Task.isCancelled else { return playing }
        if let found {
            let (index, control, before) = found
            let target = playing[index]
            let quiet = Self.quiet(target.peak, target.player)
            // Recorded before pressing, so a dictation that ends meanwhile still resumes: by
            // the label if it's a web player's "Pause" button, which reads "Play" as soon
            // as it's pressed (and there a wrong button is the real risk); otherwise by
            // listening. A "Toggle Playback" item reads the same either way, and a native
            // player's menu item may keep its old title until its menu is opened, so its
            // label counts only once the check below has seen it change.
            let web = MediaApps.isBrowser(bundleID: control.bundleID)
            let changes = web && before.map { MediaApps.isMediaLabel($0, .pause) } == true
            paused = .control(control, player: target.player, quiet: quiet, playingLabel: changes ? before : nil)
            _ = await Self.offMain { control.press() }
            let stopped = !(await wentQuiet([target], after: "pressed \(control.app)'s Pause")).isEmpty
            guard !Task.isCancelled else { return playing }
            let after = await Self.offMain { control.label }
            guard !Task.isCancelled else { return playing }
            if stopped {
                // A control whose label stays the same ("Toggle Playback") can't say later
                // whether the music is still paused, so the resume listens instead.
                let flips = before != nil && after != nil && after != before
                paused = .control(control, player: target.player, quiet: quiet, playingLabel: flips ? before : nil)
                playing.remove(at: index)
            } else {
                // Something else's Pause button, so nothing to resume. Put it back if the
                // press changed it.
                paused = nil
                if let after, !after.hasPrefix("pause") {
                    _ = await Self.offMain { control.press() }
                    note(", not the music: pressed again")
                    // Let that land before the key: if both reach the same browser, it
                    // could take the key first and treat both as Play, leaving the music
                    // paused with nothing to restart it.
                    try? await Task.sleep(for: Self.reaction)
                } else {
                    note(", not the music")
                }
                guard !Task.isCancelled else { return playing }
            }
        }

        // 2. The Play/Pause key.
        guard paused == nil, !Task.isCancelled else { return playing }
        let first = playing[0]
        Self.pressPlayPause()
        paused = .key(player: first.player, quiet: Self.quiet(first.peak, first.player), verified: false, pressedAt: .now)
        let stopped = await wentQuiet(playing, after: "pressed Play/Pause")
        guard !Task.isCancelled else { return playing }
        if let index = stopped.first {
            let target = playing[index]
            paused = .key(player: target.player, quiet: Self.quiet(target.peak, target.player),
                          verified: true, pressedAt: .now)
            playing.remove(at: index)
        } else {
            Self.pressPlayPause()  // It reached some other app: undo that.
            paused = nil
            note(", key went elsewhere: pressed again")
        }
        return playing
    }

    /// Waits for the players to react, then listens again. The indices of those that went
    /// quiet; none if the dictation ended meanwhile.
    private func wentQuiet(_ players: [(player: Player, peak: Float)], after action: String) async -> [Int] {
        try? await Task.sleep(for: Self.reaction)
        guard !Task.isCancelled else { return [] }
        let levels = await Self.measure(players.map(\.player), for: Self.checkListen)
        guard !Task.isCancelled else { return [] }
        note(", \(action), then " + Self.describe(players.map(\.player), levels))
        return players.indices.filter { levels[$0].peak <= Self.quiet(players[$0].peak, players[$0].player) }
    }

    /// Starts the muted tap and keeps it in `silencer` as soon as it runs, so a dictation
    /// that ends meanwhile unmutes at once. Says why it couldn't mute, if it couldn't.
    private func mute() async -> String? {
        guard let started = await Silencer.start() else { return "timed out" }
        if let failure = started.failure {
            started.stopInBackground()
            return "failed: \(failure)"
        }
        // The dictation ended while the tap was starting: resume() has already run.
        guard !Task.isCancelled else { started.stopInBackground(); return nil }
        silencer = started
        return nil
    }

    /// Call when the dictation is pasted or cancelled.
    func resume() {
        work?.cancel()
        work = nil
        if let silencer {
            self.silencer = nil
            silencer.stopInBackground()
        }
        guard let paused else { return }
        self.paused = nil
        let pending = Resuming(paused)
        pending.task = Task { await restart(pending) }
        resuming = pending
    }

    /// Starts the music again if it's still paused. Until it presses, pause() may cancel
    /// this when the next dictation starts first, so it checks for that before pressing;
    /// after that nothing cancels it.
    private func restart(_ pending: Resuming) async {
        await pressIfStillPaused(pending)
        // After any press the player takes a moment to start again. Staying here, still
        // marked as pressed, makes a dictation started meanwhile wait for that too:
        // otherwise it would find nothing playing yet and leave the music to play out loud.
        if pending.pressed { try? await Task.sleep(for: Self.reaction) }
        if resuming === pending { resuming = nil }
    }

    /// Sets `pending.pressed` just before pressing anything, and leaves it set if it did.
    private func pressIfStillPaused(_ pending: Resuming) async {
        switch pending.state {
        case .key(let player, let quiet, let verified, let pressedAt):
            if !verified {
                // Listen hadn't yet heard whether the key reached the music. One more press
                // resumes it, or undoes the toggle in whichever app took the key; you can't
                // have restarted anything yourself that quickly. Not too soon after the
                // first press, though, or the app may take both as one.
                try? await Task.sleep(until: pressedAt + .milliseconds(300))
                guard !Task.isCancelled else { return }
                pending.pressed = true
                Self.pressPlayPause()
                return
            }
            // The key toggles, so press it only if the music is as quiet as when it paused,
            // not if you started it again yourself.
            let now = await ProcessTap.measure(player.objects, for: Self.resumeListen)
            guard !Task.isCancelled, now.peak <= quiet else { return }
            pending.pressed = true
            Self.pressPlayPause()

        case .control(let control, let player, let quiet, let playingLabel):
            // A moment's wait, so a dictation started straight away keeps the music paused.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            if let playingLabel, let label = await Self.offMain({ control.label }) {
                // It reads as it did while playing only if you started the music again.
                guard !Task.isCancelled, label != playingLabel else { return }
                pending.pressed = true
                if await Self.offMain({ control.press() }) { return }
                // The control didn't take the press, so the music is still paused and the
                // next dictation may take it over again.
                pending.pressed = false
            }
            // The control is gone, or its label doesn't say: decide by listening.
            let now = await ProcessTap.measure(player.objects, for: Self.resumeListen)
            guard !Task.isCancelled, now.peak <= quiet else { return }
            pending.pressed = true
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let native = !MediaApps.isBrowser(bundleID: control.bundleID)
            let pressed = await Self.offMain {
                // A web page's other Play buttons could start the wrong thing, so look for
                // Play again only in a native player's menus.
                control.press()
                    || (native && PlayerControls.find(.play, inApp: control.bundleID, front: front)?.press() == true)
            }
            if !pressed { Self.pressPlayPause() }
        }
    }

    /// Call when Listen quits: unmute and restart the music without waiting.
    func releaseNow() {
        work?.cancel()
        work = nil
        silencer?.stop()
        silencer = nil
        var state = paused
        paused = nil
        // A resume that has started pressing is left to finish; one still waiting is done
        // here instead, without the wait.
        if let pending = resuming, !pending.pressed {
            pending.task?.cancel()
            resuming = nil
            state = pending.state
        }
        // The control has a short Accessibility timeout, so this can't hold up quitting.
        switch state {
        case .control(let control, _, _, let playingLabel)?:
            if let playingLabel, let label = control.label, label == playingLabel { break }  // Playing again.
            if !control.press() { Self.pressPlayPause() }
        case .key?: Self.pressPlayPause()
        case nil: break
        }
    }

    private func note(_ text: String) {
        guard !Task.isCancelled else { return }
        lastDecision += text
    }

    // MARK: Measuring

    /// Media apps with an output running, one entry per app.
    private static func players() -> [Player] {
        var players: [Player] = []
        for process in AudioProcesses.playing() {
            guard let id = process.bundleID, MediaApps.isMedia(bundleID: id) else { continue }
            let app = MediaApps.appBundleID(forProcess: id)
            let key = (app ?? "com.apple.WebKit").lowercased()
            if let index = players.firstIndex(where: { ($0.app ?? "com.apple.WebKit").lowercased() == key }) {
                let player = players[index]
                players[index] = Player(objects: player.objects + [process.object], app: player.app, name: player.name)
            } else {
                players.append(Player(objects: [process.object], app: app, name: app ?? id))
            }
        }
        return players
    }

    /// Each player's loudest level over `duration`, measured on its own and all at once.
    nonisolated private static func measure(_ players: [Player], for duration: Duration) async
        -> [(peak: Float, failure: String?)] {
        await withTaskGroup(of: (Int, Float, String?).self) { group in
            for (index, player) in players.enumerated() {
                group.addTask {
                    let level = await ProcessTap.measure(player.objects, for: duration)
                    return (index, level.peak, level.failure)
                }
            }
            var levels = [(peak: Float, failure: String?)](repeating: (0, nil), count: players.count)
            for await (index, peak, failure) in group { levels[index] = (peak, failure) }
            return levels
        }
    }

    /// The level at or below which `player` counts as paused, given how loud it was.
    private static func quiet(_ peak: Float, _ player: Player) -> Float {
        max(ProcessTap.threshold, peak * (player.native ? pausedRatio : sharedPausedRatio))
    }

    private static func describe(_ players: [Player], _ levels: [(peak: Float, failure: String?)]) -> String {
        zip(players, levels).map { player, level in
            player.name + String(format: " %.3f", level.peak) + (level.failure.map { " (\($0))" } ?? "")
        }.joined(separator: ", ")
    }

    /// Runs Accessibility work on a background thread: the other app may be slow to answer.
    nonisolated private static func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await Task.detached(priority: .userInitiated) { work() }.value
    }

    /// The Play/Pause media key, exactly as the keyboard sends it.
    private static func pressPlayPause() {
        let playKey = 16  // NX_KEYTYPE_PLAY
        for (flags, state) in [(0xA00, 0xA), (0xB00, 0xB)] {
            let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags)),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                data1: (playKey << 16) | (state << 8), data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
