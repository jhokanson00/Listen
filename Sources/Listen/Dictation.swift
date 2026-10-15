import AppKit
import ListenKit
import os

private let log = Logger(subsystem: "com.jacobhokanson.Listen", category: "dictation")

/// One finished dictation, kept in memory only so you can paste or copy it again.
struct Entry {
    let date: Date
    let heard: String
    let written: String
    let style: Style
}

/// Runs a dictation from shortcut press to paste.
///
/// Hold the shortcut to talk and let go to paste; or tap it once to start and again to
/// stop. Esc cancels.
@MainActor
final class Dictation {
    enum State { case idle, recording, finishing }

    private(set) var state = State.idle
    private(set) var history: [Entry] = []
    var onStateChange: (() -> Void)?

    let hud = HUD()
    private let media = MediaPauser()
    private let listener = Listener()
    private let keys = HotKeys()
    private var front = FrontApp(app: nil, selection: nil)
    private var style = Style.clean
    private var startTask: Task<Void, Error>?
    /// Counts dictations, so work left over from a cancelled one can't touch the next.
    private var generation = 0
    /// Stopping a cancelled dictation's microphone; the next one waits for it.
    private var cleanup: Task<Void, Never>?
    private var screenHints: Task<[String], Never>?
    /// The request to Claude while Listen waits for it, so Esc can skip it.
    private var claudeRequest: Task<ClaudeAttempt, Never>?
    /// The key problem you were last told about, so the notice shows once, not every time.
    private var toldAboutKey: ClaudeKeyCache.State?
    /// Where Listen last pasted, for spacing in fields that don't expose their text.
    private var lastPaste: (field: AXUIElement, text: String, date: Date)?
    private var pressedAt = Date.distantPast
    private var keyDown = false

    /// Keys macOS refused, so the menu can say so.
    var refusedShortcuts: [HotKeys.Action] { keys.refused }

    init() {
        listener.onPartial = { [weak self] text in self?.hud.model.live = text }
        listener.onLevel = { [weak self] level in self?.hud.model.level = level }
        keys.onPress = { [weak self] action in self?.pressed(action) }
        keys.onRelease = { [weak self] action in self?.released(action) }
        keys.registerTalkKeys()
    }

    func prepare() {
        Rewriter.prewarm()
        Task {
            do {
                try await listener.prepareModel { [hud] _ in
                    Task { @MainActor in hud.notice("Downloading Apple's speech model for your language…", for: .seconds(6)) }
                }
            } catch {
                hud.notice(error.localizedDescription, for: .seconds(6))
            }
        }
    }

    // MARK: Shortcut

    private func pressed(_ action: HotKeys.Action) {
        switch action {
        case .cancel:
            cancel()
        case .talk, .talkPrompt:
            guard !keyDown else { return }  // Key repeat.
            keyDown = true
            switch state {
            case .idle: begin(forcePrompt: action == .talkPrompt)
            case .recording: finish()         // Second tap in tap-to-toggle mode.
            case .finishing: break
            }
        }
    }

    private func released(_ action: HotKeys.Action) {
        guard action != .cancel else { return }
        keyDown = false
        // A long hold means hold-to-talk: letting go ends it. A quick tap leaves it running
        // until the next tap.
        if state == .recording, Date().timeIntervalSince(pressedAt) > 0.4 { finish() }
    }

    // MARK: Steps

    private func begin(forcePrompt: Bool) {
        guard Listener.microphoneAllowed else {
            Task {
                if await Listener.requestMicrophone() {
                    hud.notice("Microphone allowed. Press the shortcut again to talk.")
                } else {
                    hud.notice("Listen can't use the microphone. Allow it in System Settings → Privacy & Security → Microphone.", for: .seconds(6))
                }
                onStateChange?()
            }
            return
        }

        let app = NSWorkspace.shared.frontmostApplication
        style = forcePrompt ? .prompt : Settings.style(forBundleID: app?.bundleIdentifier)
        FrontApp.exposeText(of: app)
        front = FrontApp.current(readSelection: style.attachesSelection)
        pressedAt = Date()
        state = .recording
        onStateChange?()

        hud.model.phase = .listening
        hud.model.style = style
        hud.model.withClaude = false
        hud.model.appName = front.name
        hud.model.live = front.selection.map { _ in "Selected text will be attached" } ?? ""
        hud.model.level = 0
        hud.show()
        keys.setCancelEnabled(true)
        media.pause(front: front.app?.processIdentifier)

        let vocabulary = Settings.vocabulary
        let hints: Task<[String], Never>? = Settings.useScreen
            ? Task.detached(priority: .userInitiated) { ScreenReader.terms() } : nil
        screenHints = hints
        generation += 1
        let current = generation
        let previous = cleanup
        startTask = Task {
            await previous?.value
            // Cancelled while the last one was stopping: don't open the microphone at all.
            guard generation == current, !Task.isCancelled else { throw CancellationError() }
            do {
                try await listener.start(vocabulary: vocabulary, hints: hints)
            } catch {
                await listener.cancel()
                guard generation == current else { throw error }
                reset()
                hud.notice(error.localizedDescription, for: .seconds(5))
                throw error
            }
        }
    }

