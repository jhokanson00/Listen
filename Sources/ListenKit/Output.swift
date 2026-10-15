import Foundation

public enum Output {
    /// Why a reply can't be used as it is.
    public enum Rejection: String, Codable, Sendable, CaseIterable {
        case empty, refusal
        /// Far longer than what was said: an answer, not a rewrite.
        case answered
        /// A spoken question came back without its "?".
        case questionLost
        /// A "?" on a sentence the speaker didn't word as a question.
        case questionAdded
        /// Content copied from the instructions' worked examples.
        case copiedExample
        /// A name or greeting that was never said.
        case inventedName
        case numbersLost
        /// Much shorter than what was said.
        case tooShort
        /// More negatives than were said: a flipped meaning.
        case negativeAdded
        /// Fewer negatives than were said, beyond what corrections and cut-off fragments
        /// account for.
        case negativeLost
        /// "On, no, off" came back as "on".
        case replacementLost
        /// Much of what was said is missing.
        case wordsLost
        /// Much of what's written was never said: an answer, a translation.
        case wordsInvented

        /// Something said that the rewrite left out, which putting back the sentences it
        /// dropped can fix. Everything else means the rewrite changed what was meant, and
        /// is never repaired. A negative lost with a dropped sentence ("I don't know.")
        /// comes back with it; one dropped from a sentence that was kept ("don't not
        /// include" → "don't include") isn't in any missing sentence, so the repair can't
        /// bring it back and the checks still reject it.
        public var isMissingContent: Bool {
            switch self {
            case .questionLost, .numbersLost, .tooShort, .negativeLost, .wordsLost: return true
            default: return false
            }
        }
    }

    /// A reply cleaned up for pasting, and every check it fails.
    public struct Review: Sendable {
        public let text: String
        /// Empty when the text can be used as it is.
        public let rejections: [Rejection]
    }

    /// Cleans up what the model returned. Returns nil when the reply isn't usable as a
    /// rewrite (empty, a refusal, or the model talking about the transcript), so the
    /// caller can fall back to the transcript itself.
    public static func tidy(_ reply: String, transcript: String) -> String? {
        let review = review(reply, transcript: transcript)
        return review.rejections.isEmpty ? review.text : nil
    }

