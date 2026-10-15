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

    /// Off by default. When on and a key is saved, Prompt-style dictations are rewritten by
    /// Claude (see ClaudeRewriter). The key itself lives in the Keychain, never here.
    static var useClaude: Bool {
        get { defaults.bool(forKey: "useClaude") }
        set { defaults.set(newValue, forKey: "useClaude") }
    }

    static var claudeModel: ClaudeModel {
        get { defaults.string(forKey: "claudeModel").flatMap(ClaudeModel.init(rawValue:)) ?? .opus }
        set { defaults.set(newValue.rawValue, forKey: "claudeModel") }
    }

    /// Off by default: Claude adds questions about missing details below the prompt.
    static var claudeSuggestContext: Bool {
        get { defaults.bool(forKey: "claudeSuggestContext") }
        set { defaults.set(newValue, forKey: "claudeSuggestContext") }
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
            let hosting = NSHostingController(rootView: VocabularyView(close: { [weak self] in self?.window?.close() }))
            // Size the window ourselves: the text box would otherwise ask for unlimited height.
            hosting.sizingOptions = []
            let window = NSWindow(contentViewController: hosting)
            window.title = "Vocabulary"
            window.styleMask = [.titled, .closable, .resizable]
            window.setContentSize(NSSize(width: 460, height: 540))
            window.contentMinSize = NSSize(width: 380, height: 420)
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct VocabularyView: View {
    let close: () -> Void
    @State private var text = Settings.vocabularyText

    private var count: Int { Vocabulary.parse(text).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Words Listen should get right")
                    .font(.headline)
                Text("Add names, products, jargon and code terms that Listen mishears or misspells.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 4) {
                Label("One per line, spelled exactly how you want it written.", systemImage: "1.circle")
                Label("Listen expects these words when you speak, then fixes their spelling and capitals: swiftui becomes SwiftUI.", systemImage: "2.circle")
                Label("Changes save as you type and apply to your next dictation.", systemImage: "3.circle")
            }
            .font(.callout)
            .labelStyle(InstructionLabelStyle())

            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .accessibilityLabel("Vocabulary, one word or phrase per line")
                if text.isEmpty {
                    Text("For example:\nSiobhan\nKubernetes\nCoachTide\nuseEffect\nauth.swift")
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background.secondary, in: .rect(cornerRadius: 8))

            HStack {
                Text(count == 1 ? "1 word" : "\(count) words")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 380, minHeight: 420)
        .onChange(of: text) { _, new in Settings.vocabularyText = new }
    }
}

/// An instruction with its step number to the left, top-aligned for wrapped lines.
private struct InstructionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.foregroundStyle(.secondary)
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}
