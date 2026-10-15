import Foundation

/// How a transcript is turned into the text that gets pasted.
public enum Style: String, CaseIterable, Codable, Sendable {
    /// Exactly what the speech engine heard. No model involved.
    case raw
    /// Punctuation, fillers and false starts fixed; your words kept.
    case clean
    /// Clean, and kept short and casual for chat apps.
    case message
    /// Clean, in paragraphs, for email.
    case email
    /// Restructured into a clear request for an AI assistant or coding agent.
    case prompt

    public var title: String {
        switch self {
        case .raw: "Raw"
        case .clean: "Clean"
        case .message: "Message"
        case .email: "Email"
        case .prompt: "Prompt"
        }
    }

    /// Whether the selected text in the front app is attached as context.
    public var attachesSelection: Bool { self == .prompt }

    /// Picks a style from the app you're typing into.
    public static func automatic(forBundleID bundleID: String?) -> Style {
        guard let id = bundleID?.lowercased() else { return .clean }
        if promptApps.contains(where: { id.hasPrefix($0) }) { return .prompt }
        if messageApps.contains(where: { id.hasPrefix($0) }) { return .message }
        if emailApps.contains(where: { id.hasPrefix($0) }) { return .email }
        return .clean
    }

    /// AI chat apps, code editors and terminals: where you're usually talking to a model.
    static let promptApps = [
        "com.anthropic.claude",       // Claude desktop (and Claude Code inside it)
        "com.openai.chat",            // ChatGPT
        "com.openai.codex",
        "com.todesktop.230313mzl4w4u92",  // Cursor
        "com.exafunction.windsurf",
        "com.microsoft.vscode",
        "com.apple.dt.xcode",
        "dev.zed.zed",
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.warp",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "co.zeit.hyper",
        "ai.perplexity",
    ]

    static let messageApps = [
        "com.tinyspeck.slackmacgap",
        "com.apple.mobilesms",
        "net.whatsapp.whatsapp",
        "com.hnc.discord",
        "org.whispersystems.signal-desktop",
        "ru.keepcoder.telegram",
        "com.microsoft.teams",
    ]

    static let emailApps = [
        "com.apple.mail",
        "com.microsoft.outlook",
        "com.readdle.smartemail",
        "com.superhuman",
        "com.dearnode.orbit",
    ]
}
