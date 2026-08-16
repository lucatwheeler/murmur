import Foundation
import AppKit

/// Deterministic first pass: swap misheard spans for known vocabulary terms.
///
/// This runs before the language model and never invents text — a span is only replaced
/// when it matches a vocabulary entry phonetically. That makes it safe to run even in
/// verbatim mode, where the model is skipped entirely.
enum PhraseRepair {

    struct Replacement: Hashable {
        let heard: String
        let replacement: String
    }

    struct Result {
        var text: String
        var replacements: [Replacement]
    }

    static func apply(to text: String, vocabulary: VocabularyStore) -> Result {
        guard !vocabulary.entries.isEmpty else { return Result(text: text, replacements: []) }

        let rawWords = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard !rawWords.isEmpty else { return Result(text: text, replacements: []) }

        var out: [String] = []
        var replacements: [Replacement] = []
        var i = 0

        while i < rawWords.count {
            // Consider every span width and keep the *best* match rather than the longest.
            // Longest-first would let "post grease side" (one edit off Postgres) beat
            // "post grease" (an exact hit) and eat the following word.
            var best: Candidate?
            let maxN = min(vocabulary.maxSpan, rawWords.count - i)
            if maxN >= 1 {
                for n in 1...maxN {
                    let joined = rawWords[i..<(i + n)].joined(separator: " ")
                    let (core, trailing) = splitTrailingPunctuation(joined)
                    guard !core.isEmpty,
                          let hit = lookup(core, in: vocabulary, spanWords: n,
                                           isSentenceStart: i == 0) else { continue }
                    let candidate = Candidate(term: hit.term, distance: hit.distance,
                                              words: n, core: core, trailing: trailing,
                                              original: joined)
                    if best == nil || candidate.beats(best!) { best = candidate }
                }
            }

            if let b = best {
                if b.core.caseInsensitiveCompare(b.term.term) != .orderedSame {
                    replacements.append(Replacement(heard: b.core, replacement: b.term.term))
                    out.append(b.term.term + b.trailing)
                } else {
                    // Already correct — keep the user's own text untouched.
                    out.append(b.original)
                }
                i += b.words
            } else {
                out.append(rawWords[i])
                i += 1
            }
        }

        return Result(text: out.joined(separator: " "), replacements: replacements)
    }

    // MARK: - Matching

    private struct Candidate {
        let term: VocabTerm
        let distance: Int
        let words: Int
        let core: String
        let trailing: String
        let original: String

        /// Closer match wins; ties go to the span that consumes fewer words, then to the
        /// more established term.
        func beats(_ other: Candidate) -> Bool {
            if distance != other.distance { return distance < other.distance }
            if words != other.words { return words < other.words }
            return term.weight > other.term.weight
        }
    }

    private static func lookup(_ span: String, in vocab: VocabularyStore,
                               spanWords: Int,
                               isSentenceStart: Bool) -> (term: VocabTerm, distance: Int)? {
        let key = Phonetics.key(span)
        guard !key.isEmpty else { return nil }

        // Already exactly right — match it so the span is consumed, but nothing is rewritten.
        if let t = vocab.entries.first(where: { $0.term.term.caseInsensitiveCompare(span) == .orderedSame })?.term {
            return (t, 0)
        }

        // A learned alias is the user telling us directly that this is what they meant,
        // so it outranks the dictionary — "clawed" really does mean Claude for them.
        if let alias = vocab.entries.first(where: { $0.isAlias && $0.key == key }) {
            return (alias.term, 0)
        }

        let exact = vocab.index[key]

        // Never rewrite something that is already a perfectly good English word, or
        // "stand" turns into "Zustand" mid-sentence. This guards the exact-key path too:
        // "stand" and "Zustand" happen to share a phonetic key exactly.
        //
        // The exception is a word the recogniser capitalised mid-sentence: that's it
        // guessing "proper noun I don't know", which is precisely when it substitutes a
        // real word for one of your terms — "Tauri" comes back as "Tory".
        let looksLikeGuessedName = !isSentenceStart && (span.first?.isUppercase ?? false)
        if spanWords == 1, !looksLikeGuessedName, isCommonWord(span) { return nil }

        if let t = exact { return (t, 0) }

        // An inexact match across several words is the riskiest kind, because a long span
        // has more room to drift. Require at least one word that isn't ordinary English,
        // which is what separates "post grease" from "store and".
        if spanWords > 1, allWordsCommon(span) { return nil }

        var best: (term: VocabTerm, distance: Int)?
        for entry in vocab.entries {
            guard Phonetics.matches(key, entry.key) else { continue }
            let d = Phonetics.distance(key, entry.key, limit: 3)
            if let b = best, !(d < b.distance || (d == b.distance && entry.term.weight > b.term.weight)) {
                continue
            }
            best = (entry.term, d)
        }
        return best
    }

    /// True when the span is ordinary English that the user almost certainly meant.
    private static func isCommonWord(_ span: String) -> Bool {
        !spellChecker.hasLearnedWord(span) && isSpelledCorrectly(span)
    }

    private static func allWordsCommon(_ span: String) -> Bool {
        span.split(separator: " ").allSatisfy { isCommonWord(String($0)) }
    }

    private static let spellChecker = NSSpellChecker.shared

    private static func isSpelledCorrectly(_ word: String) -> Bool {
        let range = spellChecker.checkSpelling(of: word, startingAt: 0)
        return range.location == NSNotFound
    }

    /// "handler.)" -> ("handler", ".)")
    private static func splitTrailingPunctuation(_ s: String) -> (String, String) {
        var core = s
        var trailing = ""
        while let last = core.last, last.isPunctuation || last.isSymbol {
            trailing.insert(last, at: trailing.startIndex)
            core.removeLast()
        }
        return (core, trailing)
    }
}
