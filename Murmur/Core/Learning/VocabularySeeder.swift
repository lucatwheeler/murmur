import Foundation
import AppKit

/// Builds a starting vocabulary from the user's own files.
///
/// A dictation tool that has never seen your work will mishear every name you care about.
/// Rather than making you type them in, Murmur reads identifiers out of a folder you pick
/// and keeps the ones that look like real, repeatedly-used names.
nonisolated enum VocabularySeeder {

    struct Candidate {
        let term: String
        let count: Int
    }

    /// File types worth reading. Deliberately narrow — parsing binaries wastes time and
    /// produces garbage terms.
    private static let extensions: Set<String> = [
        "swift", "ts", "tsx", "js", "jsx", "py", "rs", "go", "rb", "java", "kt",
        "md", "txt", "json", "yml", "yaml", "toml"
    ]

    private static let skipDirectories: Set<String> = [
        "node_modules", ".git", "build", "dist", ".next", "venv", ".venv",
        "DerivedData", "Pods", "target", "__pycache__", ".cache", "vendor"
    ]

    /// Scans `root` and returns candidate terms, most frequent first.
    /// - Parameters:
    ///   - minimumCount: how often a term must appear before it's worth learning.
    ///   - fileLimit: stop after this many files, so a huge folder can't hang the scan.
    nonisolated static func scan(root: URL,
                     minimumCount: Int = 4,
                     fileLimit: Int = 3000,
                     limit: Int = 400) -> [Candidate] {

        var counts: [String: Int] = [:]
        var filesRead = 0

        let keys: [URLResourceKey] = [.isDirectoryKey, .nameKey]
        guard let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        for case let url as URL in walker {
            if filesRead >= fileLimit { break }

            let name = url.lastPathComponent
            if skipDirectories.contains(name) {
                walker.skipDescendants()
                continue
            }
            guard extensions.contains(url.pathExtension.lowercased()) else { continue }

            // Skip anything large enough to be generated rather than written.
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= 400_000 else { continue }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }

            filesRead += 1
            harvest(text, into: &counts)
        }

        // Also take the repo folder names themselves — those are the words you actually
        // say out loud ("the omnicrafter backend").
        if let dirs = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) {
            for dir in dirs where (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                for part in splitIdentifier(dir.lastPathComponent) where part.count >= 4 {
                    counts[part, default: 0] += minimumCount   // guarantee they survive the cut
                }
            }
        }

        return counts
            .filter { $0.value >= minimumCount && hasPlausibleShape($0.key) }
            .sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            .prefix(limit)
            .map { Candidate(term: $0.key, count: $0.value) }
    }

    /// Second pass, on the main actor because it consults the system dictionary.
    ///
    /// A term only earns a place if the spell checker *doesn't* recognise it — if macOS
    /// already knows the word, the speech recogniser almost certainly does too, and adding
    /// it would just create opportunities for false matches.
    @MainActor
    static func filterToUnusual(_ candidates: [Candidate]) -> [Candidate] {
        let checker = NSSpellChecker.shared
        return candidates.filter { candidate in
            let isCompound = candidate.term.contains(where: \.isUppercase)
                && candidate.term.contains(where: \.isLowercase)
            if isCompound { return true }
            return checker.checkSpelling(of: candidate.term, startingAt: 0).location != NSNotFound
        }
    }

    // MARK: - Extraction

    private static func harvest(_ text: String, into counts: inout [String: Int]) {
        // camelCase, PascalCase, snake_case, kebab-case and dotted package names.
        let pattern = #"[A-Za-z][A-Za-z0-9]*(?:[._-][A-Za-z0-9]+)*"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }

        let ns = text as NSString
        // Cap per file so one enormous file can't dominate the whole vocabulary.
        let range = NSRange(location: 0, length: min(ns.length, 200_000))

        regex.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match else { return }
            let token = ns.substring(with: match.range)
            guard token.count >= 4, token.count <= 30 else { return }
            for part in splitIdentifier(token) where part.count >= 4 {
                counts[part, default: 0] += 1
            }
            // Keep compound names whole too — "omnicrafter" matters as much as its parts.
            if token.rangeOfCharacter(from: CharacterSet(charactersIn: "._-")) == nil {
                counts[token, default: 0] += 1
            }
        }
    }

    /// "getUserByID" -> ["get", "User", "By", "ID"]; "my_thing" -> ["my", "thing"]
    private static func splitIdentifier(_ s: String) -> [String] {
        var parts: [String] = []
        var current = ""
        for ch in s {
            if ch == "_" || ch == "-" || ch == "." {
                if !current.isEmpty { parts.append(current); current = "" }
            } else if ch.isUppercase, let last = current.last, last.isLowercase {
                parts.append(current); current = String(ch)
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    /// Cheap structural filter, safe to run off the main thread: drops language keywords
    /// and anything that reads like a variable rather than a word you'd say aloud.
    private static func hasPlausibleShape(_ term: String) -> Bool {
        guard term.count >= 4 else { return false }
        guard term.rangeOfCharacter(from: .decimalDigits) == nil else { return false }
        return !keywords.contains(term.lowercased())
    }

    private static let keywords: Set<String> = [
        "func", "return", "class", "struct", "enum", "case", "guard", "else", "true", "false",
        "null", "nil", "void", "const", "let", "var", "import", "export", "from", "default",
        "public", "private", "static", "async", "await", "then", "this", "self", "super",
        "type", "interface", "extends", "implements", "throw", "catch", "finally", "while",
        "break", "continue", "switch", "typeof", "instanceof", "new", "delete", "with",
        "string", "number", "boolean", "object", "array", "value", "index", "count", "data",
        "props", "state", "error", "result", "config", "options", "params", "response"
    ]
}
