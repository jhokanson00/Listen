import Foundation

public enum Output {
    /// Cleans up what the model returned. Returns nil when the reply isn't usable as a
    /// rewrite (empty, a refusal, or the model talking about the transcript), so the
    /// caller can fall back to the transcript itself.
    public static func tidy(_ reply: String, transcript: String) -> String? {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: "<transcript>", with: "")
            .replacingOccurrences(of: "</transcript>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // "Here is the rewritten text:" and similar preambles.
        let preambles = ["here is", "here's", "sure", "rewritten", "certainly", "okay, here"]
        if let firstBreak = text.firstIndex(of: "\n") {
            let firstLine = text[..<firstBreak].lowercased()
            if firstLine.hasSuffix(":"), preambles.contains(where: { firstLine.hasPrefix($0) }) {
                text = String(text[firstBreak...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // One pair of wrapping quotes the model added.
        for (open, close) in [("\"", "\""), ("“", "”")] where text.count > 2 {
            if text.hasPrefix(open), text.hasSuffix(close),
               !transcript.trimmingCharacters(in: .whitespaces).hasPrefix(open) {
                text = String(text.dropFirst(open.count).dropLast(close.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        text = dropInventedBullets(text, transcript: transcript)
        if text.isEmpty { return nil }
        let lower = text.lowercased()
        let refusals = ["i'm sorry", "i am sorry", "i can't", "i cannot", "as an ai",
                        "i apologize", "i'm unable", "i am unable"]
        let spokeThatWay = refusals.contains { transcript.lowercased().contains($0) }
        if !spokeThatWay, refusals.contains(where: { lower.hasPrefix($0) }) { return nil }

        // A rewrite should be roughly the size of what was said. Much longer means the
        // model answered the request instead of rewriting it.
        let spoken = wordCount(transcript), written = wordCount(text)
        if spoken >= 3, written > spoken * 3 + 40 { return nil }
        // A question that comes back without a question mark was answered, not edited;
        // a question mark that wasn't spoken means a statement was turned into a question.
        if transcript.contains("?") != text.contains("?") { return nil }
        // Every number that was said must survive; a missing one means a detail was lost.
        if !Set(numbers(transcript)).isSubset(of: Set(numbers(text))) { return nil }
        // Much shorter means points were dropped, not just fillers.
        if spoken >= 12, Double(written) < Double(spoken) * 0.4 { return nil }
        return text
    }

    /// Removes bullet points made mostly of words that were never said. The small model
    /// sometimes echoes its own instructions ("- No filler words") as requirements.
    static func dropInventedBullets(_ text: String, transcript: String) -> String {
        let spoken = Set(words(transcript))
        func isBullet(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("- ") || trimmed.hasPrefix("• ") || trimmed.hasPrefix("* ")
        }
        let all = text.components(separatedBy: "\n")
        // Bullets that only repeat what the opening sentences already say add nothing.
        let body = Set(words(all.filter { !isBullet($0) }.joined(separator: " ")))
        let lines = all.filter { line in
            guard isBullet(line) else { return true }
            let said = words(line)
            guard !said.isEmpty, !said.allSatisfy(body.contains) else { return false }
            return Double(said.filter(spoken.contains).count) / Double(said.count) >= 0.5
        }
        return lines.map { $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Numbers written as digits ("3", "10", "4.5").
    private static func numbers(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isNumber && $0 != "." })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            .filter { !$0.isEmpty && $0.allSatisfy { $0.isNumber || $0 == "." } }
    }

    /// Lowercased stems of words of three or more letters, for comparing what was said and
    /// written ("use", "uses" and "using" all become "us").
    private static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init).filter { $0.count >= 3 }
            .map { word in
                for suffix in ["ing", "ed", "es", "s", "e"] where word.hasSuffix(suffix) && word.count - suffix.count >= 2 {
                    return String(word.dropLast(suffix.count))
                }
                return word
            }
    }

    /// The transcript with only light, safe fixes, used when no model is available.
    public static func basic(_ transcript: String) -> String {
        var text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = text.first else { return text }
        text.replaceSubrange(text.startIndex...text.startIndex, with: String(first).uppercased())
        return text
    }

    /// Respells vocabulary terms exactly as you wrote them ("swiftui" → "SwiftUI"),
    /// matching whole words regardless of case.
    public static func applyVocabulary(_ vocabulary: [String], to text: String) -> String {
        var text = text
        for term in vocabulary {
            let escaped = NSRegularExpression.escapedPattern(for: term)
            guard let regex = try? NSRegularExpression(pattern: "(?<![\\w.])\(escaped)(?![\\w])",
                                                       options: .caseInsensitive) else { continue }
            text = regex.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text),
                withTemplate: NSRegularExpression.escapedTemplate(for: term))
        }
        return text
    }

    /// Appends the selected text from the front app to a prompt, verbatim, so the model
    /// never gets the chance to alter an error message or a piece of code.
    public static func attach(selection: String?, to prompt: String) -> String {
        guard let selection = selection?.trimmingCharacters(in: .whitespacesAndNewlines),
              !selection.isEmpty else { return prompt }
        let fence = selection.contains("```") ? "~~~~" : "```"
        return "\(prompt)\n\n\(fence)\n\(selection)\n\(fence)"
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }
}

public enum Vocabulary {
    /// One term per line or comma; blanks and duplicates dropped, order kept.
    public static func parse(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0 == "\n" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}
