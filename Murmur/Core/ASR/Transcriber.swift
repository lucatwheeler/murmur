import Foundation
import Speech
import AVFoundation

/// Streaming on-device speech recognition via Apple's `SpeechAnalyzer`.
///
/// Emits volatile (in-progress) text as you speak so the bar can show it live, and a final
/// transcript once analysis is finalised.
final class Transcriber {

    enum TranscriberError: LocalizedError {
        case localeUnsupported(String)
        case assetsUnavailable
        case noAudioFormat

        var errorDescription: String? {
            switch self {
            case .localeUnsupported(let id):
                return "Murmur can't transcribe \(id) yet. Pick another language in Settings."
            case .assetsUnavailable:
                return "macOS is still downloading the speech model for this language."
            case .noAudioFormat:
                return "No compatible audio format was available for transcription."
            }
        }
    }

    /// Text confirmed so far this session.
    private(set) var finalizedText: String = ""
    /// Best guess at the words still being spoken.
    private(set) var volatileText: String = ""

    var onUpdate: ((_ finalized: String, _ volatile: String) -> Void)?

    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var resultsTask: Task<Void, Never>?

    // MARK: - Availability

    static func isSupported(locale: Locale) async -> Bool {
        await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil
    }

    /// Ensures the on-device model for `locale` is present, downloading if macOS offers it.
    static func prepareAssets(for locale: Locale) async throws {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else {
            throw TranscriberError.localeUnsupported(locale.identifier)
        }
        let installed = await SpeechTranscriber.installedLocales
            .contains { $0.identifier(.bcp47) == supported.identifier(.bcp47) }
        guard !installed else { return }

        let probe = SpeechTranscriber(locale: supported, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
            try await request.downloadAndInstall()
        }
    }

    // MARK: - Session

    /// Prepares the analyser and returns the audio format the caller must supply.
    func makeSession(locale: Locale) async throws -> AVAudioFormat {
        let resolved = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
            ?? Locale(identifier: "en-US")

        // Progressive transcription gives us volatile results, which is what makes text
        // appear while you're still talking rather than only at the end.
        let transcriber = SpeechTranscriber(locale: resolved, preset: .progressiveTranscription)
        self.transcriber = transcriber

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw TranscriberError.noAudioFormat
        }

        finalizedText = ""
        volatileText = ""

        resultsTask = Task { [weak self] in
            guard let transcriber = self?.transcriber else { return }
            do {
                for try await result in transcriber.results {
                    guard let self else { return }
                    let text = String(result.text.characters)
                    if result.isFinal {
                        self.finalizedText += text
                        self.volatileText = ""
                    } else {
                        self.volatileText = text
                    }
                    self.onUpdate?(self.finalizedText, self.volatileText)
                }
            } catch {
                // A cancelled session throws on teardown; nothing useful to report.
            }
        }

        try await analyzer.prepareToAnalyze(in: format)
        return format
    }

    /// Begins consuming microphone input. Returns once the stream is attached.
    func start(inputSequence: AsyncStream<AnalyzerInput>) async throws {
        guard let analyzer else { return }
        try await analyzer.start(inputSequence: inputSequence)
    }

    /// Finalises analysis and returns the complete transcript.
    func finish() async -> String {
        guard let analyzer else { return finalizedText }
        do {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            await analyzer.cancelAndFinishNow()
        }
        // Let the results task drain whatever finalisation produced.
        _ = await resultsTask?.result
        resultsTask = nil
        self.analyzer = nil
        self.transcriber = nil

        let combined = (finalizedText + volatileText).trimmingCharacters(in: .whitespacesAndNewlines)
        return combined
    }

    /// Abandons the session without producing text.
    func cancel() async {
        resultsTask?.cancel()
        resultsTask = nil
        if let analyzer { await analyzer.cancelAndFinishNow() }
        analyzer = nil
        transcriber = nil
        finalizedText = ""
        volatileText = ""
    }
}
