import Foundation

/// One term Murmur should recognise, plus how it earned its place.
struct VocabTerm: Codable, Identifiable, Hashable {
    enum Origin: String, Codable {
        case seeded    // scraped from the user's own code and writing
        case learned   // inferred from a correction the user made
        case manual    // typed into Settings by hand
    }

    var id: UUID = UUID()
    var term: String
    var origin: Origin
    /// How many times this term has been applied or confirmed. Higher wins ties.
    var weight: Int = 1
    var addedAt: Date = Date()
    /// Extra spoken forms that should map to this term, learned over time
    /// ("sequel light" -> "SQLite"). Stored verbatim; matched phonetically.
    var aliases: [String] = []

    var isEnabled: Bool = true
}

/// The user's personal dictionary. Persisted as JSON in Application Support.
@Observable
final class VocabularyStore {
    private(set) var terms: [VocabTerm] = []

    private let url: URL

    /// One searchable spoken form of a term.
    struct Entry {
        let key: String        // phonetic key
        let term: VocabTerm
        let isAlias: Bool      // aliases are user-confirmed, so they match more aggressively
    }

    /// Exact-key lookup, tried first.
    private(set) var index: [String: VocabTerm] = [:]
    /// Full list, scanned when the exact lookup misses.
    private(set) var entries: [Entry] = []
    /// how many words the longest term spans, so the matcher knows how wide to look
    private(set) var maxSpan: Int = 1

    init(directory: URL = VocabularyStore.defaultDirectory) {
        self.url = directory.appendingPathComponent("vocabulary.json")
        load()
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Murmur", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    // MARK: - Mutation

    func add(_ term: String, origin: VocabTerm.Origin) {
        let clean = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if let i = terms.firstIndex(where: { $0.term.caseInsensitiveCompare(clean) == .orderedSame }) {
            terms[i].weight += 1
            reindex()
            save()
            return
        }
        terms.append(VocabTerm(term: clean, origin: origin))
        reindex()
        save()
    }

    /// Record that `heard` should have come out as `term` — the core of learning.
    func addAlias(_ heard: String, for term: String) {
        let heardClean = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !heardClean.isEmpty,
              let i = terms.firstIndex(where: { $0.term.caseInsensitiveCompare(term) == .orderedSame })
        else {
            // Unknown target: adopt the corrected form as a new term.
            add(term, origin: .learned)
            return
        }
        if !terms[i].aliases.contains(where: { $0.caseInsensitiveCompare(heardClean) == .orderedSame }) {
            terms[i].aliases.append(heardClean)
        }
        terms[i].weight += 1
        reindex()
        save()
    }

    func remove(_ id: UUID) {
        terms.removeAll { $0.id == id }
        reindex()
        save()
    }

    func setEnabled(_ id: UUID, _ enabled: Bool) {
        guard let i = terms.firstIndex(where: { $0.id == id }) else { return }
        terms[i].isEnabled = enabled
        reindex()
        save()
    }

    func addMany(_ newTerms: [String], origin: VocabTerm.Origin) {
        let existing = Set(terms.map { $0.term.lowercased() })
        for t in newTerms {
            let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, !existing.contains(clean.lowercased()) else { continue }
            terms.append(VocabTerm(term: clean, origin: origin))
        }
        reindex()
        save()
    }

    // MARK: - Index

    private func reindex() {
        var map: [String: VocabTerm] = [:]
        var list: [Entry] = []
        var span = 1
        // Sort ascending so that higher-weight terms overwrite lighter ones on collision.
        for t in terms.filter({ $0.isEnabled }).sorted(by: { $0.weight < $1.weight }) {
            for (i, form) in ([t.term] + t.aliases).enumerated() {
                let k = Phonetics.key(form)
                guard !k.isEmpty else { continue }
                map[k] = t
                list.append(Entry(key: k, term: t, isAlias: i > 0))
                span = max(span, form.split(separator: " ").count + 1)
            }
        }
        index = map
        entries = list
        maxSpan = min(span, 4)
    }

    // MARK: - Persistence

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              let decoded = try? decoder.decode([VocabTerm].self, from: data)
        else { reindex(); return }
        terms = decoded
        reindex()
    }

    private func save() {
        let encoder = JSONEncoder()
        // Readable on disk so the file can be hand-edited or version-controlled, and
        // explicitly matched to the decoder above.
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(terms) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
