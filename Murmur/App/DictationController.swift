import AppKit
import AVFoundation
import Observation

/// Orchestrates one dictation: hold key → record → transcribe → refine → insert.
@Observable
@MainActor
final class DictationController {

    enum Phase: Equatable {
        case idle
        case announce(String)  // a transient message, e.g. "ready" on launch
        case recording
        case thinking          // transcript finalising + model cleanup
        case inserted(String)  // brief confirmation
        case failed(String)

        var isBusy: Bool {
            self == .recording || self == .thinking
        }

        /// Short label for the status file, so `--doctor` can see what the app is doing.
        var name: String {
            switch self {
            case .idle:      return "idle"
            case .announce:  return "announce"
            case .recording: return "recording"
            case .thinking:  return "thinking"
            case .inserted:  return "inserted"
            case .failed:    return "failed"
            }
        }
    }

    private(set) var phase: Phase = .idle
    /// Live text while you speak, shown in the bar.
    private(set) var livePreview: String = ""
    /// Smoothed mic level, 0...1, drives the waveform.
    private(set) var level: Float = 0
    /// Non-fatal notice, e.g. the guard rejecting a rewrite.
    private(set) var notice: String?

    var settings: AppSettings
    let vocabulary: VocabularyStore
    let history: HistoryStore

    private let capture = AudioCapture()
    private let pipeline = RefinePipeline()
    private var transcriber: Transcriber?
    private let hotkey = HotkeyManager()

    private var recordingStarted: Date?
    private var contextForSession: String?
    private var didStartCleanly = false

    /// Set when Accessibility is missing, so the UI can prompt rather than fail silently.
    private(set) var needsAccessibility = false

    init(settings: AppSettings, vocabulary: VocabularyStore, history: HistoryStore) {
        self.settings = settings
        self.vocabulary = vocabulary
        self.history = history

        capture.onLevel = { [weak self] value in
            Task { @MainActor in self?.level = value }
        }
        hotkey.onPress = { [weak self] in self?.begin() }
        hotkey.onRelease = { [weak self] in self?.end() }
        hotkey.onCancel = { [weak self] in self?.cancel() }
    }

    // MARK: - Lifecycle

    /// True when the global key tap is actually installed and listening.
    private(set) var isHotkeyActive = false

    func startListening() {
        hotkey.choice = settings.hotkey
        needsAccessibility = !Permissions.hasAccessibility
        isHotkeyActive = hotkey.start()
        // Warm the model so the first dictation of the day isn't the slow one.
        pipeline.prewarm(mode: settings.mode, appContext: nil)
    }

    /// Re-checks permissions and, if Accessibility has just been granted, installs the key
    /// tap that couldn't be created at launch. Without this, granting the permission
    /// appears to do nothing until the app is restarted.
    func refreshPermissionState() {
        let trusted = Permissions.hasAccessibility
        needsAccessibility = !trusted
        if trusted && !isHotkeyActive {
            isHotkeyActive = hotkey.start()
        } else if !trusted && isHotkeyActive {
            hotkey.stop()
            isHotkeyActive = false
        }
    }

    func updateHotkey() {
        hotkey.choice = settings.hotkey
    }

    func stopListening() {
        hotkey.stop()
    }

    // MARK: - Dictation

    private func begin() {
        guard !phase.isBusy else { return }

        notice = nil
        livePreview = ""
        didStartCleanly = false
        contextForSession = settings.appAwareFormatting ? FrontmostApp.context : nil
        let appName = FrontmostApp.name

        phase = .recording
        hotkey.isCapturing = true
        recordingStarted = Date()
        if settings.soundEnabled { Sounds.start() }

        Task { @MainActor in
            do {
                let transcriber = Transcriber()
                transcriber.onUpdate = { [weak self] finalized, volatile in
                    Task { @MainActor in
                        self?.livePreview = (finalized + volatile)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                self.transcriber = transcriber

                let format = try await transcriber.makeSession(locale: settings.locale)
                let stream = try capture.start(analyzerFormat: format)
                try await transcriber.start(inputSequence: stream)
                didStartCleanly = true
                _ = appName
            } catch {
                await failStart(error)
            }
        }
    }

    private func failStart(_ error: Error) async {
        capture.stop()
        await transcriber?.cancel()
        transcriber = nil
        hotkey.isCapturing = false
        phase = .failed(error.localizedDescription)
        if settings.soundEnabled { Sounds.error() }
        scheduleReset(after: 3)
    }

    private func end() {
        guard phase == .recording else { return }

        let audioSeconds = recordingStarted.map { Date().timeIntervalSince($0) } ?? 0
        hotkey.isCapturing = false
        capture.stop()
        level = 0

        // Too short to be speech — almost always an accidental brush of the key.
        guard didStartCleanly, audioSeconds > 0.25 else {
            Task { await transcriber?.cancel(); transcriber = nil }
            phase = .idle
            return
        }

        phase = .thinking
        if settings.soundEnabled { Sounds.stop() }

        let appName = FrontmostApp.name
        let context = contextForSession
        let mode = settings.mode

        Task { @MainActor in
            guard let transcriber else { phase = .idle; return }
            let raw = await transcriber.finish()
            self.transcriber = nil

            guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                phase = .idle
                return
            }

            let result = await pipeline.run(transcript: raw, mode: mode,
                                            vocabulary: vocabulary, appContext: context)
            guard !result.text.isEmpty else { phase = .idle; return }

            TextInjector.insert(result.text)
            if settings.soundEnabled { Sounds.inserted() }

            if let reason = result.guardTripped {
                notice = "Kept your original wording — cleanup \(reason)."
            }

            if settings.keepHistory {
                history.add(Dictation(
                    raw: raw, final: result.text, appName: appName, mode: mode,
                    usedModel: result.usedModel, guardTripped: result.guardTripped,
                    duration: result.duration, audioSeconds: audioSeconds
                ))
            }

            // Applying a repair is evidence the term is real — bump its weight.
            for replacement in result.replacements {
                vocabulary.addAlias(replacement.heard, for: replacement.replacement)
            }

            phase = .inserted(result.text)
            scheduleReset(after: 1.2)
        }
    }

    func cancel() {
        guard phase.isBusy else { return }
        hotkey.isCapturing = false
        capture.stop()
        level = 0
        livePreview = ""
        Task { await transcriber?.cancel(); transcriber = nil }
        phase = .idle
        if settings.soundEnabled { Sounds.cancel() }
    }

    private func scheduleReset(after seconds: TimeInterval) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if !phase.isBusy { phase = .idle; livePreview = "" }
        }
    }

    func dismissNotice() { notice = nil }

    /// Shows a transient message in the floating bar.
    ///
    /// The menu bar icon is easy to miss — on a notched Mac with a busy menu bar, macOS
    /// hides it entirely — so the app says hello where it can actually be seen.
    func announce(_ message: String, for seconds: TimeInterval = 4) {
        guard !phase.isBusy else { return }
        phase = .announce(message)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if case .announce = phase { phase = .idle }
        }
    }
}

/// Short system sounds for state changes. Quiet enough to live with all day.
enum Sounds {
    static func start()    { NSSound(named: "Tink")?.play() }
    static func stop()     { NSSound(named: "Morse")?.play() }
    static func inserted() { NSSound(named: "Pop")?.play() }
    static func cancel()   { NSSound(named: "Bottle")?.play() }
    static func error()    { NSSound(named: "Basso")?.play() }
}
