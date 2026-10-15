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
        hud.model.appName = front.name
        hud.model.live = front.selection.map { _ in "Selected text will be attached" } ?? ""
        hud.model.level = 0
        hud.show()
        keys.setCancelEnabled(true)
        media.pause()

        let vocabulary = Settings.vocabulary
        let hints: Task<[String], Never>? = Settings.useScreen
            ? Task.detached(priority: .userInitiated) { ScreenReader.terms() } : nil
        screenHints = hints
        generation += 1
        let current = generation
        let previous = cleanup
        startTask = Task {
            await previous?.value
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
            let rewrite = await Rewriter.rewrite(heard, style: style, vocabulary: Settings.vocabulary)
            let rewroteAt = Date()
            var written = rewrite.text
            if style.attachesSelection { written = Output.attach(selection: front.selection, to: written) }
            history.insert(Entry(date: Date(), heard: heard, written: written, style: style), at: 0)
            history = Array(history.prefix(20))

            if Settings.keepTestLog {
                TestLog.append(TestLog.Record(
                    date: Date(), app: front.bundleID, style: style, heard: heard, written: written,
                    attempts: rewrite.attempts, skipped: rewrite.skipped,
                    selectionAttached: style.attachesSelection && front.selection != nil,
                    screenTerms: await screenHints?.value ?? [],
                    recordingSeconds: stoppedAt.timeIntervalSince(pressedAt),
                    transcribeSeconds: heardAt.timeIntervalSince(stoppedAt),
                    rewriteSeconds: rewroteAt.timeIntervalSince(heardAt),
                    media: media.lastDecision))
            }

            let pasted = await Paster.paste(spaced(written), into: front.app)
            reset()
            if pasted {
                hud.hide()
            } else {
                Settings.askForAccessibilityOnce()
                hud.notice("Copied. Press ⌘V to paste. Allow Listen in Accessibility settings and it will paste for you.", for: .seconds(6))
            }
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
        guard state == .recording else { return }
        let start = startTask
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

    /// Tries each way of silencing the output for 3 seconds, so you can say which works on
    /// this Mac. Play some music first.
    func testMuteMethods() {
        Task {
            for method in Silencer.Method.allCases {
                let silencer = await Silencer.start(method)
                if let silencer, silencer.failure == nil {
                    hud.notice("Mute test \(method.title): is the music silent now?", for: .seconds(3))
                    try? await Task.sleep(for: .seconds(3))
                } else {
                    hud.notice("Mute test \(method.title) couldn't start: \(silencer?.failure ?? "timed out")", for: .seconds(3))
                    try? await Task.sleep(for: .seconds(3))
                }
                silencer?.stop()
                try? await Task.sleep(for: .seconds(1.5))
            }
            hud.notice("Mute test done. Which of A, B and C went silent?", for: .seconds(8))
        }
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
