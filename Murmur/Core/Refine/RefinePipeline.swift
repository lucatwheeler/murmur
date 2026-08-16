import Foundation

/// Raw transcript in, finished text out.
///
/// Order matters: vocabulary repair runs first and deterministically, so the model sees
/// "Supabase" rather than "sue pa base" and has no excuse to invent something. The model's
/// output is then measured against its input, and discarded if it drifted.
final class RefinePipeline {

    struct Output {
        var text: String
        /// What the deterministic pass fixed, for history and learning.
        var replacements: [PhraseRepair.Replacement]
        /// Set when the model's rewrite was rejected, so the UI can say why.
        var guardTripped: String?
        var usedModel: Bool
        var duration: TimeInterval
    }

    private let refiner = LLMRefiner()

    func prewarm(mode: RefineMode, appContext: String?) {
        refiner.prewarm(mode: mode, appContext: appContext)
    }

    func run(transcript: String,
             mode: RefineMode,
             vocabulary: VocabularyStore,
             appContext: String?) async -> Output {

        let started = Date()
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Output(text: "", replacements: [], guardTripped: nil,
                          usedModel: false, duration: 0)
        }

        // 1. Deterministic vocabulary repair — safe in every mode.
        let repaired = PhraseRepair.apply(to: trimmed, vocabulary: vocabulary)

        guard mode.usesModel else {
            return Output(text: repaired.text, replacements: repaired.replacements,
                          guardTripped: nil, usedModel: false,
                          duration: Date().timeIntervalSince(started))
        }

        // 2. Model cleanup.
        let terms = vocabulary.terms
            .filter { $0.isEnabled }
            .sorted { $0.weight > $1.weight }
            .map(\.term)

        do {
            let rewritten = try await refiner.refine(repaired.text, mode: mode,
                                                     appContext: appContext, vocabulary: terms)

            // 3. Guard: did it still say what you said?
            let verdict = DriftGuard.check(original: repaired.text, rewritten: rewritten, mode: mode)
            if verdict.accepted {
                return Output(text: rewritten, replacements: repaired.replacements,
                              guardTripped: nil, usedModel: true,
                              duration: Date().timeIntervalSince(started))
            }
            // Rejected — fall back to your words, cleaned only by the safe pass.
            return Output(text: repaired.text, replacements: repaired.replacements,
                          guardTripped: verdict.reason, usedModel: false,
                          duration: Date().timeIntervalSince(started))

        } catch {
            // Model unavailable or failed: still better to deliver the repaired transcript
            // than to lose the dictation entirely.
            return Output(text: repaired.text, replacements: repaired.replacements,
                          guardTripped: nil, usedModel: false,
                          duration: Date().timeIntervalSince(started))
        }
    }
}
