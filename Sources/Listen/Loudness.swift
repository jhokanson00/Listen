import AudioToolbox
import CoreAudio
import Foundation

/// Measures how loud specific apps are right now, so Listen pauses only media you can
/// actually hear. An app can keep its audio channel open while paused, so "producing
/// sound" alone isn't enough.
///
/// Uses a Core Audio process tap on just those apps (macOS asks once for System Audio
/// Recording). It listens for a fraction of a second, keeps only the loudest sample
/// level, and stores or sends nothing. Without the permission the tap hears silence, so
/// Listen doesn't pause.
enum Loudness {
    /// Whether any of the given Core Audio process objects is audibly playing.
    static func audible(_ processes: [AudioObjectID], listening duration: Duration = .milliseconds(200)) async -> Bool {
        guard !processes.isEmpty, let output = defaultOutputUID() else { return false }

        let tap = CATapDescription(stereoMixdownOfProcesses: processes)
        tap.uuid = UUID()
        tap.muteBehavior = .unmuted
        tap.isPrivate = true
        var tapID = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(tap, &tapID) == noErr else { return false }
        defer { AudioHardwareDestroyProcessTap(tapID) }

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Listen loudness check",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                              kAudioSubTapUIDKey: tap.uuid.uuidString]],
        ]
        var device = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(description as CFDictionary, &device) == noErr else { return false }
        defer { AudioHardwareDestroyAggregateDevice(device) }

        let peak = Peak()
        var proc: AudioDeviceIOProcID?
        let queue = DispatchQueue(label: "Listen.loudness")
        guard AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue, { _, input, _, _, _ in
            peak.add(UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)))
        }) == noErr, let proc else { return false }
        defer { AudioDeviceDestroyIOProcID(device, proc) }

        guard AudioDeviceStart(device, proc) == noErr else { return false }
        try? await Task.sleep(for: duration)
        AudioDeviceStop(device, proc)
        // About -50 dBFS: quieter than this is silence, or a paused player's open channel.
        return peak.value > 0.003
    }

    private static func defaultOutputUID() -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr
        else { return nil }
        address.mSelector = kAudioDevicePropertyDeviceUID
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }

    /// The loudest sample seen, written from Core Audio's thread.
    private final class Peak: @unchecked Sendable {
        private let lock = NSLock()
        private var peak: Float = 0

        var value: Float { lock.withLock { peak } }

        func add(_ buffers: UnsafeMutableAudioBufferListPointer) {
            var loudest: Float = 0
            for buffer in buffers {
                guard let data = buffer.mData else { continue }
                let samples = data.assumingMemoryBound(to: Float.self)
                for i in 0..<Int(buffer.mDataByteSize) / MemoryLayout<Float>.size {
                    loudest = max(loudest, abs(samples[i]))
                }
            }
            lock.withLock { peak = max(peak, loudest) }
        }
    }
}
