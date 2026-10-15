import AppKit
import CoreAudio
import ListenKit

/// Pauses whatever is playing (Spotify in a browser, Music, a YouTube tab…) while you
/// dictate and resumes it afterwards.
///
/// It presses the keyboard's Play/Pause key, which macOS delivers to whichever app it
/// considers "Now Playing", and that isn't always the one you hear (an Electron app can
/// claim it). The key also toggles. So Listen only presses it when a media app (MediaApps)
/// is audible (ProcessTap), then listens again: if the sound stopped, it paused, and
/// Listen presses Play when you finish. If it's still playing, the key went elsewhere:
/// Listen presses it again to undo that and mutes the Mac's sound output until you finish.
/// Needs Accessibility for the key and System Audio Recording for the tap.
@MainActor
final class MediaPauser {
    private var paused = false
    private var muter: OutputMute?
    private var work: Task<Void, Never>?
    /// What the last pause attempt saw and did, for the test log. No audio or text.
    private(set) var lastDecision = "not run"

    /// Call when recording starts.
    func pause() {
        guard Settings.pauseMedia, work == nil, !paused, muter == nil, Paster.allowed else {
            lastDecision = "skipped: setting \(Settings.pauseMedia), busy \(work != nil), accessibility \(Paster.allowed)"
            return
        }
        let playing = Array(Self.mediaPlaying().values)
        lastDecision = "media apps making sound: \(playing.count)"
        guard !playing.isEmpty else { return }
        work = Task {
            let before = await ProcessTap.measure(playing)
            note(String(format: ", peak %.3f", before.peak) + (before.failure.map { " (\($0))" } ?? ""))
            guard before.peak > ProcessTap.threshold, !Task.isCancelled else { return }

            Self.pressPlayPause()
            paused = true
            // Players fade out or take a moment to stop.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let after = await ProcessTap.measure(playing)
            note(String(format: ", pressed Play/Pause, then peak %.3f", after.peak))
            guard after.peak > ProcessTap.threshold, !Task.isCancelled else { return }

            // Still playing: the key reached some other app. Undo that, and mute instead.
            Self.pressPlayPause()
            paused = false
            let mute = OutputMute()
            if let mute, mute.mute() {
                muter = mute
                note(", key went elsewhere: pressed again and muted the Mac's output")
            } else {
                note(", key went elsewhere: pressed again; output can't be muted")
            }
        }
    }

    /// Call when the dictation is pasted or cancelled.
    func resume() {
        work?.cancel()
        work = nil
        muter?.unmute()
        muter = nil
        guard paused else { return }
        paused = false
        Self.pressPlayPause()
    }

    private func note(_ text: String) { lastDecision += text }

    // MARK: macOS

    /// Media apps sending sound to an output right now, as process ID → Core Audio
    /// process object. Uses Core Audio's per-process list (macOS 14.2+), which says whether
    /// each process is playing but carries none of the audio.
    nonisolated static func mediaPlaying() -> [pid_t: AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return [:] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects) == noErr
        else { return [:] }

        var playing: [pid_t: AudioObjectID] = [:]
        for object in objects {
            var running: UInt32 = 0
            var pid: pid_t = 0
            guard read(object, kAudioProcessPropertyIsRunningOutput, &running), running != 0,
                  MediaApps.isMedia(bundleID: bundleID(of: object)),
                  read(object, kAudioProcessPropertyPID, &pid) else { continue }
            playing[pid] = object
        }
        return playing
    }

    nonisolated private static func read<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                                             _ value: inout T) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
    }

    nonisolated private static func bundleID(of object: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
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
