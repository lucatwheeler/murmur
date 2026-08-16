import Foundation
import AVFoundation

/// The running app's own view of its permissions, written to disk so `--doctor` can read
/// it back.
///
/// This exists because permission checks are misleading from the command line: macOS
/// attributes a request to the *responsible* process, so the same binary launched from a
/// terminal can report "not granted" while the real app has been granted for ages. Only
/// the GUI process can answer the question truthfully.
enum StatusFile {

    struct Snapshot: Codable {
        var updated: Date
        var accessibility: Bool
        var microphone: String
        var hotkeyTapInstalled: Bool
        var phase: String
    }

    static var url: URL {
        VocabularyStore.defaultDirectory.appendingPathComponent("status.json")
    }

    static func write(hotkeyTapInstalled: Bool, phase: String) {
        let snapshot = Snapshot(
            updated: Date(),
            accessibility: Permissions.hasAccessibility,
            microphone: describe(Permissions.microphoneStatus),
            hotkeyTapInstalled: hotkeyTapInstalled,
            phase: phase
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func read() -> Snapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? decoder.decode(Snapshot.self, from: data)
        else { return nil }
        return snapshot
    }

    private static func describe(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not yet asked"
        @unknown default: return "unknown"
        }
    }
}
