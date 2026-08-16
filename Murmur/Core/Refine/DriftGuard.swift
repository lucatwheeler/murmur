import Foundation

/// Decides whether the model's rewrite is still recognisably what you said.
///
/// Small on-device models occasionally answer the dictation instead of formatting it, or
/// quietly "improve" a sentence into something you didn't say. Rather than trusting the
/// prompt alone, every rewrite is measured against the original and thrown away if it
/// drifted too far. Rejecting is cheap; a silently reworded sentence is expensive.
enum DriftGuard {

    struct Verdict {
        let accepted: Bool
        let drift: Double
        let reason: String?
    }

    /// Words that carry no meaning and are expected to disappear, so their loss
    /// shouldn't count against the rewrite.
    private static let expendable: Set<String> = [
        "um", "uh", "erm", "ah", "oh", "like", "so", "well", "just", "really", "actually",
        "basically", "literally", "you", "know", "i", "mean", "kind", "of", "sort",
        "a", "an", "the", "and", "or", "but", "then", "that", "is", "was", "it",
        "to", "in", "on", "at", "for", "with", "my", "we", "he", "she", "they"
    ]

    static func check(original: String, rewritten: String, mode: RefineMode) -> Verdict {
        let orig = tokens(original)
        let new = tokens(rewritten)

        guard !orig.isEmpty else {
            return Verdict(accepted: !new.isEmpty, drift: 0, reason: nil)
        }
        guard !new.isEmpty else {
            return Verdict(accepted: false, drift: 1, reason: "empty result")
        }

        // A rewrite that balloons is a model that started answering rather than formatting.
        let lengthRatio = Double(new.count) / Double(orig.count)
        if lengthRatio > 1.5 {
            return Verdict(accepted: false, drift: lengthRatio - 1,
                           reason: "model added content (\(orig.count) → \(new.count) words)")
        }

        // How much of what you actually said survived?
        let meaningful = orig.filter { !expendable.contains($0) }
        guard !meaningful.isEmpty else {
            return Verdict(accepted: lengthRatio <= 1.5, drift: 0, reason: nil)
        }

        var remaining = counts(new)
        var kept = 0
        for word in meaningful {
            if let n = remaining[word], n > 0 {
                remaining[word] = n - 1
                kept += 1
            }
        }
        let lost = 1 - (Double(kept) / Double(meaningful.count))

        // Words that appeared from nowhere. A few are normal (contractions splitting,
        // "gonna" -> "going to"); a lot means invention.
        let origSet = Set(orig)
        let invented = new.filter { !origSet.contains($0) && !expendable.contains($0) }
        let inventionRate = Double(invented.count) / Double(new.count)

        let drift = max(lost, inventionRate)
        if drift > mode.maxDrift {
            let reason = lost >= inventionRate
                ? String(format: "dropped %.0f%% of your words", lost * 100)
                : String(format: "introduced %.0f%% new words", inventionRate * 100)
            return Verdict(accepted: false, drift: drift, reason: reason)
        }
        return Verdict(accepted: true, drift: drift, reason: nil)
    }

    // MARK: - Helpers

    private static func tokens(_ s: String) -> [String] {
        s.lowercased()
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    private static func counts(_ words: [String]) -> [String: Int] {
        var d: [String: Int] = [:]
        for w in words { d[w, default: 0] += 1 }
        return d
    }
}
