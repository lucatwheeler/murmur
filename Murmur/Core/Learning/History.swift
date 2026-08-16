import Foundation

/// One completed dictation, kept so you can see what Murmur did and correct it.
struct Dictation: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var date: Date = Date()
    /// Straight from the recogniser, before any repair.
    var raw: String
    /// What was actually inserted.
    var final: String
    var appName: String?
    var mode: RefineMode
    var usedModel: Bool
    /// Set when the model's rewrite was rejected by the guard.
    var guardTripped: String?
    var duration: TimeInterval
    var audioSeconds: TimeInterval
}

/// A rolling window of recent dictations. Capped, because this is a convenience feature,
/// not an archive — and because everything here is a verbatim record of what you said.
@Observable
final class HistoryStore {
    private(set) var items: [Dictation] = []

    private let url: URL
    private let limit: Int

    init(directory: URL = VocabularyStore.defaultDirectory, limit: Int = 200) {
        self.url = directory.appendingPathComponent("history.json")
        self.limit = limit
        load()
    }

    func add(_ item: Dictation) {
        items.insert(item, at: 0)
        if items.count > limit { items.removeLast(items.count - limit) }
        save()
    }

    func clear() {
        items.removeAll()
        save()
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        save()
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              let decoded = try? decoder.decode([Dictation].self, from: data) else { return }
        items = decoded
    }

    private func save() {
        let encoder = JSONEncoder()
        // Must match the decoder above, or history silently vanishes on relaunch.
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
