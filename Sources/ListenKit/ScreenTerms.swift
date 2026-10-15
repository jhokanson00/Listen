import Foundation

/// Picks the distinctive words out of what's on screen (identifiers, file names, names,
/// acronyms) to give the speech engine as hints. Ordinary words are left out: the engine
/// already knows them, and hints work best when they're few and specific.
public enum ScreenTerms {
    public static func extract(from texts: [String], limit: Int = 100) -> [String] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for text in texts {
            for raw in text.split(whereSeparator: { $0.isWhitespace || separators.contains($0) }) {
                let token = raw.trimmingCharacters(in: edgePunctuation)
                guard isDistinctive(token) else { continue }
                if counts[token] == nil { order.append(token) }
                counts[token, default: 0] += 1
            }
        }
        // Most frequent first; ties keep the order they appeared on screen.
        let ranked = order.enumerated().sorted { a, b in
            let (ca, cb) = (counts[a.element]!, counts[b.element]!)
            return ca != cb ? ca > cb : a.offset < b.offset
        }
        return ranked.prefix(limit).map(\.element)
    }

    static func isDistinctive(_ token: String) -> Bool {
        guard (2...40).contains(token.count),
              token.count >= 3 || token.contains(where: \.isNumber),
              token.contains(where: \.isLetter),
              !token.contains("://"), !token.contains("@"),
              token.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) })
        else { return false }

        let letters = token.filter(\.isLetter)
        let inner = token.dropFirst()
        if token.contains("_") { return true }                                  // snake_case
        if token.contains(where: \.isNumber) { return true }                    // v2, utf8, S3
        if token.contains("."), let ext = token.split(separator: ".").last,
           (1...5).contains(ext.count), ext.allSatisfy(\.isLetter) { return true }  // auth.swift
        if inner.contains(where: \.isUppercase), inner.contains(where: \.isLowercase) { return true }  // camelCase
        if letters.count >= 2, letters.allSatisfy(\.isUppercase) { return token.count <= 8 }  // API, JSON
        if token.contains("-"), token.split(separator: "-").count >= 2 { return true }  // my-repo
        if let first = token.first, first.isUppercase,
           !common.contains(token.lowercased()) { return true }                // names
        return false
    }

    private static let separators: Set<Character> = ["(", ")", "[", "]", "{", "}", "<", ">", ",", ";", ":",
                                                     "\"", "'", "`", "|", "=", "+", "*", "/", "\\", "!", "?",
                                                     "#", "$", "%", "&", "^", "~", "“", "”", "‘", "’"]
    private static let edgePunctuation = CharacterSet(charactersIn: ".-_")

    /// Common words that are capitalized only because they start a sentence or a label.
    private static let common: Set<String> = [
        "the", "this", "that", "these", "those", "there", "then", "than", "they", "them", "their",
        "what", "when", "where", "which", "while", "who", "why", "how", "with", "without", "from",
        "into", "onto", "over", "under", "about", "after", "before", "and", "but", "for", "not",
        "you", "your", "yours", "our", "ours", "his", "her", "its", "all", "any", "some", "each",
        "every", "one", "two", "three", "new", "old", "open", "close", "save", "edit", "view", "file",
        "help", "window", "find", "search", "settings", "preferences", "cancel", "done", "back",
        "next", "previous", "show", "hide", "add", "remove", "delete", "copy", "paste", "undo",
        "redo", "select", "home", "today", "yesterday", "tomorrow", "monday", "tuesday",
        "wednesday", "thursday", "friday", "saturday", "sunday", "january", "february", "march",
        "april", "may", "june", "july", "august", "september", "october", "november", "december",
        "yes", "okay", "please", "thanks", "thank", "hello", "also", "just", "more", "less", "most",
        "other", "only", "same", "such", "very", "can", "could", "would", "should", "will", "may",
        "might", "must", "has", "have", "had", "was", "were", "are", "been", "being", "did", "does",
        "use", "using", "used", "run", "running", "build", "error", "warning", "info", "note",
        "total", "name", "type", "value", "status", "date", "time", "size", "kind", "none", "off",
        "general", "untitled", "document", "page", "tab", "tabs", "menu", "share", "send", "reply",
        "inbox", "message", "messages", "sent", "draft", "drafts", "trash", "archive", "here",
        "now", "still", "however", "because", "if", "else", "let", "var", "func", "return",
        "true", "false", "nil", "null", "public", "private", "static", "import", "class", "struct",
    ]
}
