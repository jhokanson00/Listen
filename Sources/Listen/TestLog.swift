import AppKit
import ListenKit

/// An opt-in record of dictations for tuning Listen: what was heard, what each rewrite
/// attempt returned, and what was pasted. Off by default. When on, it's a JSON Lines file
/// readable only by you, and ListenEval can replay it against newer instructions.
enum TestLog {
    struct Record: Codable {
        let date: Date
        let app: String?
        let style: Style
        let heard: String
        let written: String
        let attempts: [Attempt]
        let skipped: String?
        let selectionAttached: Bool
        let screenTerms: [String]
        let recordingSeconds: Double
        /// From letting go to the final transcript.
        let transcribeSeconds: Double
        /// From the transcript to the text to paste, including any retry.
        let rewriteSeconds: Double
        /// What Pause Music While Listening saw and did.
        let media: String
        /// What wrote the text: "on-device", or "claude:<model>" naming the model that
        /// answered, with "(fallback from <model>)" when it wasn't the one asked for.
        let engine: String
        /// How long Claude took, when it was asked (Use Claude for Prompts).
        let claudeSeconds: Double?
        /// Why Claude's text wasn't used, when Use Claude for Prompts was on: including no
        /// request at all because the API key couldn't be read.
        let claudeFallback: String?
        /// Claude's reply before the checks. Never the API key, which stays in the Keychain.
        let claudeReply: String?
        /// Questions for missing context pasted below the prompt.
        let suggestions: [String]
    }

    static var url: URL {
        URL.applicationSupportDirectory.appending(path: "Listen/test-log.jsonl")
    }

    static var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    static func append(_ record: Record) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var line = try? encoder.encode(record) else { return }
        line.append(0x0A)

        let manager = FileManager.default
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                     attributes: [.posixPermissions: 0o700])
        if !manager.fileExists(atPath: url.path) {
            manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }

    static func reveal() {
        if exists { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}
