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
/// 3. Silence whatever still plays with a muted tap (Silencer) until you finish.
/// Resuming follows the same rules as pausing: the control's label, or the same "still
/// paused" level.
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
        /// `flips`: the control's label turned from "Pause" to "Play" when pressed, so
        /// reading it later says whether the music is still paused.
        case control(PlayerControls.Control, player: Player, quiet: Float, flips: Bool)
        /// `verified` stays false until Listen has heard whether the key reached `player`.
        case key(player: Player, quiet: Float, verified: Bool, pressedAt: ContinuousClock.Instant)
    }

    /// A resume that hasn't pressed anything yet can be taken over by the next dictation.
    private final class Resuming {
        let state: Paused
        var task: Task<Void, Never>?
        /// Set before pressing: from then on the music may be starting again.
        var pressed = false

        init(_ state: Paused) { self.state = state }
    }

    /// How much quieter than before counts as paused. A paused player is silent; a tenth
    /// leaves room for a quiet second tab in the same browser.
    private static let pausedRatio: Float = 0.1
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
        // A dictation started while the last one's resume was still waiting: the music
        // is still paused, so keep it that way instead of looking for it again.
        if let pending = resuming {
            pending.task?.cancel()
            resuming = nil
            if !pending.pressed {
                paused = pending.state
                lastDecision = "kept paused from the last dictation, "
            }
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

        // 1. A playing app's own Pause control.
        if !alreadyPaused {
            let candidates = playing.map(\.player)
            let found = await Self.offMain { () -> (Int, PlayerControls.Control)? in
                for (index, player) in candidates.enumerated() {
                    if let app = player.app, let control = PlayerControls.find(.pause, inApp: app, front: front) {
                        return (index, control)
                    }
                }
                return nil
            }
            guard !Task.isCancelled else { return }
            if let found {
                let (index, control) = found
                let target = playing[index]
                // Recorded before pressing, so a dictation that ends meanwhile still resumes.
                paused = .control(control, player: target.player, quiet: Self.quiet(target.peak), flips: true)
                _ = await Self.offMain { control.press() }
                if !(await wentQuiet([target], after: "pressed \(control.app)'s Pause")).isEmpty {
                    let label = await Self.offMain { control.label }
                    guard !Task.isCancelled else { return }
                    paused = .control(control, player: target.player, quiet: Self.quiet(target.peak),
                                      flips: label.map { !$0.hasPrefix("pause") } ?? false)
                    playing.remove(at: index)
                } else {
                    guard !Task.isCancelled else { return }
                    // Something else's Pause button. Put it back if the press changed it.
                    let label = await Self.offMain { control.label }
                    guard !Task.isCancelled else { return }
                    if let label, !label.hasPrefix("pause") { _ = await Self.offMain { control.press() } }
                    guard !Task.isCancelled else { return }
                    paused = nil
                    note(", not the music: pressed again")
                }
            }
        }

        // 2. The Play/Pause key.
        if !alreadyPaused, paused == nil {
            guard !Task.isCancelled else { return }
            let first = playing[0]
            Self.pressPlayPause()
            paused = .key(player: first.player, quiet: Self.quiet(first.peak), verified: false, pressedAt: .now)
            let stopped = await wentQuiet(playing, after: "pressed Play/Pause")
            guard !Task.isCancelled else { return }
            if let index = stopped.first {
                let target = playing[index]
                paused = .key(player: target.player, quiet: Self.quiet(target.peak), verified: true, pressedAt: .now)
                playing.remove(at: index)
            } else {
                Self.pressPlayPause()  // It reached some other app: undo that.
                paused = nil
                note(", key went elsewhere: pressed again")
            }
        }

        // 3. Silence whatever still plays until the dictation ends.
        guard !playing.isEmpty else { return }
        let started = await Silencer.start()
        guard let started else { note(", mute timed out"); return }
        if Task.isCancelled { started.stop(); return }
        if let failure = started.failure {
            started.stop()
            note(", mute failed: \(failure)")
            return
        }
        silencer = started
        note(", muted")
    }

    /// Waits for the players to react, then listens again. The indices of those that went
    /// quiet; none if the dictation ended meanwhile.
    private func wentQuiet(_ players: [(player: Player, peak: Float)], after action: String) async -> [Int] {
        try? await Task.sleep(for: Self.reaction)
        guard !Task.isCancelled else { return [] }
        let levels = await Self.measure(players.map(\.player), for: Self.checkListen)
        guard !Task.isCancelled else { return [] }
        note(", \(action), then " + Self.describe(players.map(\.player), levels))
        return players.indices.filter { levels[$0].peak <= Self.quiet(players[$0].peak) }
    }

    /// Call when the dictation is pasted or cancelled.
    func resume() {
        work?.cancel()
        work = nil
        silencer?.stop()
        silencer = nil
        guard let paused else { return }
        self.paused = nil
        let pending = Resuming(paused)
        pending.task = Task { await restart(pending) }
        resuming = pending
    }

    /// Starts the music again if it's still paused. pause() cancels this when the next
    /// dictation starts first, so it checks for that before every press.
    private func restart(_ pending: Resuming) async {
        defer { if resuming === pending { resuming = nil } }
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

        case .control(let control, let player, let quiet, let flips):
            // A moment's wait, so a dictation started straight away keeps the music paused.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            if flips, let label = await Self.offMain({ control.label }) {
                // It reads "Play" unless you started the music again yourself.
                guard !Task.isCancelled, !label.hasPrefix("pause") else { return }
                pending.pressed = true
                if await Self.offMain({ control.press() }) { return }
                guard !Task.isCancelled else { return }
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
        if let pending = resuming {
            pending.task?.cancel()
            resuming = nil
            if !pending.pressed { state = pending.state }
        }
        // The control has a short Accessibility timeout, so this can't hold up quitting.
        switch state {
        case .control(let control, _, _, let flips)?:
            if flips, let label = control.label, label.hasPrefix("pause") { break }  // Playing again.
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

    private static func quiet(_ peak: Float) -> Float { max(ProcessTap.threshold, peak * pausedRatio) }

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
