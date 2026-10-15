import AppKit
import ApplicationServices
import ListenKit

/// Reads the text of the frontmost window on every display through Accessibility, so the
/// speech engine can be told which unusual words you're likely to say. The text is used
/// only for that hint list, is never pasted or given to the rewrite model, and isn't kept.
enum ScreenReader {
    /// Distinctive words from the top window on each display. Empty without Accessibility.
    /// Bounded in time so a huge window (a long terminal scrollback) can't delay dictation.
    static func terms(limit: Int = 100) -> [String] {
        guard AXIsProcessTrusted() else { return [] }
        let deadline = Date().addingTimeInterval(0.25)
        var texts: [String] = []
        for window in topWindows() {
            guard Date() < deadline else { break }
            texts += text(of: window, until: deadline)
        }
        return ScreenTerms.extract(from: texts, limit: limit)
    }

    private struct Window {
        let pid: pid_t
        let bounds: CGRect  // Global display coordinates, origin top-left.
    }

    /// The frontmost ordinary window on each display, in front-to-back order.
    private static func topWindows() -> [Window] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return [] }
        let me = ProcessInfo.processInfo.processIdentifier
        let displays = NSScreen.screens.map(\.cgFrame)
        var found: [Int: Window] = [:]
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict),
                  bounds.width > 200, bounds.height > 150
            else { continue }
            // The display holding most of the window.
            let best = displays.indices.max { a, b in
                area(bounds.intersection(displays[a])) < area(bounds.intersection(displays[b]))
            }
            if let best, found[best] == nil, area(bounds.intersection(displays[best])) > 0 {
                found[best] = Window(pid: pid, bounds: bounds)
            }
            if found.count == displays.count { break }
        }
        return found.sorted { $0.key < $1.key }.map(\.value)
    }

    private static func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }

    /// The strings in a window's Accessibility tree, breadth first, skipping password fields.
    private static func text(of window: Window, until deadline: Date) -> [String] {
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let root = matchingWindow(in: app, bounds: window.bounds) else { return [] }

        var texts: [String] = []
        var queue = [root]
        var visited = 0
        var characters = 0
        while !queue.isEmpty, visited < 3000, characters < 60_000, Date() < deadline {
            let element = queue.removeFirst()
            visited += 1
            if string(element, kAXSubroleAttribute) == (kAXSecureTextFieldSubrole as String) { continue }
            for attribute in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
                guard var value = string(element, attribute), !value.isEmpty else { continue }
                // Long text (terminal scrollback, documents): the end is the most recent.
                if value.count > 20_000 { value = String(value.suffix(20_000)) }
                texts.append(value)
                characters += value.count
            }
            var children: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
               let children = children as? [AXUIElement] {
                queue += children
            }
        }
        return texts
    }

    private static func matchingWindow(in app: AXUIElement, bounds: CGRect) -> AXUIElement? {
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows) == .success,
              let windows = windows as? [AXUIElement], !windows.isEmpty else { return nil }
        return windows.first { frame(of: $0).map { abs($0.minX - bounds.minX) < 4 && abs($0.minY - bounds.minY) < 4 } ?? false }
            ?? windows.first
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success
        else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        AXValueGetValue(position as! AXValue, .cgPoint, &point)
        AXValueGetValue(size as! AXValue, .cgSize, &extent)
        return CGRect(origin: point, size: extent)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}

private extension NSScreen {
    /// This screen's frame in global display coordinates (origin at the top-left of the
    /// main display), which is what the window list uses.
    var cgFrame: CGRect {
        let mainHeight = NSScreen.screens.first?.frame.height ?? frame.height
        return CGRect(x: frame.minX, y: mainHeight - frame.maxY, width: frame.width, height: frame.height)
    }
}
