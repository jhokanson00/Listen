import AppKit
import CoreAudio
import ListenKit

/// Pauses whatever is playing (Spotify in a browser, Music, a YouTube tab…) while you
/// dictate and resumes it afterwards.
///
/// Only acts when a media app (MediaApps) is audibly playing (ProcessTap), and checks
/// every step by listening again:
/// 1. Press that app's own Pause control (PlayerControls): it can't reach the wrong app.
/// 2. Otherwise press the Play/Pause key. macOS sends it to its "Now Playing" app, which
///    another app can claim, so if the music keeps playing Listen presses it again to undo.
/// 3. Otherwise silence the output with a muted tap (Silencer) until you finish.
/// Needs Accessibility (controls and key) and System Audio Recording (measuring, muting).
@MainActor
final class MediaPauser {
    private enum Paused {
        case control(PlayerControls.Control)
        case key(objects: [AudioObjectID])
    }

    private var paused: Paused?
    private var silencer: Silencer?
    private var work: Task<Void, Never>?
    /// What the last pause attempt saw and did, for the test log. No audio or text.
    private(set) var lastDecision = "not run"

    /// Call when recording starts.
    func pause() {
        guard Settings.pauseMedia, work == nil, paused == nil, silencer == nil, Paster.allowed else {
            lastDecision = "skipped: setting \(Settings.pauseMedia), busy \(work != nil || paused != nil || silencer != nil), accessibility \(Paster.allowed)"
            return
        }
        let playing = AudioProcesses.playing().filter { MediaApps.isMedia(bundleID: $0.bundleID) }
        lastDecision = "media apps making sound: \(playing.count)"
        guard !playing.isEmpty else { return }
        let objects = playing.map(\.object)
        let bundleIDs = playing.compactMap(\.bundleID)

        work = Task {
            let before = await ProcessTap.measure(objects)
            note(String(format: ", peak %.3f", before.peak) + (before.failure.map { " (\($0))" } ?? ""))
            guard before.peak > ProcessTap.threshold, !Task.isCancelled else { return }
            // Paused means much quieter than before, not silent: another app may still play.
            let quiet = max(ProcessTap.threshold, before.peak * 0.25)

            // 1. The playing app's own Pause control.
            let control = await Task.detached(priority: .userInitiated) { PlayerControls.pauseControl(for: bundleIDs) }.value
            if let control, !Task.isCancelled {
                control.press()
                paused = .control(control)
                if await listensQuiet(objects, below: quiet, after: "pressed \(control.app)'s Pause") { return }
                guard !Task.isCancelled else { return }
                // Something else is still playing. Leave this one paused and silence the rest.
            } else {
                // 2. The Play/Pause key.
                guard !Task.isCancelled else { return }
                Self.pressPlayPause()
                paused = .key(objects: objects)
                if await listensQuiet(objects, below: quiet, after: "pressed Play/Pause") { return }
                guard !Task.isCancelled else { return }
                Self.pressPlayPause()  // It reached some other app: undo that.
                paused = nil
                note(", key went elsewhere: pressed again")
            }

            // 3. Silence the output until the dictation ends.
            let method = Settings.muteMethod
            let started = await Silencer.start(method)
            guard let started else { note(", mute \(method.rawValue) timed out"); return }
            if Task.isCancelled { started.stop(); return }
            if let failure = started.failure {
                started.stop()
                note(", mute \(method.rawValue) failed: \(failure)")
                return
            }
            silencer = started
            note(", muted (method \(method.rawValue))")
        }
    }

    /// Waits for the player to react, then measures again. True if it went quiet.
    private func listensQuiet(_ objects: [AudioObjectID], below quiet: Float, after action: String) async -> Bool {
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return false }
        let after = await ProcessTap.measure(objects)
        note(String(format: ", %@, then peak %.3f", action, after.peak))
        return after.peak <= quiet
    }

    /// Call when the dictation is pasted or cancelled.
    func resume() {
        work?.cancel()
        work = nil
        silencer?.stop()
        silencer = nil
        guard let paused else { return }
        self.paused = nil
        switch paused {
        case .control(let control):
            // The control now reads "Play" unless you started the music again yourself.
            if !control.label.hasPrefix("pause") { control.press() }
        case .key(let objects):
            // The key toggles, so press it only if the music is still paused.
            Task {
                let now = await ProcessTap.measure(objects)
                if now.peak <= ProcessTap.threshold { Self.pressPlayPause() }
            }
        }
    }

    /// Call when Listen quits: unmute and restart the music without waiting.
    func releaseNow() {
        work?.cancel()
        work = nil
        silencer?.stop()
        silencer = nil
        switch paused {
        case .control(let control): if !control.label.hasPrefix("pause") { control.press() }
        case .key: Self.pressPlayPause()
        case nil: break
        }
        paused = nil
    }

    private func note(_ text: String) {
        guard !Task.isCancelled else { return }
        lastDecision += text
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
