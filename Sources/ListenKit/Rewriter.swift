import Foundation
import FoundationModels

/// One try at rewriting a transcript in a style, kept so a dictation can be reviewed
/// later (in the opt-in test log and by the eval tool).
public struct Attempt: Codable, Sendable {
    public let style: Style
    /// What the model returned, before tidying. nil if it threw.
    public let reply: String?
    public let accepted: Bool
    /// Why the reply couldn't be used as it came; empty when it could.
    public let rejections: [Output.Rejection]
    /// Accepted only once the sentences it dropped were put back from the transcript.
    public let repaired: Bool
    public let error: String?
    public let seconds: Double
}

public struct Rewrite: Sendable {
    /// The text to paste.
    public let text: String
    public let attempts: [Attempt]
    /// Why the model wasn't used at all, if it wasn't.
    public let skipped: String?
}

/// Rewrites a transcript with Apple's on-device language model. Nothing leaves the Mac.
public enum Rewriter {
    /// nil when the model can be used; otherwise why not, in plain words.
    public static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(.appleIntelligenceNotEnabled):
            return "Turn on Apple Intelligence in System Settings to clean up dictation."
        case .unavailable(.modelNotReady):
            return "Apple Intelligence is still getting ready. Dictation is pasted as heard until then."
        case .unavailable(.deviceNotEligible):
            return "This Mac can't run Apple Intelligence, so dictation is pasted as heard."
        case .unavailable:
            return "Apple Intelligence isn't available, so dictation is pasted as heard."
        }
    }

    /// The text to paste. A rewrite that only dropped a sentence gets it back from the
    /// transcript. A styled rewrite that changes what you meant is retried as Clean, and
    /// if that fails too the transcript is used: you never lose what you said.
    public static func rewrite(_ heard: String, style: Style, vocabulary: [String]) async -> Rewrite {
        var transcript = heard
        if style != .raw {
            // Mechanical clean-up first (um/uh, "the, the" stutters, spoken quotes), so the
            // model starts from tidier text and the checks compare against it.
            transcript = Output.basic(Output.spokenPunctuation(transcript))
            if style == .prompt { transcript = Output.spokenCode(transcript) }
        }
        if style != .raw, unavailableReason == nil, let numbered = Output.numberedItems(transcript) {
            return await rewriteNumbered(numbered, style: style, vocabulary: vocabulary)
        }
        var text = Output.basic(transcript, keepFillers: style == .raw)
        var attempts: [Attempt] = []
        var skipped: String?
        if style == .raw {
            skipped = "Raw style"
        } else if let reason = unavailableReason {
            skipped = reason
        } else if transcript.split(separator: " ").count <= 1 {
            skipped = "One word"
        } else {
            for attemptStyle in style == .clean ? [style] : [style, .clean] {
                let attempt = await attemptRewrite(transcript, style: attemptStyle)
                attempts.append(attempt.record)
                if let written = attempt.text {
                    text = written
                    break
                }
            }
        }
        return Rewrite(text: Output.applyVocabulary(vocabulary, to: text), attempts: attempts, skipped: skipped)
    }

    /// Spoken numbered answers: each part is rewritten on its own (as Clean, so nothing is
    /// restructured) and numbered exactly as said, so answers stay with their numbers and
    /// no item is split, merged or invented. In an email the spoken greeting and sign-off
    /// go on their own lines around the list.
    private static func rewriteNumbered(_ numbered: Output.NumberedItems, style: Style,
                                        vocabulary: [String]) async -> Rewrite {
        var numbered = numbered
        var greeting: String?, signOff: String?
        if style == .email { (greeting, numbered, signOff) = Output.emailFrame(numbered) }
        var attempts: [Attempt] = []
        func part(_ text: String) async -> String {
            guard text.split(separator: " ").count > 1 else { return Output.sentenceCase(Output.basic(text)) }
            let attempt = await attemptRewrite(text, style: .clean)
            attempts.append(attempt.record)
            guard let written = attempt.text else { return Output.sentenceCase(Output.basic(text)) }
            // The model's casing stands ("npm install fails", "auth.swift"); only a sentence
            // it left lowercase after a "?" or "." is capitalized ("…automatically? yes").
            return Output.sentenceCase(written, capitalizingFirst: false)
        }
        let intro = numbered.intro.isEmpty ? "" : await part(numbered.intro)
        var items: [String] = []
        for item in numbered.items { items.append(await part(item)) }
        var text = Output.numberedList(intro: intro, items: items)
        if let greeting { text = "\(greeting)\n\n\(text)" }
        if let signOff { text += "\n\n\(signOff)" }
        return Rewrite(text: Output.applyVocabulary(vocabulary, to: text), attempts: attempts,
                       skipped: attempts.isEmpty ? "Every part one word" : nil)
    }

    private static func attemptRewrite(_ transcript: String, style: Style) async -> (text: String?, record: Attempt) {
        let start = Date()
        guard let session = makeSession(style) else {
            return (nil, Attempt(style: style, reply: nil, accepted: false, rejections: [], repaired: false,
                                 error: "No instructions", seconds: 0))
        }
        // A rewrite is about as long as what was said; anything far longer is an answer
        // that would be rejected anyway, so stop generating early.
        let limit = transcript.split(separator: " ").count * 3 + 80
        do {
            let reply = try await session.respond(
                to: Instructions.wrap(transcript),
                options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: limit))
            let review = Output.review(reply.content, transcript: transcript)
            // A rewrite that only left a sentence out gets it back from the transcript,
            // which beats retrying or pasting the transcript; nothing else is repaired.
            let repaired = review.rejections.isEmpty ? nil : Output.repair(review, transcript: transcript)
            let text = review.rejections.isEmpty ? review.text : repaired
            return (text, Attempt(style: style, reply: reply.content, accepted: text != nil,
                                  rejections: review.rejections, repaired: repaired != nil, error: nil,
                                  seconds: Date().timeIntervalSince(start)))
        } catch {
            return (nil, Attempt(style: style, reply: nil, accepted: false, rejections: [], repaired: false,
                                 error: String(describing: error), seconds: Date().timeIntervalSince(start)))
        }
    }

    private static func makeSession(_ style: Style) -> LanguageModelSession? {
        guard let instructions = Instructions.forStyle(style) else { return nil }
        // Permissive guardrails: this is a rewrite of the user's own words, which the
        // default guardrails sometimes refuse for harmless text.
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        return LanguageModelSession(model: model, instructions: instructions)
    }

    /// Loads the model ahead of the first dictation so the first one is fast.
    public static func prewarm() {
        guard unavailableReason == nil else { return }
        LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations)).prewarm()
    }
}
