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
        // An embedded question may become an indirect one: "I'm wondering, are we…?" →
        // "I'm wondering if we…".
        if transcript.contains("?") != text.contains("?"), !isIndirectQuestion(text, from: transcript),
           !(text.contains("?") && soundsLikeQuestion(transcript)) { return nil }
        // Content copied from the instructions' examples instead of what was said.
        if borrowedFromExamples(text, transcript: transcript).count >= 2 { return nil }
        // A name or greeting that was never said ("Hi Tom," from an example) is invented.
        if !inventedNames(in: text, transcript: transcript).isEmpty { return nil }
        // Every number that was said must survive, unless the speaker corrected one away
        // ("fifty thousand, sorry, sixty").
        let corrected = correctionCues.contains { transcript.lowercased().contains($0) }
        if !corrected, !Set(numbers(transcript)).isSubset(of: Set(numbers(text))) { return nil }
        // Much shorter means points were dropped, not just fillers.
        if spoken >= 12, Double(written) < Double(spoken) * 0.4 { return nil }
        // A changed number of negatives flips the meaning ("don't not include" → "don't
        // include", "I said probably" → "I said no").
        // A negative in an abandoned fragment ("not the, just the, like not the active
        // ones") may go; one that was never said may not appear.
        // Negatives that are part of a correction phrase ("no wait", "sorry, not") go with it.
        let lostNegations = negations(withoutCorrectionPhrases(transcript)) - negations(text)
        if lostNegations < 0 || lostNegations > abandonedNegations(transcript) { return nil }
        // Most of what was said must still be there, and most of what's written must have
        // been said: catches dropped asides and sentences, softened swearing, and replies in
        // another language or answers instead of rewrites.
        let said = Set(contentWords(transcript)), wrote = Set(contentWords(text))
        // A correction legitimately deletes what it replaced, so coverage isn't checked then.
        if said.count >= 4, !corrected {
            let kept = Double(said.intersection(wrote).count) / Double(said.count)
            if kept < 0.7 { return nil }
        }
        if wrote.count >= 4 {
            let grounded = Double(wrote.intersection(said).count) / Double(wrote.count)
            if grounded < 0.6 { return nil }
        }
        return text
    }

    /// Capitalized words in the middle of a sentence that the speaker never said, other
    /// than "I": names the model made up.
    static func inventedNames(in text: String, transcript: String) -> [String] {
        let said = Set(transcript.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        var invented: [String] = []
        var sentenceStart = true
        for token in text.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
            let word = token.trimmingCharacters(in: .punctuationCharacters)
            // Bullet markers and other non-words don't end or start a sentence.
            defer { if !word.isEmpty { sentenceStart = token.last.map { ".!?:;".contains($0) } ?? false } }
            guard !sentenceStart, let first = word.first, first.isUppercase, word != "I",
                  !word.hasPrefix("I'"), word.contains(where: \.isLowercase),
                  !word.lowercased().split(whereSeparator: { !$0.isLetter }).allSatisfy({ said.contains(String($0)) })
            else { continue }
            invented.append(word)
        }
        return invented
    }

    /// Content words in a rewrite that the speaker never said but the worked examples
    /// contain ("weekly", "monthly"): the model copying an example.
    static func borrowedFromExamples(_ text: String, transcript: String) -> [String] {
        let said = Set(contentWords(transcript))
        let examples = Set(Instructions.exampleWords.map(stem))
        return Set(contentWords(text)).filter { !said.contains($0) && examples.contains($0) && $0.count >= 4 }.sorted()
    }

    /// Whether a sentence in the transcript is worded as a question even though the speech
    /// engine ended it with a period ("Is having the credential there the right place.").
    static func soundsLikeQuestion(_ transcript: String) -> Bool {
        let starters: Set<String> = ["is", "are", "was", "were", "do", "does", "did", "can", "could", "should",
                                     "would", "will", "have", "has", "what", "why", "how", "where", "when", "who",
                                     "which", "isn't", "aren't", "don't", "doesn't", "shouldn't", "can't"]
        return transcript.split(whereSeparator: { ".!?\n".contains($0) }).contains { sentence in
            let first = sentence.split(separator: " ").first.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
            return first.map(starters.contains) ?? false
        }
    }

    /// Whether a rewrite turned a spoken question into an indirect one ("I'm wondering, are
    /// we…?" → "I'm wondering if we…"), which keeps the meaning without a question mark.
    public static func isIndirectQuestion(_ text: String, from transcript: String) -> Bool {
        !text.contains("?")
            && ["wonder", "curious", "not sure", "asking"].contains { transcript.lowercased().contains($0) }
            && [" if ", " whether "].contains { text.lowercased().contains($0) }
    }

    /// Removes bullet points made mostly of words that were never said. The small model
    /// sometimes echoes its own instructions ("- No filler words") as requirements.
    static func dropInventedBullets(_ text: String, transcript: String) -> String {
        let spoken = Set(contentWords(transcript))
        func isBullet(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("- ") || trimmed.hasPrefix("• ") || trimmed.hasPrefix("* ")
        }
        let all = text.components(separatedBy: "\n")
        // Bullets that only repeat what the opening sentences already say add nothing.
        let body = Set(contentWords(all.filter { !isBullet($0) }.joined(separator: " ")))
        let lines = all.filter { line in
            guard isBullet(line) else { return true }
            let said = contentWords(line)
            guard !said.isEmpty else { return false }
            // Mostly a repeat of the opening sentences, or mostly words never spoken.
            let repeated = Double(said.filter(body.contains).count) / Double(said.count)
            let grounded = Double(said.filter(spoken.contains).count) / Double(said.count)
            return repeated < 0.5 && grounded >= 0.67
        }
        return lines.map { $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static let correctionCues = ["no wait", "sorry", "i mean", "actually no", "actually, no",
                                 "scratch that", "correction", "make that", "or maybe", "no, ",
                                 "not that"]

    private static let fillers: Set<String> = [
        "um", "uh", "umm", "uhh", "hmm", "like", "know", "mean", "well", "basically",
        "literally", "actually", "really", "just", "okay", "kind", "sort", "yeah", "right",
        "wait", "sorry", "scratch", "that", "the", "and", "you", "this", "with", "for",
        // Generic verbs a rewrite adds to phrase a request ("make it fast", "add …").
        "make", "add", "use", "keep", "include", "ensure", "should", "need", "want", "please",
    ].reduce(into: Set<String>()) { $0.insert(stem($1)) }

    /// Stems of the words that carry meaning: what was said minus fillers.
    static func contentWords(_ text: String) -> [String] {
        words(text).filter { !fillers.contains($0) }
    }

    /// How many negatives a text contains ("not", "never", "don't", …).
    static func negations(_ text: String) -> Int {
        let lower = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let tokens = lower.split(whereSeparator: { !$0.isLetter && $0 != "'" })
        return tokens.filter { ["not", "no", "never", "nothing", "nobody", "nowhere", "neither", "nor", "cannot"].contains($0) || $0.hasSuffix("n't") }.count
    }

    /// The text without correction phrases that contain a negative, whose negative is
    /// expected to disappear along with what it corrected.
    static func withoutCorrectionPhrases(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?i)\b(?:no,? wait|actually,? no|sorry,? not|scratch that|not that)\b"#,
                                  with: " ", options: .regularExpression)
    }

    /// Capitalizes the first letter of each sentence ("…automatically? yes" → "Yes").
    public static func sentenceCase(_ text: String) -> String {
        var result = ""
        var capitalizeNext = true
        for character in text {
            if capitalizeNext, character.isLetter {
                result += character.uppercased()
                capitalizeNext = false
                continue
            }
            result.append(character)
            if ".?!".contains(character) { capitalizeNext = true }
            else if !character.isWhitespace && !character.isLetter { capitalizeNext = capitalizeNext && "\"“(".contains(character) }
            else if character.isLetter { capitalizeNext = false }
        }
        return result
    }

    /// Negatives that start a fragment the speaker abandoned: a negative followed by at
    /// most two words and a comma ("not the, just the…").
    static func abandonedNegations(_ text: String) -> Int {
        let pattern = try! NSRegularExpression(pattern: "(?i)\\b(?:not|no|never|\\w+n't)\\b(?:\\s+\\w+){1,2},")
        return pattern.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    /// Numbers written as digits, compared by their digits alone so formatting the model
    /// adds doesn't count as a change ("330" and "3:30", "1200000" and "1,200,000").
    public static func numbers(_ text: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: "\\d+(?:[.,:]\\d+)*")
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { text[$0].filter(\.isNumber) }
        }
    }

    /// Lowercased stems of words of three or more letters, for comparing what was said and
    /// written ("use", "uses" and "using" all become "us").
    private static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init).filter { $0.count >= 3 }
            .map(stem)
    }

    static func stem(_ word: String) -> String {
        for suffix in ["ing", "ed", "es", "s", "e"] where word.hasSuffix(suffix) && word.count - suffix.count >= 2 {
            return String(word.dropLast(suffix.count))
        }
        return word
    }

    /// The transcript with only light, safe fixes, used when no model is available.
    public static func basic(_ transcript: String, keepFillers: Bool = false) -> String {
        // Hesitation sounds carry no meaning, so dropping them is always safe.
        var text = keepFillers ? transcript : transcript.replacingOccurrences(
            of: "(?i)\\b(um+|uh+|erm+|hmm+)\\b[,.]?\\s*", with: "", options: .regularExpression)
        // Stutters: "the, the, the site" → "the site".
        if !keepFillers {
            text = text.replacingOccurrences(of: "(?i)\\b(\\w+)(?:, \\1\\b)+", with: "$1", options: .regularExpression)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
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

    /// A dictation split at spoken item numbers ("number one, … for number two, …"), so each
    /// answer can be rewritten on its own and numbered exactly as said. nil unless at least
    /// two numbers were said, starting at one and counting up by one.
    public struct NumberedItems: Equatable, Sendable {
        public let intro: String
        public let items: [String]
    }

    public static func numberedItems(_ text: String) -> NumberedItems? {
        let words = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
                     "nine": 9, "ten": 10]
        let pattern = try! NSRegularExpression(
            pattern: #"(?i)(?:\band\s+)?(?:\bfor\s+)?(?:\bnumber\s+|#\s?)(one|two|three|four|five|six|seven|eight|nine|ten|\d{1,2})\b[,:.]?\s*"#)
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var numbers: [Int] = []
        for match in matches {
            guard let range = Range(match.range(at: 1), in: text) else { return nil }
            let token = text[range].lowercased()
            guard let n = words[token] ?? Int(token) else { return nil }
            numbers.append(n)
        }
        guard numbers.count >= 2, numbers == Array(1...numbers.count) else { return nil }

        func trimmed(_ part: Substring) -> String {
            part.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;")))
        }
        var items: [String] = []
        for (index, match) in matches.enumerated() {
            let start = Range(match.range, in: text)!.upperBound
            let end = index + 1 < matches.count ? Range(matches[index + 1].range, in: text)!.lowerBound : text.endIndex
            items.append(trimmed(text[start..<end]))
        }
        guard items.allSatisfy({ !$0.isEmpty }) else { return nil }
        let intro = trimmed(text[..<Range(matches[0].range, in: text)!.lowerBound])
        return NumberedItems(intro: intro, items: items)
    }

    /// Joins rewritten parts back into a numbered list under an optional lead line.
    public static func numberedList(intro: String, items: [String]) -> String {
        var lead = intro.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = lead.last, ",;.".contains(last) { lead.removeLast() }
        let list = items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return lead.isEmpty ? list : "\(lead):\n\(list)"
    }

    /// Turns spoken punctuation into the real thing: "quote … end quote" becomes quotation
    /// marks in every style. Exact substitutions, so the model can't get them wrong.
    public static func spokenPunctuation(_ text: String) -> String {
        replacing(#"(?i)\b(?:open )?quote[,:]? (.+?)[,.]? (?:end quote|close quote|unquote)\b"#, in: text, with: "“$1”")
    }

    /// For prompts: spoken code syntax becomes code. "auth dot swift" → auth.swift,
    /// "user underscore id" → user_id, "localhost colon 3000 slash settings" →
    /// localhost:3000/settings.
    public static func spokenCode(_ text: String) -> String {
        var text = replacing(#"(?i)\blocal host\b"#, in: text, with: "localhost")
        let extensions = "swift|js|ts|tsx|jsx|py|rb|go|rs|java|kt|c|h|m|cpp|cs|php|json|ya?ml|toml|md|txt|html|css|scss|sh|zsh|sql|xml|plist|env|lock|csv|com|io|dev|org|net|app|ai"
        text = replacing(#"(?i)(\w) dot ("# + extensions + #")\b"#, in: text, with: "$1.$2", lowercasingGroup: 2)
        for _ in 0..<4 {  // Chains: a underscore b underscore c.
            text = replacing(#"(?i)(\w) underscore (\w)"#, in: text, with: "$1_$2")
        }
        text = replacing(#"(?i)(\w) colon (\d+)"#, in: text, with: "$1:$2")
        text = replacing(#"(?i)(\w|:\d+) slash (\w)"#, in: text, with: "$1/$2")
        return text
    }

    private static func replacing(_ pattern: String, in text: String, with template: String,
                                  lowercasingGroup group: Int? = nil) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        guard let group else {
            return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                  withTemplate: template)
        }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: text) else { continue }
            var replacement = regex.replacementString(for: match, in: text, offset: 0, template: template)
            if let lower = Range(match.range(at: group), in: text) {
                replacement = replacement.replacingOccurrences(of: String(text[lower]), with: text[lower].lowercased())
            }
            result.replaceSubrange(whole, with: replacement)
        }
        return result
    }

    /// Adds a space in front of dictated text when it would otherwise run into the text
    /// before the cursor ("…the period.Next sentence"). `previous` is the character just
    /// before the cursor, nil at the start of a field or when it can't be read.
    public static func spaced(_ text: String, after previous: Character?) -> String {
        guard let previous, let first = text.first,
              !previous.isWhitespace, !first.isWhitespace,
              !"([{\"'“‘/-".contains(previous),
              !",.;:!?)]}”’%".contains(first)
        else { return text }
        return " " + text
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