    private func finish() {
        guard state == .recording else { return }
        state = .finishing
        keys.setCancelEnabled(false)
        hud.model.phase = .rewriting
        onStateChange?()

        Task {
            guard (try? await startTask?.value) != nil else { return }
            let stoppedAt = Date()
            let heard: String
            do {
                heard = try await listener.stop()
            } catch {
                reset()
                hud.notice("Transcription failed: \(error.localizedDescription)", for: .seconds(5))
                return
            }
            guard !heard.isEmpty else {
                reset()
                hud.notice("Didn't catch anything.", for: .seconds(1.5))
                return
            }

            hud.model.live = heard
            let heardAt = Date()
            let draft = await write(heard)
            let rewroteAt = Date()
            var written = draft.text
            // The selection goes after the prompt verbatim; it is never sent to Claude.
            if style.attachesSelection { written = Output.attach(selection: front.selection, to: written) }
            if !draft.suggestions.isEmpty { written += "\n\n" + ClaudeRewriter.suggestionsBlock(draft.suggestions) }
            history.insert(Entry(date: Date(), heard: heard, written: written, style: style), at: 0)
            history = Array(history.prefix(20))

            if Settings.keepTestLog {
                TestLog.append(TestLog.Record(
                    date: Date(), app: front.bundleID, style: style, heard: heard, written: written,
                    attempts: draft.attempts, skipped: draft.skipped,
                    selectionAttached: style.attachesSelection && front.selection != nil,
                    screenTerms: await screenHints?.value ?? [],
                    recordingSeconds: stoppedAt.timeIntervalSince(pressedAt),
                    transcribeSeconds: heardAt.timeIntervalSince(stoppedAt),
                    rewriteSeconds: rewroteAt.timeIntervalSince(heardAt),
                    media: media.lastDecision,
                    engine: draft.engine,
                    claudeSeconds: draft.claude?.seconds,
                    claudeFallback: (draft.claude?.failure ?? draft.keyProblem)?.reason,
                    claudeReply: draft.claude?.reply,
                    suggestions: draft.suggestions))
            }

            let pasted = await Paster.paste(spaced(written), into: front.app)
            reset()
            if !pasted {
                Settings.askForAccessibilityOnce()
                hud.notice("Copied. Press ⌘V to paste. Allow Listen in Accessibility settings and it will paste for you.", for: .seconds(6))
            } else if let notice = draft.notice {
                hud.notice(notice, for: .seconds(5))
            } else {
                hud.hide()
            }
        }
    }

    /// The text to paste, and how it was made.
    private struct Draft {
        var text: String
        var suggestions: [String] = []
        /// The on-device attempts, when the on-device rewrite was used.
        var attempts: [Attempt] = []
        var skipped: String?
        /// The request to Claude, when one was made.
        var claude: ClaudeAttempt?
        /// Why no request was made although Use Claude for Prompts is on: the API key
        /// wasn't available.
        var keyProblem: ClaudeFailure?
        /// What to tell you after pasting, if anything.
        var notice: String?

        var engine: String {
            guard let claude, claude.failure == nil else { return "on-device" }
            return claude.engine
        }
    }

    /// Prompt style goes to Claude when Use Claude for Prompts is on and its key is in
    /// memory. Every other style, a single word, and any Claude failure use the on-device
    /// rewrite.
    private func write(_ heard: String) async -> Draft {
        let vocabulary = Settings.vocabulary
        guard style == .prompt, Settings.useClaude, heard.split(separator: " ").count > 1 else {
            return await writeOnDevice(heard, vocabulary: vocabulary)
        }
        // The key comes from memory, never straight from the keychain: a keychain read can
        // wait on a macOS prompt, and this runs on the main thread with music paused.
        let key: String
        switch Keychain.cache.key {
        case .success(let saved):
            key = saved
            toldAboutKey = nil
        case .failure(let problem):
            if Keychain.cache.state == .off { Keychain.cache.load() }  // For next time.
            var draft = await writeOnDevice(heard, vocabulary: vocabulary)
            draft.keyProblem = problem
            draft.notice = keyNotice()
            return draft
        }

        hud.model.withClaude = true
        // The on-device rewrite runs alongside, so when Claude fails or is slow its text is
        // ready and the fallback costs no extra wait. It's dropped when Claude succeeds.
        let onDevice = Task { await Rewriter.rewrite(heard, style: .prompt, vocabulary: vocabulary) }
        let model = Settings.claudeModel, suggest = Settings.claudeSuggestContext
        let request = Task {
            await ClaudeRewriter.rewrite(heard, key: key, model: model, suggestContext: suggest, vocabulary: vocabulary)
        }
        // A long prompt can take Claude a while: Esc stops waiting and pastes the on-device
        // rewrite, which is usually ready by then.
        claudeRequest = request
        keys.setCancelEnabled(true)
        let claude = await request.value
        claudeRequest = nil
        keys.setCancelEnabled(false)
        if case .success(let reply) = claude.result {
            onDevice.cancel()
            return Draft(text: reply.message, suggestions: reply.suggestions, claude: claude)
        }
        let rewrite = await onDevice.value
        return Draft(text: rewrite.text, attempts: rewrite.attempts, skipped: rewrite.skipped, claude: claude,
                     notice: Self.notice(for: claude.failure))
    }

