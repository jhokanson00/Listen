import AppKit
import ApplicationServices
import ListenKit

/// Finds a playing app's own Pause (or Play) control through Accessibility, so Listen can
/// pause exactly that app instead of pressing the Play/Pause key and hoping macOS sends it
/// to the right one (another app can claim the key).
///
/// - Music, Podcasts, Spotify and other players: the Pause item in their menus.
/// - Browsers: a media player's Pause button in a web page that's showing in a window,
///   such as Spotify's or YouTube's. Only the selected tab of each window can be reached.
///   Never in the window you're typing in: pressing a web button moves the page's
///   keyboard focus to it, and the paste would land on the button.
///
/// Every call waits on the other app, so call these off the main thread. Each element gets
/// a short Accessibility timeout, so an app that stops answering can't hold Listen up.
enum PlayerControls {
    enum Kind { case pause, play }

    /// How long one Accessibility call may wait while searching.
    private static let searchTimeout: Float = 0.25
    /// How long reading or pressing the control may wait. Longer than a search step, so a
    /// slow but working player isn't taken for a missing one.
    private static let controlTimeout: Float = 1.0

    /// A control Listen pressed to pause, and how to press it again to resume.
    struct Control: @unchecked Sendable {
        let element: AXUIElement
        let app: String
        let bundleID: String

        /// What the control says now ("pause", "play"), or nil if it can't be read, for
        /// example because the page replaced the button.
        var label: String? { PlayerControls.label(of: element)?.lowercased() }

        /// True if the app took the press.
        @discardableResult
        func press() -> Bool { AXUIElementPerformAction(element, kAXPressAction as CFString) == .success }
    }

    /// The app's Pause (or Play) control, if it has one Listen can reach. `front` is the
    /// app you're typing in: its focused window is skipped. Reading is time-boxed so a
    /// large page can't hold up dictation.
    static func find(_ kind: Kind, inApp bundleID: String, front: pid_t?) -> Control? {
        let deadline = Date().addingTimeInterval(0.5)
        let browser = MediaApps.isBrowser(bundleID: bundleID)
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, searchTimeout)
            var found: AXUIElement?
            if browser {
                var typingIn: AXUIElement?
                if app.processIdentifier == front {
                    // Can't tell which window you're typing in, so leave this browser alone.
                    guard let window = self.element(element, kAXFocusedWindowAttribute) else { continue }
                    typingIn = window
                }
                found = webButton(kind, in: element, skipping: typingIn, until: deadline)
            } else {
                found = menuItem(kind, in: element)
            }
            if let found {
                AXUIElementSetMessagingTimeout(found, controlTimeout)
                return Control(element: found, app: app.localizedName ?? bundleID, bundleID: bundleID)
            }
        }
        return nil
    }

    /// The names media players give their Play/Pause button or menu item: "Pause",
    /// YouTube's "Pause (k)" or "Pause keyboard shortcut k". Not a slideshow's "Pause
    /// slideshow" or a download's "Pause download".
    static func isMediaLabel(_ label: String, _ kind: Kind) -> Bool {
        let word = kind == .pause ? "pause" : "play"
        let label = label.lowercased().trimmingCharacters(in: .whitespaces)
        return label == word || label.hasPrefix(word + " (") || label == word + " keyboard shortcut k"
    }

    // MARK: Native players: the menu item

    /// A menu item titled "Pause" ("Play"), or the playback item bound to the Space bar.
    private static func menuItem(_ kind: Kind, in app: AXUIElement) -> AXUIElement? {
        guard let menuBar = element(app, kAXMenuBarAttribute) else { return nil }
        let other = kind == .pause ? "play" : "pause"
        for menu in children(menuBar).flatMap(children) {
            for item in children(menu) {
                let title = (string(item, kAXTitleAttribute) ?? "").lowercased()
                let key = string(item, kAXMenuItemCmdCharAttribute)
                var modifiers: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXMenuItemCmdModifiersAttribute as CFString, &modifiers)
                let spaceAlone = key == " " && (modifiers as? Int) == 8  // kAXMenuItemModifierNoCommand
                if isMediaLabel(title, kind) || (spaceAlone && !title.isEmpty && !title.hasPrefix(other)) {
                    return item
                }
            }
        }
        return nil
    }

    // MARK: Browsers: the page's button

    /// The first media button inside a web page, front window first. The browser's own
    /// toolbars and panels (a download's Pause) are walked through but never matched.
    private static func webButton(_ kind: Kind, in app: AXUIElement, skipping typingIn: AXUIElement?,
                                  until deadline: Date) -> AXUIElement? {
        // Chromium builds its accessibility tree only when asked.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success,
              let windows = windows as? [AXUIElement] else { return nil }
        for window in windows {
            if let typingIn, CFEqual(window, typingIn) { continue }
            AXUIElementSetMessagingTimeout(window, searchTimeout)
            var queue = [(node: window, inPage: false)]
            var next = 0
            while next < queue.count, next < 4000, Date() < deadline {
                let (node, inPage) = queue[next]
                next += 1
                let role = string(node, kAXRoleAttribute)
                if inPage, role == kAXButtonRole as String, let label = label(of: node), isMediaLabel(label, kind) {
                    return node
                }
                let childrenInPage = inPage || role == "AXWebArea"
                queue += children(node).map { ($0, childrenInPage) }
            }
        }
        return nil
    }

    // MARK: Accessibility helpers

    fileprivate static func label(of element: AXUIElement) -> String? {
        for attribute in [kAXDescriptionAttribute, kAXTitleAttribute] {
            if let value = string(element, attribute), !value.isEmpty { return value }
        }
        return nil
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// An element attribute, with the search timeout set on it.
    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let found = value as! AXUIElement
        AXUIElementSetMessagingTimeout(found, searchTimeout)
        return found
    }

    /// The element's children, each with the search timeout set: a timeout applies only to
    /// the element it's set on.
    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else { return [] }
        for child in children { AXUIElementSetMessagingTimeout(child, searchTimeout) }
        return children
    }
}
