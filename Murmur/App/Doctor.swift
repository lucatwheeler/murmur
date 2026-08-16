import Foundation
import AppKit
import Speech
import FoundationModels
import AVFoundation

/// `Murmur.app/Contents/MacOS/Murmur --doctor` — prints what works and what doesn't.
///
/// Permissions are the hard part of a dictation app: everything fails silently and
/// identically from the user's side. This reports each dependency separately so a broken
/// install can be diagnosed in one command instead of by guesswork.
enum Doctor {

    static func runIfRequested() {
        let args = CommandLine.arguments
        guard args.contains("--doctor") || args.contains("--selftest") else { return }

        let sample = args.firstIndex(of: "--selftest").map { i -> String? in
            i + 1 < args.count ? args[i + 1] : nil
        } ?? nil

        // The diagnostics run on the main actor, so the main thread must keep pumping its
        // run loop rather than blocking on a semaphore — blocking here would deadlock
        // against the very work we're waiting for.
        final class Flag { var done = false }
        let flag = Flag()

        Task { @MainActor in
            await report(samplePath: sample)
            flag.done = true
        }

        while !flag.done {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02))
        }
        exit(0)
    }

    @MainActor
    private static func report(samplePath: String?) async {
        print("Murmur doctor\n")

        // MARK: Permissions
        line("Accessibility", Permissions.hasAccessibility,
             ok: "granted — Murmur can type into other apps",
             bad: "MISSING — Murmur cannot type. System Settings → Privacy & Security → Accessibility")

        let mic = Permissions.microphoneStatus
        line("Microphone", mic == .authorized,
             ok: "granted",
             bad: "MISSING (\(describe(mic))) — System Settings → Privacy & Security → Microphone")

        // MARK: Speech
        let installed = await SpeechTranscriber.installedLocales.map { $0.identifier(.bcp47) }
        line("Speech models", !installed.isEmpty,
             ok: "\(installed.count) installed (\(installed.prefix(4).joined(separator: ", "))\(installed.count > 4 ? "…" : ""))",
             bad: "none installed — macOS downloads these automatically; try again shortly")

        // MARK: Model
        let model = LLMRefiner.availability
        line("Cleanup model", model.ok,
             ok: "on-device model ready",
             bad: model.message ?? "unavailable")

        // MARK: Vocabulary
        let vocab = VocabularyStore()
        line("Vocabulary", true,
             ok: "\(vocab.terms.count) terms" + (vocab.terms.isEmpty
                 ? " — add some via Settings → Vocabulary → Scan a Folder…" : ""),
             bad: "")

        // MARK: End-to-end
        if let samplePath {
            print("\nSelf-test on \(samplePath):")
            await selfTest(path: samplePath, vocabulary: vocab)
        }

        print("")
        if !Permissions.hasAccessibility {
            print("Next step: grant Accessibility, then relaunch Murmur.")
        } else if mic != .authorized {
            print("Next step: grant Microphone access, then relaunch Murmur.")
        } else {
            print("All set — hold your hotkey and speak.")
        }
    }

    /// Runs a real audio file through the exact pipeline a dictation uses.
    @MainActor
    private static func selfTest(path: String, vocabulary: VocabularyStore) async {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            print("  file not found"); return
        }
        do {
            let file = try AVAudioFile(forReading: url)
            let seconds = Double(file.length) / file.fileFormat.sampleRate

            let transcriber = SpeechTranscriber(locale: Locale(identifier: "en-US"),
                                                preset: .transcription)
            let analyzer = SpeechAnalyzer(modules: [transcriber])

            let t0 = Date()
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            var raw = ""
            for try await r in transcriber.results { raw += String(r.text.characters) }
            let asr = Date().timeIntervalSince(t0)

            print(String(format: "  audio      %.1fs", seconds))
            print(String(format: "  recognised %.2fs (%.0fx realtime)", asr, seconds / max(asr, 0.001)))
            print("  raw        \(raw.trimmingCharacters(in: .whitespacesAndNewlines))")

            let pipeline = RefinePipeline()
            for mode in RefineMode.allCases {
                let out = await pipeline.run(transcript: raw, mode: mode,
                                             vocabulary: vocabulary, appContext: nil)
                print(String(format: "  %-9@ %.2fs  %@", mode.title.lowercased(), out.duration, out.text))
                if let tripped = out.guardTripped {
                    print("             guard: kept your words — \(tripped)")
                }
            }
        } catch {
            print("  failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Output

    private static func line(_ label: String, _ ok: Bool, ok okText: String, bad: String) {
        let mark = ok ? "✓" : "✗"
        print(String(format: "  %@ %-15@ %@", mark, label, ok ? okText : bad))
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
