import CoreAudio
import Foundation

/// Silences what you hear for the length of a dictation, with a muted Core Audio process
/// tap, when the media couldn't be paused. Unlike changing the output device's mute or
/// volume, a tap needs no hardware control (a Focusrite Scarlett has none), and macOS
/// removes it if Listen quits or crashes, so it can't leave the Mac muted.
///
/// Three ways to build the tap, because which one silences audio that another app replays
/// (SoloVolume replays everything through its own tap) has to be tried on the Mac:
/// - processes: every process playing to the default output, except Listen.
/// - everything: a global tap of all processes except Listen.
/// - device: the same global tap, limited to the default output device.
final class Silencer: @unchecked Sendable {
    enum Method: String, CaseIterable, Sendable {
        case processes, everything, device

        var title: String {
            switch self {
            case .processes: "A (apps playing to this output)"
            case .everything: "B (all apps)"
            case .device: "C (all apps on this output)"
            }
        }
    }

    /// Why the tap couldn't be started, if it couldn't.
    private(set) var failure: String?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let lock = NSLock()

    /// Starts silencing. Blocks while Core Audio sets up the tap, so call it off the main
    /// thread (see `start`).
    private init(_ method: Method) {
        guard let output = AudioProcesses.defaultOutputDevice(), let outputUID = AudioProcesses.uid(of: output) else {
            failure = "no output device"; return
        }
        let me = AudioProcesses.ownObject()
        let tap: CATapDescription
        switch method {
        case .processes:
            let targets = AudioProcesses.playing().filter { $0.outputDevices.isEmpty || $0.outputDevices.contains(output) }
            guard !targets.isEmpty else { failure = "nothing playing"; return }
            tap = CATapDescription(stereoMixdownOfProcesses: targets.map(\.object))
        case .everything:
            tap = CATapDescription(stereoGlobalTapButExcludeProcesses: me.map { [$0] } ?? [])
        case .device:
            tap = CATapDescription(stereoGlobalTapButExcludeProcesses: me.map { [$0] } ?? [])
            tap.deviceUID = outputUID
            tap.stream = 0
        }
        tap.uuid = UUID()
        tap.isPrivate = true
        tap.muteBehavior = .muted
        let tapStatus = AudioHardwareCreateProcessTap(tap, &tapID)
        guard tapStatus == noErr else { failure = "tap failed \(tapStatus)"; return }

        // Some systems apply a tap's mute only while it's being read, so read and discard.
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Listen",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                              kAudioSubTapUIDKey: tap.uuid.uuidString]],
        ]
        let deviceStatus = AudioHardwareCreateAggregateDevice(description as CFDictionary, &device)
        guard deviceStatus == noErr else { failure = "aggregate device failed \(deviceStatus)"; return }
        guard AudioDeviceCreateIOProcIDWithBlock(&proc, device, DispatchQueue(label: "Listen.silencer"),
                                                 { _, _, _, _, _ in }) == noErr, let proc else {
            failure = "IO proc failed"; return
        }
        let startStatus = AudioDeviceStart(device, proc)
        if startStatus != noErr { failure = "device start failed \(startStatus)" }
    }

    /// Builds the tap on a background thread, waiting at most `timeout`. Returns the
    /// silencer (check `failure`), or nil if Core Audio didn't answer in time; a tap that
    /// finishes starting after that is torn down straight away.
    static func start(_ method: Method, timeout: Duration = .seconds(2)) async -> Silencer? {
        await withCheckedContinuation { continuation in
            let state = StartState()
            DispatchQueue.global(qos: .userInitiated).async {
                let silencer = Silencer(method)
                if !state.finish(with: silencer, continuation) { silencer.stop() }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(Int(timeout.components.seconds * 1000))) {
                _ = state.finish(with: nil, continuation)
            }
        }
    }

    deinit { stop() }

    /// Stops silencing. Safe to call more than once.
    func stop() {
        lock.lock()
        defer { lock.unlock() }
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

    /// Resumes the caller exactly once: with the silencer, or with nil on timeout.
    private final class StartState: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false

        func finish(with silencer: Silencer?, _ continuation: CheckedContinuation<Silencer?, Never>) -> Bool {
            lock.withLock {
                guard !done else { return false }
                done = true
                continuation.resume(returning: silencer)
                return true
            }
        }
    }
}
