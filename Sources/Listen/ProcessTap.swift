import AudioToolbox
import CoreAudio
import Foundation

/// A Core Audio process tap on specific apps (macOS asks once for System Audio Recording).
/// Listen uses it two ways: to measure how loud media is, so it pauses only what you can
/// hear, and, if the Play/Pause key reached the wrong app, to mute just the playing app
/// until you finish. It keeps only the loudest sample level and stores or sends nothing.
/// Without the permission it hears silence, so Listen doesn't pause.
final class ProcessTap: @unchecked Sendable {
    /// About -50 dBFS: quieter than this is silence, or a paused player's open channel.
    static let threshold: Float = 0.003

    /// Why the tap couldn't start, if it couldn't.
    private(set) var failure: String?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let lock = NSLock()
    private var loudest: Float = 0

    /// Starts listening to (and with `mute`, silencing) the given Core Audio process objects.
    init(_ processes: [AudioObjectID], mute: Bool) {
        guard !processes.isEmpty, let output = Self.defaultOutputUID() else { failure = "no output device"; return }

        let tap = CATapDescription(stereoMixdownOfProcesses: processes)
        tap.uuid = UUID()
        tap.muteBehavior = mute ? .muted : .unmuted
        tap.isPrivate = true
        let tapStatus = AudioHardwareCreateProcessTap(tap, &tapID)
        guard tapStatus == noErr else { failure = "tap failed \(tapStatus)"; return }

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Listen",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                              kAudioSubTapUIDKey: tap.uuid.uuidString]],
        ]
        let deviceStatus = AudioHardwareCreateAggregateDevice(description as CFDictionary, &device)
        guard deviceStatus == noErr else { failure = "aggregate device failed \(deviceStatus)"; return }

        let queue = DispatchQueue(label: "Listen.tap")
        guard AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue, { [weak self] _, input, _, _, _ in
            self?.add(UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)))
        }) == noErr, let proc else { failure = "IO proc failed"; return }

        let startStatus = AudioDeviceStart(device, proc)
        if startStatus != noErr { failure = "device start failed \(startStatus)" }
    }

    deinit { stop() }

    /// The loudest sample level heard since the tap started.
    var peak: Float { lock.withLock { loudest } }

    /// Stops listening and, if muting, lets the apps be heard again.
    func stop() {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
            self.proc = nil
        }
        if device != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(device)
            device = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    /// The loudest level the apps reach over a short listen; 0 if they couldn't be measured.
    static func measure(_ processes: [AudioObjectID], for duration: Duration = .milliseconds(200)) async
        -> (peak: Float, failure: String?) {
        let tap = ProcessTap(processes, mute: false)
        guard tap.failure == nil else { return (0, tap.failure) }
        try? await Task.sleep(for: duration)
        tap.stop()
        return (tap.peak, nil)
    }

    private func add(_ buffers: UnsafeMutableAudioBufferListPointer) {
        var level: Float = 0
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            let samples = data.assumingMemoryBound(to: Float.self)
            for i in 0..<Int(buffer.mDataByteSize) / MemoryLayout<Float>.size {
                level = max(level, abs(samples[i]))
            }
        }
        lock.withLock { loudest = max(loudest, level) }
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
}
