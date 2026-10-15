import AppKit
import CoreAudio
import ListenKit

/// Pauses whatever is playing (Spotify in a browser, Music, a YouTube tab…) while you
/// dictate and resumes it afterwards, by pressing the keyboard's Play/Pause media key.
///
/// That key toggles, so it must only be pressed when something is really playing. macOS
/// doesn't tell other apps that, and a paused player can keep its audio channel open, so
/// Listen checks two things first: a media app (MediaApps) is producing sound, and it's
/// actually audible (Loudness). If the key still starts something, Listen presses it
/// again straight away. Needs Accessibility, like pasting.
@MainActor
final class MediaPauser {
    private var paused = false
    private var work: Task<Void, Never>?

    /// Call when recording starts.
    func pause() {
        guard Settings.pauseMedia, work == nil, !paused, Paster.allowed else { return }
        let before = Self.mediaPlaying()
        guard !before.isEmpty else { return }
        work = Task {
            guard await Loudness.audible(Array(before.values)), !Task.isCancelled else { return }
            Self.pressPlayPause()
            paused = true
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                if !Set(Self.mediaPlaying().keys).subtracting(before.keys).isEmpty {
                    Self.pressPlayPause()  // Started something: undo, and don't resume later.
                    paused = false
                    return
                }
            }
        }
    }

    /// Call when the dictation is pasted or cancelled.
    func resume() {
        work?.cancel()
        work = nil
        guard paused else { return }
        paused = false
        Self.pressPlayPause()
    }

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
