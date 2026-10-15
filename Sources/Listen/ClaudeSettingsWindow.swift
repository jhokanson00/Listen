import AppKit
import ListenKit
import SwiftUI

/// The Claude window, laid out as steps so it's obvious what to do: save an API key (kept
/// in the Keychain), switch Claude on (it switches itself on when a saved key checks out),
/// then optional extras. The same switch is in the menu as Use Claude for Prompts.
@MainActor
final class ClaudeSettingsWindow {
    private var window: NSWindow?

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        // A fresh view each time it opens, so a key typed but not saved doesn't linger in
        // memory, and the saved-key status is current.
        if !window.isVisible {
            let hosting = NSHostingController(rootView: ClaudeSettingsView(close: { [weak window] in window?.close() }))
            window.contentViewController = hosting
            window.setContentSize(hosting.view.fittingSize)
            window.center()
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "Write Prompts with Claude"
        window.isReleasedWhenClosed = false
        return window
    }
}

private struct ClaudeSettingsView: View {
    let close: () -> Void
    @State private var draft = ""
    @State private var hasKey = Keychain.hasKey
    @State private var status: String?
    @State private var checking = false
    @State private var confirmRemove = false
    @State private var model = Settings.claudeModel
    @State private var suggest = Settings.claudeSuggestContext

    private var typed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    @State private var enabled = Settings.useClaude && Keychain.hasKey

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Claude can turn what you say into clear prompts for AI apps. It needs an Anthropic API key.")
                .fixedSize(horizontal: false, vertical: true)

            step(1, "Your API key") {
                SecureField(hasKey ? "Saved. Paste a new key to replace it." : "Paste your key here (it starts with sk-ant-)", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Anthropic API key")
                HStack {
                    Button("Save Key", action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(typed.isEmpty || checking)
                    if hasKey {
                        Button("Check Key", action: check)
                            .disabled(checking)
                        Button("Remove…", role: .destructive) { confirmRemove = true }
                    }
                    if checking { ProgressView().controlSize(.small) }
                }
                Text(status ?? (hasKey ? "✓ Your key is saved." : "Get a key from your Anthropic Console account, copy it, and paste it above."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            step(2, "Turn it on") {
                Toggle(isOn: Binding(get: { enabled }, set: setEnabled)) {
                    Text("Use Claude to write prompts").font(.body.weight(.semibold))
                }
                .toggleStyle(.switch)
                .disabled(!hasKey)
                Text(enabled
                     ? "On. When you talk to an AI app, Claude writes the prompt. Everything else stays on this Mac."
                     : hasKey ? "Off. Prompts are written on this Mac." : "Save a key first.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            step(3, "Extras (optional)") {
                Toggle("Add questions about details you left out", isOn: $suggest)
                    .disabled(!enabled)
                Text("Up to three questions appear under the prompt. Answer them or delete them before you send.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Claude model", selection: $model) {
                    ForEach(ClaudeModel.allCases, id: \.self) { model in
                        Text(model.title + (model == .opus ? " (best)" : model == .haiku ? " (fastest)" : "")).tag(model)
                    }
                }
                .fixedSize()
                .disabled(!enabled)
            }

            Text("Only the words of your prompt dictations go to Anthropic, never your voice. Your API account pays for them.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Done", action: close)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onChange(of: model) { _, new in Settings.claudeModel = new }
        .onChange(of: suggest) { _, new in Settings.claudeSuggestContext = new }
        .confirmationDialog("Remove the API key from your keychain?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive, action: remove)
        } message: {
            Text("Claude will be turned off. Anthropic shows a key only once, so keep a copy if you'll want it again.")
        }
    }

    /// A numbered step with its title, so the order to do things in is plain.
    private func step<Content: View>(_ number: Int, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "\(number).circle.fill")
                .font(.headline)
            content()
        }
    }

    /// The same switch as Use Claude for Prompts in the menu.
    private func setEnabled(_ on: Bool) {
        guard hasKey || !on else { return }
        enabled = on
        Settings.useClaude = on
        if on { Keychain.cache.load() } else { Keychain.cache.clear() }
    }

    private func save() {
        guard !typed.isEmpty else { return }
        let result = Keychain.save(typed)
        guard result == errSecSuccess else {
            status = "Couldn't save the key: \(Keychain.message(for: result))"
            return
        }
        let key = typed
        draft = ""
        hasKey = true
        // Check the new key straight away, and switch Claude on if it works, so saving a
        // good key is all it takes.
        checking = true
        status = "Saved. Checking it…"
        let model = self.model
        Task {
            let result = await ClaudeRewriter.checkKey(key, model: model)
            checking = false
            if case .works = result {
                setEnabled(true)
                Keychain.cache.use(key)
                status = "✓ Your key works, and Claude is on."
            } else {
                if Settings.useClaude { Keychain.cache.use(key) }
                status = "Saved, but the check didn't pass: " + describe(result)
            }
        }
    }

    private func describe(_ result: ClaudeRewriter.KeyCheck) -> String {
        switch result {
        case .works: "the key works."
        case .rejected: "Anthropic rejected this key. Check that it was copied whole and hasn't been revoked."
        case .modelUnavailable: "the key can't use \(model.title). Pick another model."
        case .unavailable(let code): "Anthropic is busy (HTTP \(code)). Press Check Key again in a moment."
        case .failed(let reason): reason
        }
    }

    private func remove() {
        let result = Keychain.remove()
        setEnabled(false)
        hasKey = Keychain.hasKey
        status = result == errSecSuccess
            ? "Key removed. Claude is off."
            : "Couldn't remove the key: \(Keychain.message(for: result))"
    }

    /// Checks the key being typed, or else the saved one, with one tiny request.
    private func check() {
        let unsaved = !typed.isEmpty
        let typed = self.typed
        checking = true
        status = "Checking…"
        let model = self.model
        Task {
            let key: String
            if unsaved {
                key = typed
            } else {
                // Off the main thread: the read can wait on a macOS keychain prompt.
                switch await Task.detached(priority: .userInitiated, operation: { Keychain.read() }).value {
                case .success(let saved):
                    key = saved
                case .failure(let problem):
                    checking = false
                    status = switch problem {
                    case .missing: "No key is saved."
                    case .unreadable(let why): "Couldn't read the saved key from your keychain: \(why)"
                    }
                    return
                }
            }
            let result = await ClaudeRewriter.checkKey(key, model: model)
            checking = false
            switch result {
            case .works:
                // A saved key that reads fine now also fixes one dictations couldn't read.
                if !unsaved, Settings.useClaude { Keychain.cache.use(key) }
                status = "The key works with \(model.title)." + (unsaved ? " Press Save to keep it." : "")
            case .rejected:
                status = "Anthropic rejected this key. Check that it was copied whole and hasn't been revoked."
            case .modelUnavailable:
                status = "The key works, but it can't use \(model.title). Pick another model."
            case .unavailable(let code):
                status = "Anthropic is busy or rate limiting (HTTP \(code)). Try again in a moment."
            case .failed(let reason):
                status = "Couldn't check the key: \(reason)"
            }
        }
    }
}
