import AppKit
import ListenKit
import ServiceManagement
import SwiftUI

/// Preferences, stored in UserDefaults on this Mac.
@MainActor
enum Settings {
    private static let defaults = UserDefaults.standard

    /// nil means pick the style from the front app.
    static var styleOverride: Style? {
        get { defaults.string(forKey: "styleOverride").flatMap(Style.init(rawValue:)) }
        set { defaults.set(newValue?.rawValue, forKey: "styleOverride") }
    }

    static func style(forBundleID bundleID: String?) -> Style {
        styleOverride ?? Style.automatic(forBundleID: bundleID)
    }

    static var vocabularyText: String {
        get { defaults.string(forKey: "vocabulary") ?? "" }
        set { defaults.set(newValue, forKey: "vocabulary") }
    }

    static var vocabulary: [String] { Vocabulary.parse(vocabularyText) }

    /// Listen for unusual words on screen. On by default; works once Accessibility is allowed.
    static var useScreen: Bool {
        get { defaults.object(forKey: "useScreen") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "useScreen") }
    }

    /// Pause music and videos while you dictate. On by default.
    static var pauseMedia: Bool {
        get { defaults.object(forKey: "pauseMedia") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "pauseMedia") }
    }

    /// Off by default. See TestLog.
    static var keepTestLog: Bool {
        get { defaults.bool(forKey: "keepTestLog") }
        set { defaults.set(newValue, forKey: "keepTestLog") }
    }

    static var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        }
    }

    /// macOS's Accessibility prompt is shown once; after that the menu offers Open Settings.
    static func askForAccessibilityOnce() {
        guard !defaults.bool(forKey: "askedAccessibility") else { return }
        defaults.set(true, forKey: "askedAccessibility")
        Paster.requestAccess()
    }
}

/// The Vocabulary window: words the speech engine and the rewrite should get right.
@MainActor
final class VocabularyWindow {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: VocabularyView()))
            window.title = "Vocabulary"
            window.styleMask = [.titled, .closable, .resizable]
            window.setContentSize(NSSize(width: 420, height: 360))
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct VocabularyView: View {
    @State private var text = Settings.vocabularyText

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Names, product names, jargon and code terms, one per line. Listen listens for them and spells them exactly like this.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(.background.secondary, in: .rect(cornerRadius: 8))
        }
        .padding(16)
        .onChange(of: text) { _, new in Settings.vocabularyText = new }
    }
}
