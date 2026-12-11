import AppKit
import ListenKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    private let dictation = Dictation()
    private let vocabularyWindow = VocabularyWindow()
    private let claudeWindow = ClaudeSettingsWindow()
    private var statusItem: NSStatusItem!

    /// A menu bar app shows no menus of its own, but text fields still get ⌘V, ⌘C, ⌘X, ⌘A
    /// and ⌘Z from the main menu's Edit items. Without them, pasting an API key or a list
    /// of words into Listen's windows does nothing.
    private static func editMenu() -> NSMenu {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        NSApp.mainMenu = Self.editMenu()
        updateIcon()
        dictation.onStateChange = { [weak self] in self?.updateIcon() }
        dictation.prepare()
        // Read the API key now, in the background, so the first prompt doesn't wait for the
        // keychain (or for its prompt, if macOS shows one).
        if Settings.useClaude { Keychain.cache.load() }
        Updates.start()
    }

    private func updateIcon() {
        statusItem.button?.image = MenuIcon.image(listening: dictation.state != .idle)
    }

    // MARK: Menu (rebuilt each time it opens, so it always shows current state)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let refused = dictation.refusedShortcuts
        menu.addItem(info(refused.contains(.talk)
            ? "⌥Space is used by another app"
            : "Hold ⌥Space to talk, or tap to start and stop"))
        menu.addItem(info(refused.contains(.talkPrompt)
            ? "⌥⇧Space is used by another app"
            : "⌥⇧Space always writes a prompt"))

        if !Listener.microphoneAllowed {
            menu.addItem(.separator())
            menu.addItem(item("Allow Microphone…", #selector(openMicrophoneSettings)))
        }
        if !Paster.allowed {
            if Listener.microphoneAllowed { menu.addItem(.separator()) }
            menu.addItem(item("Allow Pasting (Accessibility)…", #selector(openAccessibilitySettings)))
        }
        if let reason = Rewriter.unavailableReason {
            menu.addItem(info(reason))
        }

        menu.addItem(.separator())
        menu.addItem(styleMenu())
        menu.addItem(item("Vocabulary…", #selector(showVocabulary)))
        let hasKey = Keychain.hasKey
        let claude = item("Use Claude for Prompts", #selector(toggleUseClaude))
        claude.state = Settings.useClaude && hasKey ? .on : .off
        claude.isEnabled = hasKey
        claude.toolTip = hasKey
            ? "Sends the text of Prompt-style dictations to Anthropic for Claude to write the prompt. Audio and selected text stay on this Mac."
            : "Save an Anthropic API key in Claude Settings… first."
        menu.addItem(claude)
        menu.addItem(item("Claude Settings…", #selector(showClaudeSettings)))
        let screen = item("Use Screen to Improve Hearing", #selector(toggleUseScreen))
        screen.state = Settings.useScreen ? .on : .off
        screen.toolTip = "Listens for unusual words shown in the front window on each display. Needs Accessibility. Nothing is kept."
        menu.addItem(screen)
        let media = item("Pause Music While Listening", #selector(togglePauseMedia))
        media.state = Settings.pauseMedia ? .on : .off
        menu.addItem(media)
        menu.addItem(historyMenu())
        menu.addItem(testLogMenu())

        menu.addItem(.separator())
        let login = item("Open at Login", #selector(toggleLaunchAtLogin))
        login.state = Settings.launchAtLogin ? .on : .off
        menu.addItem(login)
        menu.addItem(item("Check for Updates…", #selector(checkForUpdates)))
        menu.addItem(item("Quit Listen", #selector(quit), key: "q"))
    }

    private func styleMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        let auto = item("Automatic (by app)", #selector(chooseStyle(_:)))
        auto.state = Settings.styleOverride == nil ? .on : .off
        menu.addItem(auto)
        menu.addItem(.separator())
        for style in Style.allCases {
            let entry = item(style.title, #selector(chooseStyle(_:)))
            entry.representedObject = style.rawValue
            entry.state = Settings.styleOverride == style ? .on : .off
            menu.addItem(entry)
        }
        parent.submenu = menu
        return parent
    }

    private func historyMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        if dictation.history.isEmpty {
            menu.addItem(info("Nothing yet. Recent dictations are kept until Listen quits."))
        }
        for (index, entry) in dictation.history.enumerated() {
            let line = entry.written.replacingOccurrences(of: "\n", with: " ")
            let row = NSMenuItem(title: line.count > 60 ? line.prefix(60) + "…" : line, action: nil, keyEquivalent: "")
            let actions = NSMenu()
            for (title, selector) in [("Paste", #selector(pasteEntry(_:))),
                                      ("Copy", #selector(copyEntry(_:))),
                                      ("Copy What You Said", #selector(copyHeard(_:)))] {
                let action = item(title, selector)
                action.tag = index
                actions.addItem(action)
            }
            row.submenu = actions
            menu.addItem(row)
        }
        parent.submenu = menu
        return parent
    }

    private func testLogMenu() -> NSMenuItem {
        let parent = NSMenuItem(title: "Test Log", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.addItem(info("Saves each dictation to a file on this Mac for tuning Listen."))
        let keep = item("Keep Test Log", #selector(toggleTestLog))
        keep.state = Settings.keepTestLog ? .on : .off
        menu.addItem(keep)
        let reveal = item("Show in Finder", #selector(revealTestLog))
        reveal.isEnabled = TestLog.exists
        menu.addItem(reveal)
        let clear = item("Delete Test Log", #selector(clearTestLog))
        clear.isEnabled = TestLog.exists
        menu.addItem(clear)
        parent.submenu = menu
        return parent
    }

    /// The menu enables items itself (autoenablesItems) and would turn back on an item set
    /// to disabled above, such as Use Claude for Prompts with no key saved. Keep what
    /// menuNeedsUpdate decided.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { menuItem.isEnabled }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    // MARK: Actions

    @objc private func chooseStyle(_ sender: NSMenuItem) {
        Settings.styleOverride = (sender.representedObject as? String).flatMap(Style.init(rawValue:))
    }

    @objc private func showVocabulary() { vocabularyWindow.show() }

    @objc private func showClaudeSettings() { claudeWindow.show() }

    /// Reads the key in the background when turned on, so any keychain prompt appears now
    /// rather than in the middle of a dictation, and forgets it when turned off.
    @objc private func toggleUseClaude() {
        Settings.useClaude.toggle()
        if Settings.useClaude { Keychain.cache.load() } else { Keychain.cache.clear() }
    }

    @objc private func pasteEntry(_ sender: NSMenuItem) {
        guard dictation.history.indices.contains(sender.tag) else { return }
        dictation.paste(dictation.history[sender.tag])
    }

    @objc private func copyEntry(_ sender: NSMenuItem) {
        guard dictation.history.indices.contains(sender.tag) else { return }
        dictation.copy(dictation.history[sender.tag].written)
    }

    @objc private func copyHeard(_ sender: NSMenuItem) {
        guard dictation.history.indices.contains(sender.tag) else { return }
        dictation.copy(dictation.history[sender.tag].heard)
    }

    @objc private func openMicrophoneSettings() {
        Task {
            if await !Listener.requestMicrophone() {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            }
        }
    }

    @objc private func openAccessibilitySettings() { Paster.openSettings() }

    @objc private func toggleUseScreen() { Settings.useScreen.toggle() }

    func applicationWillTerminate(_ notification: Notification) {
        dictation.shutdown()
    }

    @objc private func togglePauseMedia() { Settings.pauseMedia.toggle() }

    @objc private func toggleTestLog() { Settings.keepTestLog.toggle() }

    @objc private func revealTestLog() { TestLog.reveal() }

    @objc private func clearTestLog() { TestLog.clear() }

    @objc private func toggleLaunchAtLogin() { Settings.launchAtLogin.toggle() }

    @objc private func checkForUpdates() { Updates.checkForUpdates() }

    @objc private func quit() { NSApp.terminate(nil) }
}
