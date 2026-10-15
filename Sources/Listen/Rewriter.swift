import FoundationModels
import ListenKit

/// Rewrites a transcript with Apple's on-device language model. Nothing leaves the Mac.
enum Rewriter {
    /// nil when the model can be used; otherwise why not, in plain words.
    static var unavailableReason: String? {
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

    /// The text to paste. A styled rewrite that changes what you meant is retried as
    /// Clean, and if that fails too the transcript is used: you never lose what you said.
    static func rewrite(_ transcript: String, style: Style, vocabulary: [String]) async -> String {
        var text = Output.basic(transcript)
        if unavailableReason == nil, transcript.split(separator: " ").count > 1 {
            for attempt in style == .clean ? [style] : [style, .clean] {
                if let written = await attemptRewrite(transcript, style: attempt) {
                    text = written
                    break
                }
            }
        }
        return Output.applyVocabulary(vocabulary, to: text)
    }

    private static func attemptRewrite(_ transcript: String, style: Style) async -> String? {
        guard let instructions = Instructions.forStyle(style) else { return nil }
        // Permissive guardrails: this is a rewrite of the user's own words, which the
        // default guardrails sometimes refuse for harmless text.
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(model: model, instructions: instructions)
        let reply = try? await session.respond(
            to: Instructions.wrap(transcript),
            options: GenerationOptions(sampling: .greedy))
        return reply.flatMap { Output.tidy($0.content, transcript: transcript) }
    }

    /// Loads the model ahead of the first dictation so the first one is fast.
    static func prewarm() {
        guard unavailableReason == nil else { return }
        LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations)).prewarm()
    }
}
