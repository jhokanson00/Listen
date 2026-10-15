import AppKit
import ApplicationServices
import ListenKit

/// Finds the playing app's own Pause control through Accessibility, so Listen can pause
/// exactly that app instead of pressing the Play/Pause key and hoping macOS sends it to
/// the right one (another app can claim the key).
///
/// - Music, Podcasts, Spotify and other players: the Pause item in their menus.
/// - Browsers: a button labelled "Pause" in a web page that's showing in a window, such as
///   Spotify's or YouTube's player. Only the selected tab of each window can be reached.
enum PlayerControls {
    /// A control Listen pressed to pause, and how to press it again to resume.
    struct Control: @unchecked Sendable {
        let element: AXUIElement
        let app: String

        /// What the control says now ("Pause", "Play").
        var label: String { (PlayerControls.label(of: element) ?? "").lowercased() }

        func press() { AXUIElementPerformAction(element, kAXPressAction as CFString) }
    }

    /// The Pause control of the first app among `processes` that has one, if any.
    /// Reading is time-boxed so a large page can't hold up dictation.
    static func pauseControl(for bundleIDs: [String]) -> Control? {
        let deadline = Date().addingTimeInterval(0.5)
        for id in Set(bundleIDs.compactMap(MediaApps.appBundleID(forProcess:))) {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
                let element = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(element, 0.2)
                let found = MediaApps.isBrowser(bundleID: id)
                    ? webPauseButton(in: element, until: deadline)
                    : menuPauseItem(in: element)
                if let found { return Control(element: found, app: app.localizedName ?? id) }
            }
        }
        return nil
    }

    // MARK: Native players: the menu item

    /// A menu item titled "Pause", or the playback item bound to the Space bar.
    private static func menuPauseItem(in app: AXUIElement) -> AXUIElement? {
        guard let menuBar = element(app, kAXMenuBarAttribute) else { return nil }
        for menu in children(menuBar).flatMap(children) {
            for item in children(menu) {
                let title = (string(item, kAXTitleAttribute) ?? "").lowercased()
                let key = string(item, kAXMenuItemCmdCharAttribute)
                var modifiers: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXMenuItemCmdModifiersAttribute as CFString, &modifiers)
                let spaceAlone = key == " " && (modifiers as? Int) == 8  // kAXMenuItemModifierNoCommand
                if title == "pause" || title.hasPrefix("pause ") || (spaceAlone && !title.hasPrefix("play")) {
                    return item
                }
            }
        }
        return nil
    }

    // MARK: Browsers: the page's button

    private static func webPauseButton(in app: AXUIElement, until deadline: Date) -> AXUIElement? {
        // Chromium builds its accessibility tree only when asked.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success,
              let windows = windows as? [AXUIElement] else { return nil }
        for window in windows {
            var queue = [window]
            var visited = 0
            while !queue.isEmpty, visited < 4000, Date() < deadline {
                let node = queue.removeFirst()
                visited += 1
                if string(node, kAXRoleAttribute) == kAXButtonRole as String,
                   let label = label(of: node)?.lowercased(), label == "pause" || label.hasPrefix("pause ") {
                    return node
                }
                queue += children(node)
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

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }
}
