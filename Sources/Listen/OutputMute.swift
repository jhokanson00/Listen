import CoreAudio
import Foundation

/// Mutes the Mac's sound output for the length of a dictation and puts it back exactly as
/// it was. Used when the Play/Pause key reached the wrong app and the music kept playing.
/// Uses the output device's own mute switch, or its volume if it has no mute switch.
final class OutputMute {
    private let device: AudioObjectID
    private var restore: (() -> Void)?

    init?() {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        self.device = device
    }

    /// Returns false if the device can't be muted at all.
    func mute() -> Bool {
        guard restore == nil else { return true }
        // The device's mute switch.
        var muteAddress = address(kAudioDevicePropertyMute, element: kAudioObjectPropertyElementMain)
        var wasMuted: UInt32 = 0
        if settable(&muteAddress), read(&muteAddress, &wasMuted) {
            guard wasMuted == 0 else { return true }  // Already silent; leave it alone.
            var on: UInt32 = 1
            if write(&muteAddress, &on) {
                restore = { [self] in var off: UInt32 = 0; _ = write(&muteAddress, &off) }
                return true
            }
        }
        // No mute switch: turn the volume of the main element, or each channel, to zero.
        var saved: [(AudioObjectPropertyAddress, Float32)] = []
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var volume = address(kAudioDevicePropertyVolumeScalar, element: element)
            var level: Float32 = 0
            guard settable(&volume), read(&volume, &level) else { continue }
            var zero: Float32 = 0
            if write(&volume, &zero) { saved.append((volume, level)) }
        }
        guard !saved.isEmpty else { return false }
        restore = { [self] in
            for (volumeAddress, level) in saved {
                var address = volumeAddress, level = level
                _ = write(&address, &level)
            }
        }
        return true
    }

    func unmute() {
        restore?()
        restore = nil
    }

    deinit { unmute() }

    private func address(_ selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
    }

    private func settable(_ address: inout AudioObjectPropertyAddress) -> Bool {
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(device, &address)
            && AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    private func read<T: BitwiseCopyable>(_ address: inout AudioObjectPropertyAddress, _ value: inout T) -> Bool {
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr
    }

    private func write<T: BitwiseCopyable>(_ address: inout AudioObjectPropertyAddress, _ value: inout T) -> Bool {
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }
}
