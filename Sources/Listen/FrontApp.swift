import AppKit
import ApplicationServices

/// The app you were typing in when you started talking, and what you had selected.
struct FrontApp {
    let app: NSRunningApplication?
    let selection: String?

    var bundleID: String? { app?.bundleIdentifier }
    var name: String { app?.localizedName ?? "this app" }

    /// Reads the selection through Accessibility. Only called for the Prompt style.
    static func current(readSelection: Bool) -> FrontApp {
        let app = NSWorkspace.shared.frontmostApplication
        guard readSelection, let pid = app?.processIdentifier, AXIsProcessTrusted() else {
            return FrontApp(app: app, selection: nil)
        }
        let element = AXUIElementCreateApplication(pid)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return FrontApp(app: app, selection: nil) }
        var selected: CFTypeRef?
        AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSelectedTextAttribute as CFString, &selected)
        return FrontApp(app: app, selection: selected as? String)
    }

    /// Electron apps (Claude, Slack, VS Code…) and Chromium browsers hide their text from
    /// Accessibility until asked. This asks, once per running app; native apps ignore it.
    /// Called when recording starts so the text is readable by the time Listen pastes.
    @MainActor static func exposeText(of app: NSRunningApplication?) {
        guard let pid = app?.processIdentifier, AXIsProcessTrusted(), !exposed.contains(pid) else { return }
        exposed.insert(pid)
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXManualAccessibility" as CFString,
                                     kCFBooleanTrue)
    }

    @MainActor private static var exposed = Set<pid_t>()

    /// The text field that has keyboard focus in an app, through Accessibility.
    static func focusedField(in app: NSRunningApplication?) -> AXUIElement? {
        guard let pid = app?.processIdentifier, AXIsProcessTrusted() else { return nil }
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute as CFString,
                                            &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        return (focused as! AXUIElement)
    }

    /// How many characters the field holds, if it says.
    static func characterCount(of field: AXUIElement) -> Int? {
        var count: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXNumberOfCharactersAttribute as CFString, &count) == .success
        else { return nil }
        return count as? Int
    }

    /// The character just before the cursor (or before the selection, which a paste
    /// replaces). nil at the start of the field, or when the app doesn't expose its text.
    static func characterBeforeCursor(in field: AXUIElement) -> Character? {
        var rangeValue: CFTypeRef?
        var range = CFRange()
        guard AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID(),
              AXValueGetValue(rangeValue as! AXValue, .cfRange, &range), range.location > 0 else { return nil }

        // Ask for just that one character; fall back to the field's whole value.
        var one = CFRange(location: range.location - 1, length: 1)
        var text: CFTypeRef?
        if let param = AXValueCreate(.cfRange, &one),
           AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString,
                                                      param, &text) == .success,
           let string = text as? String, let last = string.last {
            return last
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXValueAttribute as CFString, &value) == .success,
              let string = value as? String else { return nil }
        let utf16 = string.utf16
        guard range.location <= utf16.count,
              let end = utf16.index(utf16.startIndex, offsetBy: range.location, limitedBy: utf16.endIndex),
              let index = String.Index(end, within: string), index > string.startIndex else { return nil }
        return string[string.index(before: index)]
    }
}

/// Puts text into the front app by pasting, then restores whatever was on the clipboard.
@MainActor
enum Paster {
    static var allowed: Bool { AXIsProcessTrusted() }

    /// Shows macOS's Accessibility prompt once. Later, Listen offers an Open Settings button.
    static func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// Returns false when the text could only be put on the clipboard.
    @discardableResult
    static func paste(_ text: String, into target: NSRunningApplication?) async -> Bool {
        let board = NSPasteboard.general
        let saved = board.pasteboardItems?.map { item -> NSPasteboardItem in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        } ?? []

        board.clearContents()
        board.setString(text, forType: .string)
        // Clipboard managers skip transient items, so dictation doesn't pile up in them.
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))

        guard allowed else { return false }  // Text stays on the clipboard to paste by hand.

        if let target, !target.isActive {
            target.activate()
            try? await Task.sleep(for: .milliseconds(120))
        }
        let source = CGEventSource(stateID: .combinedSessionState)
        let v = CGKeyCode(9)  // kVK_ANSI_V
        let down = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        // Give the app time to read the clipboard before putting the old contents back.
        // Done in the background so Listen is ready again at once.
        let changeCount = board.changeCount
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if board.changeCount == changeCount, !saved.isEmpty {
                board.clearContents()
                board.writeObjects(saved)
            }
        }
        return true
    }
}
