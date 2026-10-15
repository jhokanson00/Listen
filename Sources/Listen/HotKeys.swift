import AppKit
import Carbon.HIToolbox

/// Global shortcuts as system hot keys: they work in any app, need no permission, and
/// report both press and release, which is what hold-to-talk needs.
@MainActor
final class HotKeys {
    enum Action: UInt32 {
        case talk = 1       // ⌥Space: style picked from the front app
        case talkPrompt = 2 // ⌥⇧Space: always a prompt
        case cancel = 3     // Esc, registered only while recording
    }

    var onPress: ((Action) -> Void)?
    var onRelease: ((Action) -> Void)?
    /// Shortcuts macOS refused, usually because another app already uses them.
    private(set) var refused: [Action] = []

    private var refs: [Action: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private static let signature = OSType(0x4C53_544E)  // "LSTN"

    init() {
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, specs.count, &specs,
                            Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func registerTalkKeys() {
        register(.talk, keyCode: kVK_Space, modifiers: optionKey)
        register(.talkPrompt, keyCode: kVK_Space, modifiers: optionKey | shiftKey)
    }

    /// Esc is taken from other apps only while Listen is recording.
    func setCancelEnabled(_ enabled: Bool) {
        if enabled {
            register(.cancel, keyCode: kVK_Escape, modifiers: 0)
        } else if let ref = refs.removeValue(forKey: .cancel) {
            UnregisterEventHotKey(ref)
        }
    }

    private func register(_ action: Action, keyCode: Int, modifiers: Int) {
        guard refs[action] == nil else { return }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(keyCode), UInt32(modifiers),
            EventHotKeyID(signature: Self.signature, id: action.rawValue),
            GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            refs[action] = ref
        } else if action != .cancel {
            refused.append(action)
        }
    }

    fileprivate func handle(id: UInt32, released: Bool) {
        guard let action = Action(rawValue: id) else { return }
        released ? onRelease?(action) : onPress?(action)
    }
}

/// Runs on the main thread, where Carbon delivers application events.
private func hotKeyHandler(_: EventHandlerCallRef?, event: EventRef?, userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                      MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    let released = GetEventKind(event) == UInt32(kEventHotKeyReleased)
    let keys = Unmanaged<HotKeys>.fromOpaque(userData).takeUnretainedValue()
    MainActor.assumeIsolated { keys.handle(id: hotKeyID.id, released: released) }
    return noErr
}
