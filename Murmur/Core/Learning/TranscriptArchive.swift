import Foundation

/// Appends every dictation to ~/Dictation/YYYY-MM.md.
///
/// Plain, timestamped markdown on disk: greppable, syncable, and ready to hand to
/// another tool wholesale. No database, no export step.
enum TranscriptArchive {

    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Dictation", isDirectory: true)
    }

    private static let month: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        return f
    }()

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static func append(_ text: String, app: String?, date: Date = Date()) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("\(month.string(from: date)).md")

        let source = app.map { " · \($0)" } ?? ""
        let entry = "- **\(time.string(from: date))**\(source) — \(trimmed)\n"
        guard let data = entry.data(using: .utf8) else { return }

        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            let header = "# Dictation — \(month.string(from: date))\n\n"
            try? (header + entry).data(using: .utf8)?.write(to: file)
        }
    }
}
