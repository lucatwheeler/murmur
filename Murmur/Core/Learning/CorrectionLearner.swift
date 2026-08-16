import Foundation

/// Turns your corrections into vocabulary.
///
/// When you fix a word Murmur got wrong, the fix is only useful if it generalises: the
/// point isn't to remember this one sentence, it's to never mishear that word again. So a
/// correction is stored as a phonetic alias — "sue pa base" heard, "Supabase" meant — and
/// every future dictation matches against it exactly.
enum CorrectionLearner {

    struct Lesson: Hashable {
        let heard: String
        let corrected: String
    }

    /// Compares what Murmur inserted against what the text says now, and extracts the
    /// word-level substitutions. Only single-token swaps are learned; larger edits are
    /// almost always the user rewriting their own sentence, not fixing a mishearing.
    static func lessons(inserted: String, corrected: String) -> [Lesson] {
        let a = tokenize(inserted)
        let b = tokenize(corrected)
        guard !a.isEmpty, !b.isEmpty, a != b else { return [] }

        // Bail out if the text was heavily rewritten — nothing reliable to learn.
        let ops = diff(a, b)
        guard !ops.isEmpty, ops.count <= 4 else { return [] }

        return ops.compactMap { op in
            guard case let .replace(from, to) = op else { return nil }
            let heard = from.trimmingCharacters(in: .punctuationCharacters)
            let meant = to.trimmingCharacters(in: .punctuationCharacters)
            guard heard.count >= 2, meant.count >= 2,
                  heard.caseInsensitiveCompare(meant) != .orderedSame,
                  // Ignore pure casing/punctuation fixes; the model handles those.
                  heard.lowercased() != meant.lowercased()
            else { return nil }
            return Lesson(heard: heard, corrected: meant)
        }
    }

    /// Records a lesson in the vocabulary, creating the term if it's new.
    static func apply(_ lesson: Lesson, to vocabulary: VocabularyStore) {
        let known = vocabulary.terms.contains {
            $0.term.caseInsensitiveCompare(lesson.corrected) == .orderedSame
        }
        if !known {
            vocabulary.add(lesson.corrected, origin: .learned)
        }
        vocabulary.addAlias(lesson.heard, for: lesson.corrected)
    }

    // MARK: - Diff

    private enum Op {
        case replace(String, String)
        case insert(String)
        case delete(String)
    }

    private static func tokenize(_ s: String) -> [String] {
        s.split(separator: " ").map(String.init)
    }

    /// Word-level diff via longest common subsequence. Small inputs, so the simple
    /// quadratic table is fine.
    private static func diff(_ a: [String], _ b: [String]) -> [Op] {
        let n = a.count, m = b.count
        var lcs = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    lcs[i][j] = a[i].caseInsensitiveCompare(b[j]) == .orderedSame
                        ? lcs[i + 1][j + 1] + 1
                        : max(lcs[i + 1][j], lcs[i][j + 1])
                }
            }
        }

        var ops: [Op] = []
        var i = 0, j = 0
        while i < n && j < m {
            if a[i].caseInsensitiveCompare(b[j]) == .orderedSame {
                i += 1; j += 1
            } else if lcs[i + 1][j] >= lcs[i][j + 1] {
                // A deletion immediately followed by an insertion is a substitution.
                if j < m, i + 1 <= n, lcs[i + 1][j] == lcs[i][j + 1] {
                    ops.append(.replace(a[i], b[j]))
                    i += 1; j += 1
                } else {
                    ops.append(.delete(a[i])); i += 1
                }
            } else {
                ops.append(.insert(b[j])); j += 1
            }
        }
        while i < n { ops.append(.delete(a[i])); i += 1 }
        while j < m { ops.append(.insert(b[j])); j += 1 }
        return ops
    }
}