    /// `tidy`, with the reasons a reply can't be used. Every check runs, so a repair can
    /// tell a rewrite that only left something out from one that also changed something.
    public static func review(_ reply: String, transcript: String) -> Review {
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
        if text.isEmpty { return Review(text: text, rejections: [.empty]) }
        var rejections: [Rejection] = []
        func reject(_ rejection: Rejection) {
            if !rejections.contains(rejection) { rejections.append(rejection) }
        }
        let lower = text.lowercased()
        let refusals = ["i'm sorry", "i am sorry", "i can't", "i cannot", "as an ai",
                        "i apologize", "i'm unable", "i am unable"]
        let spokeThatWay = refusals.contains { transcript.lowercased().contains($0) }
        if !spokeThatWay, refusals.contains(where: { lower.hasPrefix($0) }) { reject(.refusal) }

        // A rewrite should be roughly the size of what was said. Much longer means the
        // model answered the request instead of rewriting it.
        let spoken = wordCount(transcript), written = wordCount(text)
        if spoken >= 3, written > spoken * 3 + 40 { reject(.answered) }
        // A question that comes back without a question mark was answered or dropped, not
        // edited; a question mark that wasn't spoken means a statement was turned into a
        // question. An embedded question may become an indirect one: "I'm wondering, are
        // we…?" → "I'm wondering if we…". A sentence worded as a question may get its "?"
        // even though the speech engine ended it with a period.
        if transcript.contains("?"), !text.contains("?"), !isIndirectQuestion(text, from: transcript) {
            reject(.questionLost)
        }
        if text.contains("?"), !transcript.contains("?"), !questionsAlign(text, with: transcript) {
            reject(.questionAdded)
        }
        // Content copied from the instructions' examples instead of what was said.
        if borrowedFromExamples(text, transcript: transcript).count >= 2 { reject(.copiedExample) }
        // A name or greeting that was never said ("Hi Tom," from an example) is invented.
        if !inventedNames(in: text, transcript: transcript).isEmpty { reject(.inventedName) }
        // Every number that was said must survive, as often as it was said ("16, 16, 8, 8"
        // is four values), unless the speaker corrected one away ("fifty thousand, sorry,
        // sixty").
        let corrected = saysCorrection(transcript)
        if !corrected, !lostNumbers(transcript, in: text).isEmpty { reject(.numbersLost) }
        // Much shorter means points were dropped, not just fillers.
        if spoken >= 12, Double(written) < Double(spoken) * 0.4 { reject(.tooShort) }
        // A changed number of negatives flips the meaning ("don't not include" → "don't
        // include", "I said probably" → "I said no"), so one that was never said may not
        // appear. A negative may go only if it belonged to a correction phrase ("no wait",
        // "sorry, not", "Tuesday, no, Wednesday"), which goes along with what it
        // corrected, or to a fragment the speaker cut off ("not the, just the, like not
        // the active ones").
        let saidNegations = negations(transcript), keptNegations = negations(text)
        let mayDrop = saidNegations - negations(withoutCorrectionPhrases(transcript)) + abandonedNegations(transcript)
        if keptNegations > saidNegations { reject(.negativeAdded) }
        if saidNegations - keptNegations > mayDrop { reject(.negativeLost) }
        // Counting negatives can't tell which side of "on, no, off" was kept: the
        // replacement must be there.
        if !keepsReplacements(text, transcript: transcript) { reject(.replacementLost) }
        // Most of what was said must still be there, and most of what's written must have
        // been said: catches dropped asides and sentences, softened swearing, and replies in
        // another language or answers instead of rewrites.
        let said = Set(contentWords(transcript)), wrote = Set(contentWords(text))
        // A name the rewrite joined from words said apart ("java script" → JavaScript)
        // keeps those words and was said.
        let joins = Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
            .filter(saidTogether(transcript).contains))
        let joinedStems = Set(joins.map(stem))
        // A correction legitimately deletes what it replaced, so coverage isn't checked then.
        if said.count >= 4, !corrected {
            let keptWords = said.filter { word in wrote.contains(word) || joins.contains { $0.contains(word) } }
            let kept = Double(keptWords.count) / Double(said.count)
            if kept < 0.7 { reject(.wordsLost) }
        }
        if wrote.count >= 4 {
            let grounded = Double(wrote.filter { said.contains($0) || joinedStems.contains($0) }.count) / Double(wrote.count)
            if grounded < 0.6 { reject(.wordsInvented) }
        }
        return Review(text: text, rejections: rejections)
    }

    // MARK: - Repair

    /// Whether a dictation contains anything that might take back what came before it.
    /// Deliberately broad: it only decides whether repair may run.
    static func mayCorrectItself(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(?:actually|i mean|i meant|wait|sorry|oops|rather|instead|scratch|never ?mind|correction|make that|change that|let me (?:rephrase|start over|rethink)|or maybe|no,|nope|nah)\b"#,
                   options: .regularExpression) != nil
    }

    /// A rewrite rejected only for leaving something out, with the sentences it dropped
    /// put back from the transcript where they were said, lightly cleaned. The small model
    /// often returns a clean rewrite that skips one sentence, most often the closing
    /// question ("What do you think?"), and that beats pasting the raw transcript.
    ///
    /// nil, so the caller falls back, when anything else was wrong (a flipped negative,
    /// a name or example that was never said, an answer, a translation); when a sentence
    /// of the rewrite can't be traced to what was said, as an answer in place of the
    /// question can't; when what's missing was said before a correction, and so may have
    /// been taken back on purpose; when a question the rewrite kept no longer asks; or when
    /// the result still fails any check.
    public static func repair(_ review: Review, transcript: String) -> String? {
        guard !review.rejections.isEmpty, review.rejections.allSatisfy(\.isMissingContent) else { return nil }
        // Corrections come in endless phrasings, and putting back a sentence the speaker
        // took back would paste what they said they didn't mean. So repair stays out of
        // any dictation that sounds like it corrects itself; those fall back as before.
        guard !mayCorrectItself(transcript) else { return nil }
        let said = pieces(of: transcript), written = pieces(of: review.text)
        guard said.count > 1, !written.isEmpty else { return nil }
        let (found, home, used) = align(said, written)
        // A sentence said is missing when next to none of its word pairs were written
        // (one in seven may match by chance, as "of the" does).
        let missing = said.indices.map { found[$0] == 0 || found[$0] * 7 < said[$0].grams.count }
        guard missing.contains(false) else { return nil }
        // Every sentence written must come from a sentence that was kept, with at least
        // half its word pairs said there. One that doesn't (an answer, an aside of the
        // model's) means the rewrite isn't only missing something, and a sentence put back
        // could repeat what it rephrased.
        let keptWords = Set(said.indices.filter { !missing[$0] }.flatMap { said[$0].tokens })
        for (index, piece) in written.enumerated() {
            if piece.tokens.count < 2 {
                // A line of one word: a greeting or sign-off word, or one that was said.
                guard piece.tokens.allSatisfy({ keptWords.contains($0) || framingWords.contains($0) }) else { return nil }
                continue
            }
            let fromKept = said.indices.filter { !missing[$0] }.reduce(0) { $0 + used[index][$1] }
            guard fromKept * 2 >= piece.grams.count else { return nil }
        }

        // Put back every dropped sentence holding something written nowhere else: words
        // that carry meaning, and the question, numbers or negatives the checks missed. All
        // of them, not just what the failing check names, since a correction switches the
        // word check off and a partial repair could then pass with sentences still gone.
        let lostWords = Set(contentWords(transcript)).subtracting(contentWords(review.text))
        let lostNumbers = Set(lostNumbers(transcript, in: review.text))
        let has = Set(review.rejections)
        func holdsWhatWasLost(_ piece: Piece) -> Bool {
            let text = String(piece.text)
            return has.contains(.questionLost) && piece.asks
                || !lostNumbers.isDisjoint(with: numbers(text))
                || has.contains(.negativeLost) && negations(text) > 0
                || !lostWords.isDisjoint(with: contentWords(text))
        }
        // A sentence with a correction in it, or anywhere before one, may have been dropped
        // on purpose. A correction can take back more than the sentence just before it:
        // "The budget is 50,000. Book the venue. Sorry, I mean the budget is 15,000." Put
        // back, the old budget would sit next to the new one as a plain statement.
        func beforeCorrection(_ index: Int) -> Bool {
            said[index...].contains { saysCorrection(String($0.text)) }
        }
        // A start the speaker cut off and abandoned ("I was going to say the.") stays out.
        let cutOff: Set<String> = ["the", "a", "an", "my", "your", "our", "their", "its", "and", "or", "but", "because"]
        var restore: [Int] = []
        for index in said.indices where missing[index] && holdsWhatWasLost(said[index]) {
            if let last = said[index].tokens.last, cutOff.contains(last) { continue }
            if beforeCorrection(index) { return nil }
            restore.append(index)
        }
        guard !restore.isEmpty else { return nil }

        // What was said after everything kept goes at the end, before any sign-off the
        // rewrite ends with ("Best,"). Anything else goes after the written sentence that
        // holds the sentence said before it, or, for what was said first, before the one
        // that holds the sentence said after it.
        var insertions: [(at: String.Index, order: Int, text: String)] = []
        let lastKept = said.indices.last { !missing[$0] } ?? 0
        let lastBody = max(signOffStart(in: written, of: review.text) ?? written.count, 1) - 1
        for index in restore {
            var sentence = basic(String(said[index].text))
            if let last = sentence.last, last.isLetter || last.isNumber { sentence += "." }
            let previous = said.indices[..<index].last { !missing[$0] }
            if let target = index > lastKept ? lastBody : previous.flatMap({ home[$0] }) {
                let (end, list) = endOfBlock(after: target, in: written)
                var lead = list ? "\n\n" : " "
                if !list, let last = review.text[..<end].last, last.isLetter || last.isNumber { lead = "." + lead }
                insertions.append((end, index, lead + sentence))
            } else if let next = said.indices[(index + 1)...].first(where: { !missing[$0] }), let target = home[next] {
                let (start, list) = startOfBlock(before: target, in: written)
                insertions.append((start, index, sentence + (list ? "\n\n" : " ")))
            } else {
                return nil
            }
        }
        var repaired = ""
        var position = review.text.startIndex
        for insertion in insertions.sorted(by: { ($0.at, $0.order) < ($1.at, $1.order) }) {
            repaired += review.text[position..<insertion.at] + insertion.text
            position = insertion.at
        }
        repaired += review.text[position...]
        let again = Output.review(repaired, transcript: transcript)
        // The checks only ask that some "?" is left, which the closing question put back
        // gives; every other question must still be one.
        guard again.rejections.isEmpty, keepsQuestions(again.text, transcript: transcript) else { return nil }
        return again.text
    }

    /// Whether every question said that a text kept is still a question: a written
    /// sentence holding most of its word pairs, or a third of them, ends in "?", or became
    /// an indirect one ("I'm wondering, are we…?" → "I'm wondering if we…"). "Is the cache
    /// stale? … Can you check?" written as "The cache is stale, … Can you check?" still
    /// has a "?", but its first question became a statement. A question not written at
    /// all was dropped, which is for the other checks.
    static func keepsQuestions(_ text: String, transcript: String) -> Bool {
        let said = pieces(of: transcript), written = pieces(of: text)
        let (found, home, used) = align(said, written)
        for index in said.indices where said[index].asks {
            guard found[index] > 0, found[index] * 7 >= said[index].grams.count, let home = home[index] else { continue }
            let holders = [home] + written.indices.filter { used[$0][index] * 3 >= found[index] }
            if !holders.contains(where: { written[$0].asks || isIndirectQuestion(String(written[$0].text), from: transcript) }) {
                return false
            }
        }
        return true
    }

    /// Where a sign-off that ends a rewrite starts: a line of only greeting and sign-off
    /// words ("Best,", "Thanks,", "Take care,"), maybe with a name line after it
    /// ("Jacob"). nil when the rewrite ends otherwise.
    private static func signOffStart(in pieces: [Piece], of text: String) -> Int? {
        func ownLine(_ piece: Piece) -> Bool {
            let before = text[..<piece.range.lowerBound].last { $0 != " " && $0 != "\t" }
            let after = text[piece.range.upperBound...].first { $0 != " " && $0 != "\t" }
            return (before == nil || before == "\n") && (after == nil || after == "\n")
        }
        func isFraming(_ piece: Piece) -> Bool {
            guard ownLine(piece), let first = piece.tokens.first, framingWords.contains(first) else { return false }
            return piece.tokens.count <= 3 && piece.tokens.allSatisfy { framingWords.contains($0) || $0 == "you" }
        }
        func isName(_ piece: Piece) -> Bool {
            let words = piece.text.split(separator: " ")
            return ownLine(piece) && (1...2).contains(words.count) && words.allSatisfy { $0.first?.isUppercase == true }
        }
        guard let last = pieces.indices.last else { return nil }
        if isFraming(pieces[last]) { return last }
        if last > 0, isName(pieces[last]), isFraming(pieces[last - 1]) { return last - 1 }
        return nil
    }

    /// A sentence (or line) of a text, where it is, and its words for lining up what was
    /// said with what was written.
    struct Piece {
        let range: Range<String.Index>
        let text: Substring
        let tokens: [String]
        /// Pairs of neighbouring words (or the only word): what must reappear for the
        /// sentence to count as written.
        let grams: [String]
        var asks: Bool { text.trimmingCharacters(in: CharacterSet(charactersIn: "”’\"')]")).hasSuffix("?") }
        /// A bullet or numbered item.
        var isListItem: Bool {
            text.range(of: #"^(?:[-•*]|\d+[.)])\s"#, options: .regularExpression) != nil
        }
    }

    /// The sentences of a text: each ends at ".", "?" or "!" that ends a word (not "e.g."
    /// or "M.Sc."), or at a line break. A list number ("1.") doesn't end one.
    static func pieces(of text: String) -> [Piece] {
        var ranges: [Range<String.Index>] = []
        var start: String.Index?, tokenStart: String.Index?, end = text.startIndex
        func close() {
            if let first = start, first < end { ranges.append(first..<end) }
            start = nil
        }
        var index = text.startIndex
        while index <= text.endIndex {
            let atEnd = index == text.endIndex
            if atEnd || text[index].isWhitespace {
                if let first = tokenStart {
                    let token = text[first..<index]
                    let listNumber = first == start && token.range(of: #"^\d+[.)]$"#, options: .regularExpression) != nil
                    if !listNumber, endsSentence(String(token)) { close() }
                }
                tokenStart = nil
                if atEnd || text[index].isNewline { close() }
                if atEnd { break }
            } else {
                if start == nil { start = index }
                if tokenStart == nil { tokenStart = index }
                end = text.index(after: index)
            }
            index = text.index(after: index)
        }
        return ranges.map { range in
            let tokens = alignmentTokens(text[range])
            let grams = tokens.count < 2 ? tokens : zip(tokens, tokens.dropFirst()).map { "\($0) \($1)" }
            return Piece(range: range, text: text[range], tokens: tokens, grams: grams)
        }
    }

    /// The words of a sentence for lining it up with a rewrite: lowercased, contractions
    /// spelled out, and without the fillers a rewrite drops ("um", "like", "you know").
    static func alignmentTokens(_ text: Substring) -> [String] {
        var lower = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let expansions = [
            (#"(?<=\d),(?=\d{3})"#, ""), (#"\b(?:you know|i mean|kind of|sort of)\b"#, " "),
            (#"\bcan't\b"#, "can not"), (#"\bwon't\b"#, "will not"), (#"n't\b"#, " not"), (#"'m\b"#, " am"),
            (#"'re\b"#, " are"), (#"'ve\b"#, " have"), (#"'ll\b"#, " will"), (#"'d\b"#, " would"),
            (#"\b(it|that|there|here|what|he|she|who|where|how)'s\b"#, "$1 is"), (#"\blet's\b"#, "let us"),
        ]
        for (pattern, template) in expansions {
            lower = lower.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        let fillers: Set<String> = ["um", "umm", "uh", "uhh", "erm", "er", "hmm", "ah", "oh", "like", "so", "just",
                                    "actually", "really", "basically", "literally", "okay", "ok", "yeah", "well"]
        return lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty && !fillers.contains($0) }
    }

    /// Lines up the sentences said with the sentences written by their word pairs. Each
    /// pair written is used up by one sentence said, the sentence with the most pairs
    /// still to find going first, so "I don't know." can't claim the words of a written
    /// "I don't know if we can…" that came from a longer sentence. For each sentence said:
    /// how many of its pairs were found, and the written sentence holding most of them;
    /// and for each written sentence, how many of its pairs each sentence said used.
    private static func align(_ said: [Piece], _ written: [Piece]) -> (found: [Int], home: [Int?], used: [[Int]]) {
        var left = written.map { piece in piece.grams.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 } }
        var found = Array(repeating: 0, count: said.count)
        var home = [Int?](repeating: nil, count: said.count)
        var used = Array(repeating: Array(repeating: 0, count: said.count), count: written.count)
        // How many of a sentence's pairs are still written somewhere, counting repeats.
        func available(_ piece: Piece, in pool: [String: Int]) -> Int {
            var pool = pool
            return piece.grams.reduce(0) { total, gram in
                guard let count = pool[gram], count > 0 else { return total }
                pool[gram] = count - 1
                return total + 1
            }
        }
        var pending = Array(said.indices)
        while !pending.isEmpty {
            let pool = left.reduce(into: [String: Int]()) { $0.merge($1, uniquingKeysWith: +) }
            let scored = pending.map { (index: $0, score: available(said[$0], in: pool)) }
            // The most pairs to find first; then the shorter sentence, then the earlier.
            guard let next = scored.min(by: { a, b in
                (-a.score, said[a.index].grams.count, a.index) < (-b.score, said[b.index].grams.count, b.index)
            })?.index else { break }
            pending.removeAll { $0 == next }
            // Take each pair from the written sentence sharing the most with this one.
            let overlap = written.indices.map { j in
                said[next].grams.reduce(into: (left[j], 0)) { state, gram in
                    if let count = state.0[gram], count > 0 { state.0[gram] = count - 1; state.1 += 1 }
                }.1
            }
            let order = written.indices.sorted { (-overlap[$0], $0) < (-overlap[$1], $1) }
            for gram in said[next].grams {
                guard let j = order.first(where: { (left[$0][gram] ?? 0) > 0 }) else { continue }
                left[j][gram]! -= 1
                used[j][next] += 1
                found[next] += 1
            }
            if found[next] > 0 { home[next] = written.indices.max { (used[$0][next], -$0) < (used[$1][next], -$1) } }
        }
        return (found, home, used)
    }

    /// Where to put a sentence that follows a written one: right after it, or, after a
    /// bullet or numbered item, after the whole list, as a paragraph of its own.
    private static func endOfBlock(after index: Int, in pieces: [Piece]) -> (String.Index, list: Bool) {
        guard pieces[index].isListItem else { return (pieces[index].range.upperBound, false) }
        var last = index
        while last + 1 < pieces.count, pieces[last + 1].isListItem { last += 1 }
        return (pieces[last].range.upperBound, true)
    }

    /// Where to put a sentence that comes before a written one: right before it, or before
    /// the whole list it is part of.
    private static func startOfBlock(before index: Int, in pieces: [Piece]) -> (String.Index, list: Bool) {
        guard pieces[index].isListItem else { return (pieces[index].range.lowerBound, false) }
        var first = index
        while first > 0, pieces[first - 1].isListItem { first -= 1 }
        return (pieces[first].range.lowerBound, true)
    }

    /// Runs of two to four words said one after another, written as one ("swift UI" →
    /// "swiftui", "git hub" → "github"): what the model may join into a single name.
    static func saidTogether(_ transcript: String) -> Set<String> {
        let tokens = transcript.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        var runs = Set<String>()
        for length in 2...4 where tokens.count >= length {
            for start in 0...(tokens.count - length) { runs.insert(tokens[start..<start + length].joined()) }
        }
        return runs
    }

    /// Greeting and sign-off words, which a rewrite may choose itself ("Best," for "thanks").
    static let framingWords: Set<String> = [
        "hi", "hello", "hey", "dear", "best", "thanks", "thank", "many", "cheers", "regards", "kind", "warm",
        "warmly", "wishes", "sincerely", "yours", "truly", "love", "take", "care", "greetings", "morning",
        "afternoon", "evening",
    ]

    /// Capitalized words in the middle of a sentence, or on a greeting or sign-off line,
    /// that the speaker never said, other than "I": names the model made up.
    static func inventedNames(in text: String, transcript: String) -> [String] {
        // Every word said, and runs said together that the model may join into one name
        // ("swift UI" → SwiftUI, "git hub" → GitHub, "java script" → JavaScript).
        let said = Set(transcript.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
            .union(saidTogether(transcript))
        var invented: [String] = []
        // A line of only one or two capitalized words, with an optional comma, is a
        // greeting or sign-off ("Tom,", "Best,\nJacob"): the shape of the Email example,
        // so its name must have been said even though the line starts a sentence. The
        // greeting and sign-off words themselves are the model's to choose.
        let nameLine = try! NSRegularExpression(pattern: #"^\p{Lu}[\p{L}'’-]*(?:\s+\p{Lu}[\p{L}'’-]*)?,?$"#)
        let framing = framingWords
        // Words the model may open a sentence with that the speaker didn't say.
        let openers: Set<String> = ["the", "a", "an", "this", "that", "these", "those", "it", "it's", "its", "we",
                                    "we're", "we'll", "you", "you're", "they", "there", "there's", "here", "here's",
                                    "he", "she", "my", "our", "your", "their", "his", "her", "and", "but", "so",
                                    "also", "just", "please", "thanks", "thank", "sorry", "yes", "no", "okay",
                                    "let's", "if", "when", "as", "all", "some", "one", "hope"]
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for (index, line) in lines.enumerated() {
            let isNameLine = lines.count > 1
                && nameLine.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
            // A line starts a sentence when it is the first, follows one that ended a
            // sentence or introduced a list, or is a bullet. After a greeting ("Hi Sarah,")
            // only a word a sentence often opens with is let through unsaid, so "Tom asked…"
            // is still checked.
            let previous = index > 0 ? lines[index - 1] : ""
            let isBullet = ["- ", "• ", "* "].contains { line.hasPrefix($0) }
            let opensSentence = index == 0 || isBullet || previous.last.map { ".!?:;".contains($0) } == true
            var atLineStart = true, sentenceStart = false
            for token in line.split(separator: " ") {
                let word = token.trimmingCharacters(in: .punctuationCharacters).replacingOccurrences(of: "’", with: "'")
                let lower = word.lowercased()
                // Bullet markers and other non-words don't end or start a sentence.
                defer {
                    if !word.isEmpty {
                        sentenceStart = token.last.map { ".!?:;".contains($0) } ?? false
                        atLineStart = false
                    }
                }
                if isNameLine {
                    if framing.contains(lower) { continue }
                } else if sentenceStart || atLineStart && (opensSentence || openers.contains(lower)) {
                    continue
                }
                guard let first = word.first, first.isUppercase, word != "I",
                      !word.hasPrefix("I'"), word.contains(where: \.isLowercase) else { continue }
                // Said piece by piece, or said whole and respelled ("wifi" → Wi-Fi).
                let pieces = word.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
                if pieces.allSatisfy(said.contains) || said.contains(pieces.joined()) { continue }
                invented.append(word)
            }
        }
        return invented
    }

    /// Distinctive words in a rewrite that the speaker never said but the worked examples
    /// contain ("neighbor", "beans"): the model copying an example. A word counts as said
    /// when a longer form of it was ("neighborhood" covers "neighbor").
    static func borrowedFromExamples(_ text: String, transcript: String) -> [String] {
        let said = Set(contentWords(transcript))
        let examples = Set(Instructions.exampleWords.map(stem))
        return Set(contentWords(text)).filter { word in
            word.count >= 4 && examples.contains(word) && !said.contains { $0.hasPrefix(word) }
        }.sorted()
    }

    /// Whether every "?" a rewrite added is on a sentence the speaker worded as a question,
    /// though the speech engine ended it with a period ("Is having the credential there the
    /// right place."). Each such spoken sentence covers one "?", on a written sentence that
    /// opens with the same two words. "Don't touch the database", "Do it now" or "When the
    /// build finishes, …" cover none, so a statement turned into a question is still caught.
    public static func questionsAlign(_ text: String, with transcript: String) -> Bool {
        var openers: [String] = []
        for sentence in sentences(transcript) {
            // The sentence, and each clause after a pause in it ("I was going to ask, do
            // you know…").
            for part in [sentence.text] + clauses(sentence.text).dropFirst() {
                let words = spokenWords(part)
                if isWordedAsQuestion(words) { openers.append(opener(words)) }
            }
        }
        for sentence in sentences(text) where sentence.asks {
            // The question is the whole sentence or its last clause.
            let candidates = [sentence.text, clauses(sentence.text).last ?? sentence.text].map { opener(spokenWords($0)) }
            guard let index = openers.firstIndex(where: candidates.contains) else { return false }
            openers.remove(at: index)
        }
        return true
    }

    /// The sentences of a text and whether each ends in "?". A sentence ends at ".", "?"
    /// or "!" before a space, or at a line break, so "auth.swift" stays one word.
    private static func sentences(_ text: String) -> [(text: String, asks: Bool)] {
        var result: [(text: String, asks: Bool)] = []
        var current = ""
        func close(asking: Bool) {
            if !current.trimmingCharacters(in: .whitespaces).isEmpty { result.append((current, asking)) }
            current = ""
        }
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            if character == "\n" { close(asking: false); continue }
            current.append(character)
            guard ".?!".contains(character) else { continue }
            // Closing quotes and brackets may come between the mark and the space.
            var next = index + 1
            while next < characters.count, "”’\"')]".contains(characters[next]) { next += 1 }
            if next == characters.count || characters[next].isWhitespace { close(asking: character == "?") }
        }
        close(asking: false)
        return result
    }

    /// The parts of a sentence between pauses (",", ";" or ":" before a space).
    private static func clauses(_ sentence: String) -> [String] {
        sentence.replacingOccurrences(of: #"[,;:]\s"#, with: "\n", options: .regularExpression)
            .split(separator: "\n").map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// The words of a sentence or clause, without punctuation or the fillers that may
    /// open it ("So, is it…"). Contractions are spelled out, so "What's the status" and
    /// "What is the status" open alike; a possessive "'s" ("Tom's") is left alone.
    private static func spokenWords(_ text: String) -> [String] {
        let leading: Set<String> = ["so", "okay", "ok", "and", "but", "um", "uh", "well", "oh", "also", "now",
                                    "hey", "alright", "anyway", "actually", "like", "yeah"]
        let shortensIs: Set<String> = ["what", "where", "when", "who", "how", "why", "which", "that", "there", "here",
                                       "it", "he", "she"]
        let contractions = [("'s", "is"), ("'re", "are"), ("'ll", "will"), ("'ve", "have"), ("'m", "am"), ("'d", "would")]
        var words = text.replacingOccurrences(of: "’", with: "'").split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'"))) }
            .filter { !$0.isEmpty }
            .flatMap { word -> [String] in
                guard let (suffix, full) = contractions.first(where: { word.lowercased().hasSuffix($0.0) }) else { return [word] }
                let base = String(word.dropLast(suffix.count))
                if base.isEmpty || suffix == "'s" && !shortensIs.contains(base.lowercased()) { return [word] }
                return [base, full]
            }
        while let first = words.first, leading.contains(first.lowercased()) { words.removeFirst() }
        return words
    }

    /// The first two words of a sentence, lowercased: what a question keeps when rewritten.
    /// "Can you…" may come back as "Could you…", and "will" as "would".
    private static func opener(_ words: [String]) -> String {
        let same = ["could": "can", "would": "will", "couldn't": "can't", "wouldn't": "won't"]
        return words.prefix(2).map { same[$0.lowercased()] ?? $0.lowercased() }.joined(separator: " ")
    }

    /// A sentence worded as a question: "is the…", "do you…", "can I…", "what if…", "how
    /// do…", "how hard would…", "what kind of tests do we…", "why…". Not an instruction
    /// ("Don't touch…", "Do it now", "Have a look"), and not "When the build finishes…",
    /// "What a mess" or "What we need is…".
    private static func isWordedAsQuestion(_ words: [String]) -> Bool {
        let lower = words.map { $0.lowercased() }
        guard let first = lower.first else { return false }
        let second = words.count > 1 ? words[1] : ""
        let next = second.lowercased()
        let be: Set<String> = ["is", "are", "was", "were", "am", "isn't", "aren't", "wasn't", "weren't"]
        let auxiliaries: Set<String> = ["do", "does", "did", "don't", "doesn't", "didn't", "can", "could", "should",
                                        "would", "will", "shall", "may", "might", "must", "has", "have", "had",
                                        "can't", "couldn't", "shouldn't", "wouldn't", "won't", "hasn't", "haven't",
                                        "hadn't"]
        let personal: Set<String> = ["i", "you", "we", "they", "he", "she", "there", "y'all"]
        let determiners: Set<String> = ["the", "my", "your", "our", "their", "his", "her", "its", "these", "those"]
        let subjects = personal.union(determiners).union([
            "it", "this", "that", "a", "an", "anyone", "anybody", "someone", "somebody", "everyone", "everybody",
            "anything", "something", "everything", "any", "some", "all", "each", "every", "either", "neither", "both",
        ])
        let wh: Set<String> = ["what", "where", "when", "which", "whose", "whom", "how"]
        if be.contains(first) || first == "why" || first == "who" { return true }
        // "Do" and "have" also start instructions ("Do it now", "Do not change the API",
        // "Have a look", "Do the migration first"): a question only with a personal subject
        // ("do you…", "have we…"), or a subject and then its verb: "do the tests pass",
        // "do all the tests pass", "do both builds fail", "do any of you know", "do Tom and
        // Sarah know", "have the builds finished"; not "have the team review it" or "do the
        // new tests".
        if ["do", "don't", "have", "haven't"].contains(first) {
            if personal.contains(next) { return true }
            guard var index = subjectEnd(words) else { return false }
            let notVerbs: Set<String> = [
                "first", "now", "again", "later", "today", "tonight", "tomorrow", "too", "also", "then", "there",
                "here", "next", "last", "soon", "right", "instead", "anyway", "at", "in", "on", "for", "with",
                "before", "after", "by", "from", "to", "into", "of", "about", "over", "under", "through", "without",
                "and", "or", "but", "so", "if", "when", "while", "because", "once", "until", "as", "like", "the", "a",
                "an", "it", "them", "this", "that", "thing", "things", "same", "rest", "way", "one", "ones", "part",
            ]
            // A plural noun or "-ing" word after the first noun is still the subject ("the
            // new tests", "the failing tests"); the verb is the first word that isn't.
            while index < lower.count, index <= 5 {
                let word = lower[index]
                if notVerbs.contains(word) || word.hasSuffix("ly") { return false }
                if first.hasPrefix("have"), isParticiple(word) { return true }
                if !isPlural(word), !word.hasSuffix("ing") { return !first.hasPrefix("have") }
                index += 1
            }
            return false
        }
        if auxiliaries.contains(first) { return subjects.contains(next) || second.first?.isUppercase == true }
        // "how'd" and other contractions not spelled out.
        if let apostrophe = first.firstIndex(of: "'"), wh.union(["who", "why"]).contains(String(first[..<apostrophe])) {
            return true
        }
        guard wh.contains(first) else { return false }
        let follows: Set<String> = ["if", "about", "else", "not", "many", "much", "long", "often", "far", "come", "soon"]
        if be.contains(next) || auxiliaries.contains(next) || follows.contains(next) { return true }
        // A noun or adjective, then the verb: "What time does…", "which file is…", "how hard
        // would…", "how big is…". Not when a subject follows the wh-word, as in "What it
        // does is…" or "How we do it…", and never after "when" or "where", which also start
        // a clause ("When the build is done, …").
        guard ["what", "which", "whose", "how"].contains(first), !subjects.contains(next), lower.count > 2 else { return false }
        // A statement that opens with a clause ("What worries me is the latency", "What
        // matters most is speed", "What happened is the build failed"): the word after
        // "what" is a verb, with "-ed", or "-s" before a singular "is", or an object ("me")
        // follows it. A question's is a noun or adjective: "What time is it", "Which
        // tests are failing", "How big is the file".
        func opensClause(verbAt index: Int) -> Bool {
            if lower[1..<index].contains(where: ["me", "us", "them", "him"].contains) { return true }
            if next.count >= 5, next.hasSuffix("ed"), !next.hasSuffix("eed") { return true }
            let singular: Set<String> = ["is", "was", "isn't", "wasn't", "has", "hasn't", "does", "doesn't"]
            return isPlural(next) && singular.contains(lower[index])
        }
        if be.contains(lower[2]) || auxiliaries.contains(lower[2]) { return !opensClause(verbAt: 2) }
        // The verb a little later, with its subject after it: "What kind of tests do we
        // need", "which of the files do you…".
        guard lower.count > 3 else { return false }
        for index in 3..<min(lower.count - 1, 5) where be.contains(lower[index]) || auxiliaries.contains(lower[index]) {
            return subjects.contains(lower[index + 1]) && !lower[1..<index].contains(where: personal.contains)
                && !opensClause(verbAt: index)
        }
        return false
    }

    /// Where the subject of a "do" or "have" question ends: after a name or names ("Tom
    /// and Sarah", or "Tom's" and its noun), or a determiner or quantifier and its noun
    /// ("the tests", "all the tests", "both builds", "any of the builds", "any of you").
    /// nil when no subject follows ("Do it now", "Have a look").
    private static func subjectEnd(_ words: [String]) -> Int? {
        let lower = words.map { $0.lowercased() }
        guard lower.count > 2 else { return nil }
        let determiners: Set<String> = ["the", "my", "your", "our", "their", "his", "her", "its", "these", "those"]
        let quantifiers: Set<String> = ["any", "all", "both", "each", "either", "neither", "some", "most", "many",
                                        "several", "few"]
        var index = 1
        if words[1].first?.isUppercase == true {
            // Names, joined by "and" or "or"; a possessive takes the noun after it.
            while index < words.count {
                if words[index].first?.isUppercase == true {
                    let possessive = lower[index].hasSuffix("'s")
                    index += possessive ? 2 : 1
                    if possessive { break }
                } else if ["and", "or"].contains(lower[index]), index + 1 < words.count,
                          words[index + 1].first?.isUppercase == true {
                    index += 1
                } else {
                    break
                }
            }
            return index
        }
        var quantified = false
        if quantifiers.contains(lower[index]) {
            quantified = true
            index += 1
            if index < lower.count, lower[index] == "of" { index += 1 }
        }
        guard index < lower.count else { return nil }
        // "Do any of you…", "have all of them…": the pronoun is the subject.
        if quantified, ["you", "us", "them"].contains(lower[index]) { return index + 1 }
        // "These" and "those" may be the subject themselves: "Do these look right".
        if !quantified, ["these", "those"].contains(lower[index]), index + 1 < lower.count, !isPlural(lower[index + 1]) {
            return index + 1
        }
        if determiners.contains(lower[index]) {
            index += 1
        } else if !quantified {
            return nil
        }
        // A clause cut off after its determiner ("do all the, you know, checks", "have any
        // of the,") has no subject yet.
        guard index < lower.count else { return nil }
        // An adjective before the noun: "do your best work", "do the same thing again".
        let adjectives: Set<String> = ["best", "same", "other", "new", "old", "latest", "whole", "own", "next", "last",
                                       "first", "usual"]
        let superlative = lower[index].count >= 6 && lower[index].hasSuffix("est")
            && !["test", "quest"].contains(where: lower[index].hasSuffix)
        if index + 1 < lower.count, adjectives.contains(lower[index]) || superlative { index += 1 }
        return index + 1
    }

    /// A plural noun or a verb with "-s": "tests", "builds", "matters"; not "pass",
    /// "status" or "this".
    private static func isPlural(_ word: String) -> Bool {
        word.count > 3 && word.hasSuffix("s") && !["ss", "us", "is"].contains(where: word.hasSuffix)
    }

    /// Whether a word is a past participle, as after "have" in a question ("have the tests
    /// passed", "have the logs been…").
    private static func isParticiple(_ word: String) -> Bool {
        let irregular: Set<String> = ["done", "gone", "run", "made", "built", "sent", "set", "got", "gotten", "seen",
                                      "found", "left", "put", "read", "said", "come", "become", "begun", "lost",
                                      "kept", "brought", "bought", "caught", "thought", "felt", "met", "paid", "told",
                                      "won", "hit", "shut", "split", "spent", "held", "heard", "meant", "led"]
        return irregular.contains(word) || ["ed", "en", "wn"].contains(where: word.hasSuffix)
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

    /// Whether something said has a correction in it ("no wait", "sorry", "I mean", "scratch
    /// that", "Tuesday, no, Wednesday"), so what came before it may have been taken back.
    /// Whole words only, so "piano, " or "make corrections" isn't one. "Never mind" counts only
    /// before a pause ("Never mind, don't send it"): "never mind the cost" takes nothing
    /// back, and must not switch off the number and word checks.
    public static func saysCorrection(_ text: String) -> Bool {
        text.replacingOccurrences(of: "’", with: "'").range(of: correctionCue, options: .regularExpression) != nil
    }

    private static let correctionCue = #"(?i)\b(?:no,?\s+wait|sorry|i\s+meant?|actually,?\s+no|scratch\s+that|correction|make\s+that|or\s+maybe|not\s+that)\b|\bno,(?=\s)|\bnever\s?mind\b(?=\s*(?:[,.;:!?]|$))"#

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

    /// How many negatives a text contains ("not", "never", "don't", "none", "without", …).
    static func negations(_ text: String) -> Int {
        let lower = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let tokens = lower.split(whereSeparator: { !$0.isLetter && $0 != "'" })
        let negatives: Set<String> = ["not", "no", "never", "nothing", "nobody", "nowhere", "neither", "nor", "none",
                                      "nope", "nah", "without", "cannot"]
        return tokens.filter { negatives.contains(String($0)) || $0.hasSuffix("n't") }.count
    }

    /// The text without correction phrases that contain a negative, whose negative is
    /// expected to disappear along with what it corrected. Only phrases used as a
    /// correction count, never a real negative that looks like one: "no wait time", "not
    /// that hard", "actually no one", "I'm sorry not angry" keep theirs.
    static func withoutCorrectionPhrases(_ text: String) -> String {
        text.replacingOccurrences(of: correctionPhrases, with: " ", options: .regularExpression)
    }

    private static let correctionPhrases = "(?i)" + [
        // "no wait", "No. Wait."
        #"\bno[,.]?\s+wait\b(?!\s+(?:time|times|list|lists|period|periods|for|at)\b)"#,
        // "actually no" on its own, before a pause or a new start ("actually no, the
        // token…", "actually no I think…"); "no" before a noun is a real negative.
        #"\bactually,?\s+no\b(?=\s*(?:[,.;:!?]|$)|\s+(?:wait|i|i'm|we|you|it|it's|that|that's|this|the|a|an|my|our|your|he|she|they|there|there's|let's|when|what|in|on|at)\b)"#,
        // "Thursday, sorry, not Thursday": after a pause, not "I'm sorry not angry".
        #"(?:^|(?<=[,.;:!?]\s))sorry,?\s+not\b"#,
        // "the blue one, not that, the red one", not "not that hard".
        #"\bnot that(?=\s*[,.;:!?])"#,
        // A bare "no" between pauses: "Tuesday, no, Wednesday".
        #"(?<=,\s)no(?=,)"#,
        // A negative taken back by its own positive, said again with its subject: "I
        // don't, I mean, I do", "I can't, I mean I can", "it's not, actually, it is",
        // "it isn't, I mean, it's broken". Without the subject it isn't taken back: "I
        // haven't, actually, have you?" asks back, "we don't, actually, do code reviews"
        // and "that's not, I mean, what was agreed" go on with the negative. Without the
        // positive, "actually" is emphasis and the negative is meant: "I haven't,
        // actually", "That's not, actually, what I meant".
        #"\b(?<aux>do|does|did|is|are|was|were|has|have|had|could|would|should|must|need)n['’]t(?=,\s*(?:i mean|actually),?\s+"#
            + subject + #"\s+\k<aux>\b(?!['’]|\s+not\b))"#,
        #"\b(?:is|has)n['’]t(?=,\s*(?:i mean|actually),?\s+(?:it|that|there|he|she)['’]s\b(?!\s+not\b))"#,
        #"\baren['’]t(?=,\s*(?:i mean|actually),?\s+(?:you|we|they)['’]re\b(?!\s+not\b))"#,
        #"\bhaven['’]t(?=,\s*(?:i mean|actually),?\s+(?:i|you|we|they)['’]ve\b(?!\s+not\b))"#,
        #"\bca(?:n['’]t|nnot)(?=,\s*(?:i mean|actually),?\s+"# + subject + #"\s+can\b(?!['’]|\s+not\b))"#,
        #"\bwon['’]t(?=,\s*(?:i mean|actually),?\s+"# + subject + #"\s+will\b(?!['’]|\s+not\b))"#,
        #"\b(?:not|never)(?=,\s*(?:i mean|actually),?\s+(?:"# + subject
            + #"\s+(?:am|is|are|was|were|do|does|did|can|will|would|could|should|has|have|had)\b|(?:it|that|there|he|she)['’]s\b|(?:you|we|they)['’]re\b|i['’]m\b)(?!['’]|\s+not\b))"#,
        // A negative said again after "I mean" or "actually" is a restart, so only one of
        // the two is meant: "I don't, I mean, I don't think so", "It's not, I mean, it
        // isn't ready", "I can't, I mean, I won't be there".
        #"\b(?:not|never|cannot|\w+n['’]t)(?=,\s*(?:i mean|actually),?\s+(?:"# + subject
            + #"(?:['’](?:s|re|m|ve|ll|d))?\s+)?(?:(?:am|is|are|was|were|do|does|did|have|has|had|can|will|would|could|should)\s+)?(?:not|never|cannot|\w+n['’]t)\b)"#,
        #"\bscratch that\b"#,
        // "Never mind" that takes back what came before it ("Never mind, don't send it");
        // "never mind the cost" keeps its negative.
        #"\bnever\s?mind\b(?=\s*(?:[,.;:!?]|$))"#,
    ].joined(separator: "|")

    /// Who a restated verb belongs to in a correction: "I mean, I do", "actually, it is".
    private static let subject = "(?:i|you|we|they|he|she|it|this|that|there|these|those)"

    /// Whether a rewrite kept what the speaker corrected to ("Turn the alerts on, no, off"
    /// → "off"), not the value it replaced. A correction is said after a pause: "no", "no,
    /// wait", "wait", "sorry", "I mean", "make that", "or rather", "scratch that" (and
    /// "sorry, not Thursday," before the replacement); at the start of a sentence only a
    /// compound one ("No, wait,", "Sorry, I mean"), since a bare "No," or "Sorry," there
    /// is usually an answer or an apology. A bare "no" or "wait" needs a pause after it
    /// too: ", no problem", ", no issues" and ", wait for the build" correct nothing. The
    /// replacement is what follows, up to the next pause: its numbers ("50, no, 60") must
    /// all be written, and so must its value when it starts with a number in words
    /// ("twenty-five, no, twenty-six" → 26 or "twenty-six"; "one point five million" →
    /// 1,500,000 or "1.5 million"), or else its first word that names something ("in the
    /// kitchen, no, in the garage" → "garage"; "no, I mean MySQL" → "MySQL"). The number
    /// check can't do this, since it is skipped once a correction was said.
    ///
    /// After only "sorry" or "I mean", a clause with its own subject ("It's good, I mean,
    /// it works well", "I'll be late, sorry, I missed the train") is an elaboration or an
    /// apology, and a rewrite may reword it, so it isn't checked; "Postgres, I mean MySQL"
    /// and "50, sorry, 60" are.
    static func keepsReplacements(_ text: String, transcript: String) -> Bool {
        let word = #"(?:no,?\s+wait\b|no(?=[,.])|wait(?=[,.])|sorry|i mean|make that|or rather|scratch that|that['’]s (?:wrong|not right))"#
        let taken = #"not\s+[^,;:.!?]+(?=,)"#
        let more = #"(?:[,.]?\s+(?:"# + word + "|" + taken + #"))*[,.]?\s+"#
        let cue = try! NSRegularExpression(pattern: "(?i)(?:(?<=,\\s)" + word + "|(?:^|(?<=[.!?]\\s))(?:no,?\\s+wait\\b|"
            + word + #"[,.]?\s+(?:"# + word + "|" + taken + ")))" + more)
        let firm = try! NSRegularExpression(pattern: #"(?i)\b(?:no|wait|not|make that|or rather|scratch that|that['’]s)\b"#)
        let subjects: Set<String> = ["i", "you", "we", "they", "he", "she", "it", "there"]
        // Words that lead into the replacement without naming it ("no, to the whole
        // company", "no, it's Wednesday", "no, let's do Tuesday", "no, just the team").
        let function: Set<String> = [
            "the", "a", "an", "to", "at", "on", "in", "into", "onto", "my", "your", "our", "their", "his", "her",
            "its", "this", "that", "these", "those", "whole", "entire", "for", "with", "from", "of", "by", "if",
            "when", "and", "but", "or", "because", "then",
        ]
        let leadIns: Set<String> = [
            "i", "you", "we", "they", "he", "she", "it", "me", "us", "them", "let", "lets", "there", "here",
            "is", "are", "was", "were", "be", "am", "do", "does", "did", "will", "would", "can", "could", "should",
            "shall", "have", "has", "had", "go", "going", "make", "use", "just", "only", "like", "so", "well", "oh",
            "okay", "um", "uh", "think", "guess", "suppose", "maybe", "probably", "perhaps", "rather", "instead",
            "actually", "really", "definitely", "wait", "sorry", "mean", "scratch", "not", "no", "don", "doesn",
            "didn", "isn", "aren", "wasn", "weren", "won", "wouldn", "couldn", "shouldn", "haven", "hasn", "hadn",
        ]
        let writtenStems = Set(words(text)), writtenNumbers = Set(numbers(text))
        let writtenTokens = Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        for match in cue.matches(in: transcript, range: NSRange(transcript.startIndex..., in: transcript)) {
            guard let range = Range(match.range, in: transcript) else { continue }
            let rest = transcript[range.upperBound...]
            // Up to the next pause: a comma, semicolon, colon or sentence end before a space.
            let end = rest.range(of: #"[,;:.!?](?=\s|$)"#, options: .regularExpression)?.lowerBound ?? rest.endIndex
            let replacement = String(rest[..<end])
            if !numbers(replacement).allSatisfy(writtenNumbers.contains) { return false }
            // Words without their contraction ("that's" → "that") or punctuation.
            let tokens = replacement.lowercased().replacingOccurrences(of: "’", with: "'")
                .split(whereSeparator: { $0.isWhitespace || $0 == "-" })
                .map { String($0.prefix(while: { $0 != "'" }).filter(\.isLetter)) }
                .filter { !$0.isEmpty }
            let saidCue = String(transcript[range])
            if let opening = tokens.first, subjects.contains(opening),
               firm.firstMatch(in: saidCue, range: NSRange(saidCue.startIndex..., in: saidCue)) == nil {
                continue
            }
            // The first word that names something; a replacement of only function words
            // ("off, no, on") is that word itself.
            guard let first = tokens.firstIndex(where: { !function.contains($0) && !leadIns.contains($0) })
                    ?? tokens.lastIndex(where: { !leadIns.contains($0) }) else { continue }
            if let spoken = spokenNumber(tokens[first...]) {
                // A replacement may leave out the scale of the number it replaces: "fifty
                // thousand, sorry, sixty" is sixty thousand.
                var values = [spoken.value]
                if spoken.value < 1000, let scale = scale(before: transcript[..<range.lowerBound]) {
                    values.append(spoken.value * Double(scale))
                }
                // A whole number, as its digits; "2.3 thousand" may come out a hair off 2300.
                var forms = values.compactMap { value in
                    abs(value) < 1e15 && abs(value - value.rounded()) < 1e-6 ? String(Int(value.rounded())) : nil
                }
                // "One point five million" may be written "1.5 million" or "$1.5M": the
                // digits with the scale, if one was said.
                if let decimal = spoken.decimal {
                    let shortScales = ["thousand": ["k"], "million": ["m", "mn", "mil"], "billion": ["b", "bn"]]
                    if let last = spoken.words.last, let short = shortScales[last] {
                        if writtenTokens.contains(last) || short.contains(where: writtenTokens.contains) { forms.append(decimal) }
                    } else {
                        forms.append(decimal)
                    }
                }
                if !forms.contains(where: writtenNumbers.contains), !spoken.words.allSatisfy(writtenTokens.contains) {
                    return false
                }
            } else if !writtenTokens.contains(tokens[first]),
                      tokens[first].count < 3 || !writtenStems.contains(stem(tokens[first])) {
                return false
            }
        }
        return true
    }

    /// The scale of the number in the clause just before a correction: 1000 for "fifty
    /// thousand" or "50,000", 100 for "five hundred". nil when it has none.
    private static func scale(before correction: Substring) -> Int? {
        let before = correction.trimmingCharacters(in: CharacterSet(charactersIn: ", "))
        // The clause runs back to the last pause; a comma inside "50,000" isn't one.
        let start = before.range(of: #"[,;:.!?]\s(?!.*[,;:.!?]\s)"#, options: .regularExpression)?.upperBound
        let clause = before[(start ?? before.startIndex)...]
        let scales = ["hundred": 100, "thousand": 1_000, "million": 1_000_000, "billion": 1_000_000_000]
        let words = clause.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if let word = words.last(where: { scales[String($0)] != nil }) { return scales[String(word)] }
        // Digits: the largest of those scales the number is a whole multiple of.
        let number = clause.range(of: #"\d{1,3}(?:,\d{3})+$|\d+$"#, options: .regularExpression)
            .flatMap { Int(clause[$0].filter(\.isNumber)) }
        guard let number, number > 0 else { return nil }
        return [1_000_000_000, 1_000_000, 1_000, 100].first { number >= $0 && number % $0 == 0 }
    }

    /// The number said in words at the start of some words, and the words that say it:
    /// "twenty six" is 26, "a thousand dollars" 1000, "one hundred and five" 105, "one
    /// point five million" 1,500,000. A number said with "point" also has `decimal`, the
    /// digits of how it's written before any scale ("1.5" → "15"). nil when the words
    /// don't start with a number.
    static func spokenNumber(_ tokens: ArraySlice<String>) -> (value: Double, words: [String], decimal: String?)? {
        let units = ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
                     "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
                     "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20,
                     "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]
        let scales = ["thousand": 1_000, "million": 1_000_000, "billion": 1_000_000_000]
        var total = 0, current = 0, said: [String] = []
        var index = tokens.startIndex
        while index < tokens.endIndex {
            let token = tokens[index]
            let following = index + 1 < tokens.endIndex ? tokens[index + 1] : ""
            // No one says a number this big; a run of "hundred hundred … billion" mustn't
            // overflow.
            if total > 1_000_000_000_000_000 || current > 1_000_000_000 { break }
            if let value = units[token] {
                current += value
            } else if token == "hundred" {
                current = max(current, 1) * 100
            } else if let scale = scales[token] {
                total += max(current, 1) * scale
                current = 0
            } else if ["a", "an"].contains(token), said.isEmpty, following == "hundred" || scales[following] != nil {
                index += 1
                continue
            } else if token == "and", !said.isEmpty, units[following] != nil {
                index += 1
                continue
            } else if token == "point", !said.isEmpty, let digit = units[following], digit < 10 {
                // Digits after the point, one word each, then maybe a scale: "one point
                // five million", "two point seven five".
                said.append(token)
                index += 1
                var fraction = ""
                while index < tokens.endIndex, let digit = units[tokens[index]], digit < 10 {
                    fraction += String(digit)
                    said.append(tokens[index])
                    index += 1
                }
                var scale = 1
                if index < tokens.endIndex, let value = scales[tokens[index]] {
                    scale = value
                    said.append(tokens[index])
                }
                // In floating point, so a long string of digits can't overflow.
                let whole = total + current
                let places = pow(10, Double(fraction.count))
                let value = (Double(whole) * places + (Double(fraction) ?? 0)) * Double(scale) / places
                return (value, said, "\(whole)\(fraction)")
            } else {
                break
            }
            said.append(token)
            index += 1
        }
        return said.isEmpty ? nil : (Double(total + current), said, nil)
    }

    /// Capitalizes the first letter of each sentence ("…automatically? yes" → "Yes"). A
    /// sentence starts after ".", "?" or "!" and a space, so "auth.swift" and "e.g. the"
    /// are left alone, and so are words with their own casing ("iOS", "macOS", "user_id").
    /// `capitalizingFirst: false` leaves the start as it is, for text the model wrote.
    public static func sentenceCase(_ text: String, capitalizingFirst: Bool = true) -> String {
        var result = ""
        var capitalizeNext = capitalizingFirst
        var token = ""
        func flush() {
            guard !token.isEmpty else { return }
            var word = token
            // Only a letter after any opening quotes or brackets starts the sentence.
            if capitalizeNext, let index = word.firstIndex(where: { !"\"“‘'([".contains($0) }),
               word[index].isLetter, !keepsOwnCase(word) {
                word.replaceSubrange(index...index, with: word[index].uppercased())
            }
            result += word
            capitalizeNext = endsSentence(token)
            token = ""
        }
        for character in text {
            if character.isWhitespace {
                flush()
                result.append(character)
            } else {
                token.append(character)
            }
        }
        flush()
        return result
    }

    /// Whether a word ends a sentence: ".", "?" or "!" at its end (before any closing
    /// quotes), and not an abbreviation such as "e.g.", "p.m.", "M.Sc." or "vs.". A file
    /// name or domain ("auth.swift.", "example.com.", "io.js.") ends one: only pieces of
    /// one or two letters joined by dots, at least one of them a single letter, are
    /// abbreviations.
    private static func endsSentence(_ token: String) -> Bool {
        var core = Substring(token)
        while let last = core.last, "”’\"')]".contains(last) { core = core.dropLast() }
        guard let mark = core.last, ".?!".contains(mark) else { return false }
        guard mark == "." else { return true }
        let word = core.dropLast().lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "\"“‘'(["))
        let abbreviations: Set<String> = ["vs", "cf", "etc", "approx", "mr", "mrs", "ms", "dr", "st", "ph.d"]
        let parts = word.split(separator: ".", omittingEmptySubsequences: false)
        let initials = parts.count > 1 && parts.contains { $0.count == 1 }
            && parts.allSatisfy { (1...2).contains($0.count) && $0.allSatisfy(\.isLetter) }
        return !initials && !abbreviations.contains(word)
    }

    /// A word with its own casing that must not be capitalized: a capital after the first
    /// letter (iOS, macOS), or a digit, ".", "_", "/", ":" or "@" (auth.swift, user_id, v2).
    static func keepsOwnCase(_ token: some StringProtocol) -> Bool {
        let core = token.trimmingCharacters(in: CharacterSet(charactersIn: "\"“‘'([").union(.punctuationCharacters))
        return core.dropFirst().contains(where: \.isUppercase)
            || core.contains(where: { $0.isNumber || "._/:@".contains($0) })
    }

    /// Negatives that start a fragment the speaker cut off and abandoned: a negative, at
    /// most one more word, then a word that can't end a phrase, then a pause ("not the,
    /// just the…", "don't want the, …"). A negative before a finished phrase ("Don't merge
    /// it, the tests…") is meant, so it doesn't count. Counted once correction phrases are
    /// removed, so a correction's negative isn't counted twice. Only words that always
    /// need a noun after them count as cut off: "her", "his", "to" and "of" often end a
    /// finished phrase ("Don't call her, she's busy", "I don't want to, but…", "It's not
    /// his, it's mine"). A filler after the pause means the phrase goes on, so the
    /// negative is meant: "It's not just, like, a bug", "We should not only, you know, fix
    /// it".
    static func abandonedNegations(_ text: String) -> Int {
        let text = withoutCorrectionPhrases(text)
        let pattern = try! NSRegularExpression(pattern: #"(?i)\b(?:not|no|none|never|without|\w+n['’]t)(?:\s+\w+)?\s+(?:the|a|an|my|your|our|their|its|just|only),(?!\s*(?:like|you know|i mean|um+|uh+|er+|erm|sort of|kind of|basically|literally|well)\b)"#)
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

    /// Numbers said that a text doesn't keep, counting repeats: "16, 16, 8, 8" written as
    /// "16, 8" loses a 16 and an 8.
    public static func lostNumbers(_ said: String, in text: String) -> [String] {
        var kept: [String: Int] = [:]
        for number in numbers(text) { kept[number, default: 0] += 1 }
        var lost: [String] = []
        for number in numbers(said) {
            if let count = kept[number], count > 0 { kept[number] = count - 1 } else { lost.append(number) }
        }
        return lost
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
        // Stutters on short words: "the, the, the site" → "the site". Not numbers ("16,
        // 16, 8, 8" are four values), words repeated for emphasis ("very, very") or the
        // start of a contraction ("that, that's").
        if !keepFillers {
            text = text.replacingOccurrences(
                of: #"(?i)\b(the|a|an|to|of|in|on|at|for|from|with|and|or|but|so|if|is|was|are|i|it|we|you|he|she|they|that|this|my|our|your|can|will|just)(?:, \1\b(?!['’]))+"#,
                with: "$1", options: .regularExpression)
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Capitalize the first word unless it has its own casing ("iOS", "auth.swift").
        guard let first = text.first,
              !keepsOwnCase(text.prefix(while: { !$0.isWhitespace })) else { return text }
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
        // A marker is "number N" (or "#N") and a pause or "is": "number one, …", "number
        // two is …". It may have a lead-in ("and for number two", "as for number two",
        // "moving on to number two"), captured so it stays out of the item before; a
        // transition word only where a clause starts, so "…enough for now, and for number
        // three" keeps its "now". Never after a determiner, possessive or "that's": "my
        // number one priority", "the number two reason" and "…, that's number one" are
        // ordinary uses of a number.
        let pattern = try! NSRegularExpression(pattern: ##"""
            (?ix)
            ((?:\band\s+)?
             (?:(?:^|(?<=[.,;:?!]\s)|(?<=\band\s))
                (?:(?:then|next|now|also|so|okay|ok|as\ for|as\ to|regarding|moving\ on\ to|on\ to|onto)\b,?\s+)+)?
             (?:\band\s+)?(?:\bfor\s+)?)
            (?<!\b(?:the|a|my|your|our|his|her|their|its|this|that|that's|that’s|is|was)\s)
            (?:\bnumber\s+|\#\s?)(one|two|three|four|five|six|seven|eight|nine|ten|\d{1,2})\b
            (?:\s*[,:]|\.(?!\d)|\s+(?:is|was|would\s+be|will\s+be)\b[,:]?)\s*
            """##)
        let matches = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var numbers: [Int] = []
        for match in matches {
            guard let range = Range(match.range(at: 2), in: text) else { return nil }
            let token = text[range].lowercased()
            guard let n = words[token] ?? Int(token) else { return nil }
            numbers.append(n)
        }
        guard numbers.count >= 2, numbers == Array(1...numbers.count) else { return nil }

        for (index, match) in matches.enumerated() {
            let before = text[..<Range(match.range, in: text)!.lowerBound]
            // A marker inside a spoken quote is part of what someone else said.
            if before.filter({ $0 == "“" }).count > before.filter({ $0 == "”" }).count
                || before.filter({ $0 == "\"" }).count % 2 == 1 { return nil }
            // Each marker starts a clause: at the start, after a pause or with a lead-in
            // ("…, to that for number two"). The first must start one before its lead-in
            // too: in "Yes for number one, no for number two" each answer comes before its
            // number, and splitting there would put it under the wrong one.
            let hasLeadIn = match.range(at: 1).length > 0
            if index == 0 || !hasLeadIn, !startsClause(before) { return nil }
        }

        var items: [String] = []
        for (index, match) in matches.enumerated() {
            let start = Range(match.range, in: text)!.upperBound
            let end = index + 1 < matches.count ? Range(matches[index + 1].range, in: text)!.lowerBound : text.endIndex
            items.append(trimmedPart(text[start..<end]))
        }
        guard items.allSatisfy({ !$0.isEmpty }) else { return nil }
        var intro = trimmedPart(text[..<Range(matches[0].range, in: text)!.lowerBound])
        let introWords = intro.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        // An intro that is only an answer ("Yes, for number one, …"), or a first item that
        // starts with "and" or "but" ("…number one, and no for number two"), means the
        // answers came before their numbers.
        let answers: Set<String> = ["yes", "yeah", "yep", "yup", "no", "nope", "nah", "maybe", "sure", "correct",
                                    "agreed", "definitely", "absolutely", "probably"]
        if !introWords.isEmpty, introWords.count <= 2, introWords.allSatisfy(answers.contains) { return nil }
        if let first = items.first?.lowercased(), first.hasPrefix("and ") || first.hasPrefix("but ") { return nil }
        // An intro of only filler ("Okay,", "So") is no heading.
        let fillers: Set<String> = ["so", "okay", "ok", "alright", "well", "and", "now", "um", "uh", "then"]
        if introWords.allSatisfy(fillers.contains) { intro = "" }
        return NumberedItems(intro: intro, items: items)
    }

    /// Whether the text before a spoken item number ends a clause: nothing, or a pause
    /// mark, once trailing fillers ("okay", "so") are set aside.
    private static func startsClause(_ before: Substring) -> Bool {
        let lead = String(before).replacingOccurrences(
            of: #"(?i)(?:\b(?:so|okay|ok|alright|well|um|uh|and|now)\b[,.]?\s*)+$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = lead.last else { return true }
        return ".,;:?!".contains(last)
    }

    /// A part of a numbered dictation without the pauses around it, or a lead-in to the
    /// next number that the marker didn't take ("…slow. Moving on to", "…yes. Then").
    private static func trimmedPart(_ part: Substring) -> String {
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;"))
        var text = part.trimmingCharacters(in: edges)
        text = text.replacingOccurrences(
            of: #"(?i)(?:^|(?<=[.?!]))\s*(?:(?:and|then|next|now|so|okay|ok|also|lastly|finally)\b,?\s*)*(?:as for|as to|regarding|moving on to|on to|onto)?\s*$"#,
            with: "", options: .regularExpression)
        return text.trimmingCharacters(in: edges)
    }

    /// Joins rewritten parts back into a numbered list under an optional lead line.
    public static func numberedList(intro: String, items: [String]) -> String {
        var lead = intro.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = lead.last, ",;.".contains(last) { lead.removeLast() }
        let list = items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        guard let last = lead.last else { return list }
        // A lead that already ends in "?", "!" or ":" keeps its own mark.
        return "?!:".contains(last) ? "\(lead)\n\(list)" : "\(lead):\n\(list)"
    }

    /// For an email answered by number: the spoken greeting at the start of the intro
    /// ("Hi Sarah,") and a sign-off said as its own sentence at the end of the last item
    /// ("… No. Thanks, Jacob"), taken out so they go on their own lines around the list,
    /// as in any email. A sign-off is only taken when a name follows it, so an answer such
    /// as "no, thanks" stays where it was said.
    public static func emailFrame(_ numbered: NumberedItems) -> (greeting: String?, numbered: NumberedItems, signOff: String?) {
        var intro = numbered.intro, items = numbered.items
        var greeting: String?, signOff: String?
        let greetingPattern = try! NSRegularExpression(
            pattern: #"^(?i:hi|hello|hey|dear)\s+(?:[^\s,]+,|[^\s,]+\s+[^\s,]+,|[^\s,]+\s+[^\s,]+\s+[^\s,]+,|\p{Lu}[\p{L}'’-]*\b)\s*"#)
        if let match = greetingPattern.firstMatch(in: intro, range: NSRange(intro.startIndex..., in: intro)),
           let range = Range(match.range, in: intro) {
            var line = intro[range].trimmingCharacters(in: .whitespaces)
            if !line.hasSuffix(",") { line += "," }
            greeting = line.prefix(1).uppercased() + line.dropFirst()
            intro = trimmedPart(intro[range.upperBound...])
        }
        let signOffPattern = try! NSRegularExpression(
            pattern: #"(?<=[.!?])\s+((?i:thanks|thank you|thanks again|best|cheers|regards|best regards|kind regards|sincerely|talk soon)),?\s+(\p{Lu}[\p{L}'’-]*)\.?$"#)
        if let last = items.last,
           let match = signOffPattern.firstMatch(in: last, range: NSRange(last.startIndex..., in: last)),
           let whole = Range(match.range, in: last), let word = Range(match.range(at: 1), in: last),
           let name = Range(match.range(at: 2), in: last) {
            let remaining = trimmedPart(last[..<whole.lowerBound])
            if !remaining.isEmpty {
                signOff = last[word].prefix(1).uppercased() + last[word].dropFirst() + ",\n" + last[name]
                items[items.count - 1] = remaining
            }
        }
        return (greeting, NumberedItems(intro: intro, items: items), signOff)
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
