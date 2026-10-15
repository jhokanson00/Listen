import AppKit
import ListenKit
import SwiftUI

/// The Claude window: the Anthropic API key (kept in the Keychain), the model, and whether
/// to suggest missing context. Use Claude for Prompts itself is switched on in the menu.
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
        window.title = "Claude"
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

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Use Claude for Prompts")
                    .font(.headline)
                Text("When it's on, the text of each Prompt-style dictation is sent to Anthropic's API and Claude writes the prompt. Audio and selected text never leave this Mac, and every other style stays on this Mac. Requests are billed to your API account.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Anthropic API key")
                    .font(.callout.weight(.medium))
                SecureField(hasKey ? "Saved. Paste a new key to replace it." : "sk-ant-…", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Anthropic API key")
                HStack {
                    Button("Save", action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(typed.isEmpty)
                    Button("Check Key", action: check)
                        .disabled(checking || (typed.isEmpty && !hasKey))
                    Button("Remove…", role: .destructive) { confirmRemove = true }
                        .disabled(!hasKey)
                    if checking { ProgressView().controlSize(.small) }
                }
                Text(status ?? (hasKey ? "A key is saved in your keychain." : "No key saved. Create one in your Anthropic Console account, then paste it here."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Picker("Model", selection: $model) {
                ForEach(ClaudeModel.allCases, id: \.self) { model in
                    Text(model.title + (model == .opus ? " (best)" : model == .haiku ? " (fastest)" : "")).tag(model)
                }
            }
            .fixedSize()

            VStack(alignment: .leading, spacing: 4) {
                Toggle("Suggest missing context", isOn: $suggest)
                Text("Adds up to three questions below the prompt about details an assistant would need, such as the exact error or version. Answer or delete them before sending.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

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
            Text("Use Claude for Prompts will be turned off. Anthropic shows a key only once, so keep a copy if you'll want it again.")
        }
    }

    private func save() {
        guard !typed.isEmpty else { return }
        let result = Keychain.save(typed)
        guard result == errSecSuccess else {
            status = "Couldn't save the key: \(Keychain.message(for: result))"
            return
        }
        // Dictations use the new key from now on, without reading it back.
        if Settings.useClaude { Keychain.cache.use(typed) }
        draft = ""
        hasKey = true
        status = Settings.useClaude
            ? "Saved in your keychain."
            : "Saved in your keychain. Turn on Use Claude for Prompts in the menu to use it."
    }

    private func remove() {
        let result = Keychain.remove()
        Settings.useClaude = false
        Keychain.cache.clear()
        hasKey = Keychain.hasKey
        status = result == errSecSuccess
            ? "Key removed. Use Claude for Prompts is off."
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