    private func writeOnDevice(_ heard: String, vocabulary: [String]) async -> Draft {
        let rewrite = await Rewriter.rewrite(heard, style: style, vocabulary: vocabulary)
        return Draft(text: rewrite.text, attempts: rewrite.attempts, skipped: rewrite.skipped)
    }

    /// Says once that the keychain wouldn't give the key, until that changes. A missing key
    /// isn't news (the menu already shows Use Claude for Prompts greyed out), and while the
    /// key is still being read macOS is likely showing its own prompt.
    private func keyNotice() -> String? {
        let state = Keychain.cache.state
        guard case .failed(.unreadable) = state, state != toldAboutKey else { return nil }
        toldAboutKey = state
        return "Couldn't read your Claude API key from the keychain, so this was written on this Mac. Save the key again under Claude Settings… in the menu."
    }

    /// What to tell you when Claude couldn't be used for a reason that won't fix itself.
    /// Busy, rate-limited, offline, slow, skipped or declined requests fall back silently.
    private static func notice(for failure: ClaudeFailure?) -> String? {
        switch failure {
        case .rejectedKey?: "Claude rejected the API key. Check it under Claude Settings… in the menu."
        case .failed(let status, _)?: "Claude returned an error (HTTP \(status)), so it was written on this Mac."
        default: nil
        }
    }

    /// The text with a leading space if it would otherwise run into the text before the
    /// cursor. Apps that don't expose their text (some terminals and Electron apps) fall
    /// back to what Listen itself last pasted into the same field.
    private func spaced(_ text: String) -> String {
        let field = FrontApp.focusedField(in: front.app)
        var previous = field.flatMap(FrontApp.characterBeforeCursor(in:))
        // Only when the field reports it still holds text: after sending a message the
        // field is empty, and a leading space would be wrong.
        if previous == nil, let field, FrontApp.characterCount(of: field) ?? 0 > 0,
           let last = lastPaste, CFEqual(field, last.field), Date().timeIntervalSince(last.date) < 600 {
            previous = last.text.last
        }
        let result = Output.spaced(text, after: previous)
        if let field { lastPaste = (field, result, Date()) }
        // What the spacing check could see, never the text itself.
        let kind = previous.map { $0.isWhitespace ? "space" : $0.isLetter || $0.isNumber ? "word" : "punctuation" } ?? "none"
        log.info("""
            spacing in \(self.front.bundleID ?? "?", privacy: .public): field \(field != nil ? "found" : "missing", privacy: .public),             characters \(field.flatMap(FrontApp.characterCount(of:)).map(String.init) ?? "unknown", privacy: .public),             before cursor \(kind, privacy: .public), added space \(result != text, privacy: .public)
            """)
        return result
    }

    private func cancel() {
        // Esc while Claude writes a prompt: stop waiting and paste the on-device rewrite.
        if state == .finishing, let claudeRequest {
            claudeRequest.cancel()
            hud.model.withClaude = false
            return
        }
        guard state == .recording else { return }
        let start = startTask
        // A new number, so the cancelled start can't reset or show an error afterwards, and
        // stop it now: the next dictation waits for it before opening the microphone.
        generation += 1
        start?.cancel()
        reset()
        cleanup = Task {
            _ = try? await start?.value
            await listener.cancel()
        }
        hud.hide()
    }

    /// Call when Listen quits, so music isn't left paused or the Mac muted.
    func shutdown() {
        media.releaseNow()
    }

    private func reset() {
        state = .idle
        media.resume()
        startTask = nil
        keys.setCancelEnabled(false)
        onStateChange?()
    }

    // MARK: History

    func paste(_ entry: Entry) {
        Task { await Paster.paste(entry.written, into: NSWorkspace.shared.frontmostApplication) }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
