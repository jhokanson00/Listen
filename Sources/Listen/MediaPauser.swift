import AppKit
import CoreAudio
import ListenKit

/// Pauses whatever is playing (Spotify in a browser, Music, a YouTube tab…) while you
/// dictate and resumes it afterwards, by pressing the keyboard's Play/Pause media key.
///
/// That key toggles, and macOS doesn't tell other apps what's playing, so Listen only
/// presses it when a media app (MediaApps) is producing sound right now. If pressing it
/// makes a media app start producing sound, it started something instead of pausing it,
/// so Listen presses it again straight away to undo that. Needs Accessibility, like pasting.
@MainActor
final class MediaPauser {
    private var paused = false
    private var check: Task<Void, Never>?

    /// Call when recording starts.
    func pause() {
        guard Settings.pauseMedia, !paused, Paster.allowed else { return }
        let before = Self.mediaPlaying()
        guard !before.isEmpty else { return }
        Self.pressPlayPause()
        paused = true
        check = Task {
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                if !Self.mediaPlaying().subtracting(before).isEmpty {
                    Self.pressPlayPause()  // Started something: undo, and don't resume later.
                    paused = false
                    return
                }
            }
        }
    }

    /// Call when the dictation is pasted or cancelled.
    func resume() {
        check?.cancel()
        check = nil
        guard paused else { return }
        paused = false
        Self.pressPlayPause()
    }

    // MARK: macOS

    /// Process IDs of media apps sending sound to an output right now. Uses Core Audio's
    /// per-process list (macOS 14.2+), which says whether each process is playing but
    /// carries none of the audio.
    nonisolated static func mediaPlaying() -> Set<pid_t> {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects) == noErr
        else { return [] }

        var playing = Set<pid_t>()
        for object in objects {
            var running: UInt32 = 0
            var pid: pid_t = 0
            guard read(object, kAudioProcessPropertyIsRunningOutput, &running), running != 0,
                  MediaApps.isMedia(bundleID: bundleID(of: object)),
                  read(object, kAudioProcessPropertyPID, &pid) else { continue }
            playing.insert(pid)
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
