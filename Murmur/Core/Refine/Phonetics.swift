import Foundation

/// A compact Metaphone-style phonetic coder.
///
/// The point is to make "sue pa base" and "Supabase" collapse to the same key, so a
/// misheard multi-word span can be matched back to a single vocabulary term. Spaces are
/// dropped before coding, which is what makes the cross-word matching work.
enum Phonetics {

    /// Phonetic key for a word or phrase.
    ///
    /// Each word is coded independently and the codes are then joined, which matters:
    /// coding "route handler" as one string would invent a "th" digraph across the word
    /// boundary and code it as a theta. Runs are collapsed after joining so that
    /// "zoo stand" (s + stnt) and "Zustand" (stnt) land on the same key.
    static func key(_ input: String) -> String {
        let words = input.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" || $0 == "." || $0 == "/" })
        guard !words.isEmpty else { return "" }
        // Only the very first word keeps its leading vowel. Keeping it on every word would
        // make "tar ee" (t-r-e) miss "Tauri" (t-r) purely because of how the recogniser
        // happened to split the words.
        let joined = words.enumerated()
            .map { i, w in i == 0 ? word(String(w)) : dropLeadingVowel(word(String(w))) }
            .joined()
        var collapsed = ""
        for ch in joined where collapsed.last != ch { collapsed.append(ch) }
        return collapsed
    }

    /// Phonetic key for a single word. Returns "" for input with no codeable letters.
    static func word(_ input: String) -> String {
        let letters = input.lowercased().unicodeScalars
            .filter { CharacterSet.lowercaseLetters.contains($0) }
        guard !letters.isEmpty else { return "" }
        let w = Array(String(String.UnicodeScalarView(letters)))

        var out = ""
        var i = 0

        // A leading vowel is the only vowel that survives; it meaningfully distinguishes
        // words ("auth" vs "th"), while interior vowels are what speech recognition
        // most often gets wrong.
        if isVowel(w[0]) { out.append(w[0]) }

        while i < w.count {
            let c = w[i]
            let next = i + 1 < w.count ? w[i + 1] : Character(" ")
            let prev = i > 0 ? w[i - 1] : Character(" ")

            // Collapse doubled consonants ("ss" -> "s"), except "cc" which we let fall through.
            if c == prev && c != "c" && !isVowel(c) { i += 1; continue }

            switch c {
            case "a", "e", "i", "o", "u":
                break // interior vowels are dropped

            case "b":
                // silent b in "mb" at the end ("thumb")
                if !(i == w.count - 1 && prev == "m") { out.append("b") }

            case "c":
                if next == "h" {
                    out.append("x"); i += 1          // "ch" -> X
                } else if next == "i" && i + 2 < w.count && w[i + 2] == "a" {
                    out.append("x"); i += 1          // "cia" -> X
                } else if next == "e" || next == "i" || next == "y" {
                    out.append("s")                  // soft c
                } else {
                    out.append("k")
                }

            case "d":
                if next == "g" && i + 2 < w.count && "eiy".contains(w[i + 2]) {
                    out.append("j"); i += 2          // "dge" -> J
                } else {
                    out.append("t")                  // d and t are routinely confused
                }

            case "g":
                if next == "h" {
                    // "gh" is silent unless it opens the word ("ghost")
                    if i == 0 { out.append("k") }
                    i += 1
                } else if next == "n" {
                    // silent g in "gn" ("sign")
                    i += 1
                } else if next == "e" || next == "i" || next == "y" {
                    out.append("j")                  // soft g
                } else {
                    out.append("k")
                }

            case "h":
                // h is only audible after a vowel and before a vowel
                if isVowel(prev) && isVowel(next) { out.append("h") }
                else if i == 0 && isVowel(next) { out.append("h") }

            case "k":
                if prev != "c" { out.append("k") }   // "ck" already coded as K

            case "p":
                if next == "h" { out.append("f"); i += 1 } else { out.append("p") }

            case "q":
                out.append("k")

            case "s":
                if next == "h" { out.append("x"); i += 1 }
                else if next == "i" && i + 2 < w.count && "ao".contains(w[i + 2]) { out.append("x") }
                else { out.append("s") }

            case "t":
                if next == "h" { out.append("0"); i += 1 }      // theta
                else if next == "i" && i + 2 < w.count && "ao".contains(w[i + 2]) { out.append("x") }
                else { out.append("t") }

            case "v":
                out.append("f")

            case "w", "y":
                // only audible before a vowel
                if isVowel(next) { out.append(c) }

            case "x":
                out.append("ks")

            case "z":
                out.append("s")

            case "n", "m", "l", "r", "f", "j":
                out.append(c)

            default:
                break
            }
            i += 1
        }

        // Collapse any runs the substitutions created (e.g. "s"+"s" from "z"+"s").
        var collapsed = ""
        for ch in out where collapsed.last != ch { collapsed.append(ch) }
        return collapsed
    }

    private static func isVowel(_ c: Character) -> Bool {
        "aeiou".contains(c)
    }

    private static func dropLeadingVowel(_ s: String) -> String {
        guard let f = s.first, isVowel(f) else { return s }
        return String(s.dropFirst())
    }

    // MARK: - Fuzzy comparison

    /// How much phonetic drift to tolerate between two keys, scaled to the *shorter* of
    /// the two so a long misheard span can't stretch to reach a short term.
    /// Keys of two sounds or fewer get no slack — at that size everything collides.
    static func tolerance(_ a: String, _ b: String) -> Int {
        let shortest = min(a.count, b.count)
        guard shortest > 2 else { return 0 }
        return min(2, max(1, shortest / 3))
    }

    /// True when two phonetic keys are close enough to be the same term.
    /// Requires a shared first sound, which kills most spurious matches cheaply.
    static func matches(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard let fa = a.first, let fb = b.first, fa == fb else { return false }
        let limit = tolerance(a, b)
        guard limit > 0, abs(a.count - b.count) <= limit else { return false }
        return distance(a, b, limit: limit) <= limit
    }

    /// Levenshtein distance, abandoned early once it exceeds `limit`.
    static func distance(_ a: String, _ b: String, limit: Int) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }

        var prev = Array(0...y.count)
        var cur = [Int](repeating: 0, count: y.count + 1)

        for i in 1...x.count {
            cur[0] = i
            var rowBest = cur[0]
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
                rowBest = min(rowBest, cur[j])
            }
            if rowBest > limit { return limit + 1 }
            swap(&prev, &cur)
        }
        return prev[y.count]
    }
}
