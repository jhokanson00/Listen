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

    /// The text to paste. Falls back to the transcript whenever the model is missing,
    /// fails, or returns something that isn't a rewrite: you never lose what you said.
    static func rewrite(_ transcript: String, style: Style, vocabulary: [String]) async -> String {
        Output.applyVocabulary(vocabulary, to: await rewrite(transcript, style: style))
    }

    private static func rewrite(_ transcript: String, style: Style) async -> String {
        guard let instructions = Instructions.forStyle(style),
              unavailableReason == nil,
              transcript.split(separator: " ").count > 1
        else { return Output.basic(transcript) }

        // Permissive guardrails: this is a rewrite of the user's own words, which the
        // default guardrails sometimes refuse for harmless text.
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        let session = LanguageModelSession(model: model, instructions: instructions)
        do {
            let reply = try await session.respond(
                to: Instructions.wrap(transcript),
                options: GenerationOptions(sampling: .greedy))
            return Output.tidy(reply.content, transcript: transcript) ?? Output.basic(transcript)
        } catch {
            return Output.basic(transcript)
        }
    }

    /// Loads the model ahead of the first dictation so the first one is fast.
    static func prewarm() {
        guard unavailableReason == nil else { return }
        LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations)).prewarm()
    }
}
