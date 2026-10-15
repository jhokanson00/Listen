import CoreAudio
import Foundation

/// Pauses whatever is playing (Music, Spotify, a browser tab…) while you dictate and
/// resumes it afterwards.
///
/// macOS doesn't tell other apps what's playing, so Listen never toggles blindly: it
/// sends an explicit Pause (which does nothing if nothing is playing, so it can't start
/// music), checks which apps stopped making sound, and sends Play afterwards only if one
/// did. If it can't tell, the music stays paused rather than starting unexpectedly.
@MainActor
final class MediaPauser {
    private var check: Task<Bool, Never>?
    /// Whether the last dictation paused something. For the test log.
    private(set) var pausedSomething = false

    /// Call when recording starts.
    func pause() {
        pausedSomething = false
        guard Settings.pauseMedia else { return }
        let before = Self.processesPlayingSound()
        guard !before.isEmpty else { return }
        Self.send(.pause)
        check = Task.detached(priority: .userInitiated) {
            // Players take a moment to close their audio after pausing.
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(150))
                if !before.subtracting(Self.processesPlayingSound()).isEmpty { return true }
            }
            return false
        }
    }

    /// Call when the dictation is pasted or cancelled.
    func resume() {
        guard let check else { return }
        self.check = nil
        Task {
            pausedSomething = await check.value
            if pausedSomething { Self.send(.play) }
        }
    }

    // MARK: macOS

    /// Process IDs of other apps sending audio to an output right now (macOS 14.2+ API;
    /// reads no audio, only whether each process is playing).
    nonisolated static func processesPlayingSound() -> Set<pid_t> {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects) == noErr
        else { return [] }

        let me = ProcessInfo.processInfo.processIdentifier
        var playing = Set<pid_t>()
        for object in objects {
            var running: UInt32 = 0
            var pid: pid_t = 0
            guard read(object, kAudioProcessPropertyIsRunningOutput, &running), running != 0,
                  read(object, kAudioProcessPropertyPID, &pid), pid != me else { continue }
            playing.insert(pid)
        }
        return playing
    }

    nonisolated private static func read<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: inout T) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
    }

    enum Command: UInt32 { case play = 0, pause = 1 }

    /// Sends a command to whichever app macOS considers to be playing media, through the
    /// system's MediaRemote framework (the one behind the keyboard's media keys and
    /// Control Center). Loaded at runtime; if it's missing, nothing happens.
    nonisolated static func send(_ command: Command) {
        typealias SendCommand = @convention(c) (UInt32, CFDictionary?) -> Bool
        guard let framework = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
              let symbol = dlsym(framework, "MRMediaRemoteSendCommand") else { return }
        _ = unsafeBitCast(symbol, to: SendCommand.self)(command.rawValue, nil)
    }
}
