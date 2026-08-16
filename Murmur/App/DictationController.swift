import AppKit
import AVFoundation
import Observation

/// Orchestrates one dictation: hold key → record → transcribe → refine → insert.
///
/// The cardinal rule, learned the hard way: **capture must start the instant the key goes
/// down.** Speech-model setup can take over a second cold, and a user's first words come
/// immediately — so the session is prepared *ahead of time*, audio flows into a buffering
/// stream from t≈0, and the recogniser attaches whenever it's ready and drains the
/// backlog. Setup latency becomes invisible instead of eating the start of every sentence.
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
    private let hotkey = HotkeyManager()

    /// A transcriber with its analyzer already prepared, waiting for the next press.
    private var prepared: (transcriber: Transcriber, format: AVAudioFormat)?
    private var preparing: Task<Void, Never>?

    /// The session currently recording or finishing.
    private var active: Transcriber?
    /// Attaching the analyzer to the audio stream; end() awaits this before finishing.
    private var attachTask: Task<Bool, Never>?

    private(set) var recordingStarted: Date?
    private var contextForSession: String?

    /// True while a double-tap has locked the recording open.
    private(set) var isLatched = false

    /// Meeting detection & transcription.
    private let meetingWatcher = MeetingWatcher()
    let meetingSession = MeetingSession()
    /// Non-nil while we're asking "transcribe this meeting?".
    private(set) var meetingPrompt: (bundle: String, name: String)?

    /// Set when Accessibility is missing, so the UI can prompt rather than fail silently.
    private(set) var needsAccessibility = false
    /// True when the global key monitors are installed.
    private(set) var isHotkeyActive = false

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
        hotkey.onLatch = { [weak self] latched in self?.isLatched = latched }

        // The meeting pill borrows the same level meter while no dictation is running.
        meetingSession.onLevel = { [weak self] value in
            Task { @MainActor in
                guard let self, self.phase == .idle else { return }
                self.level = value
            }
        }
    }

    // MARK: - Lifecycle

    func startListening() {
        hotkey.choice = settings.hotkey
        needsAccessibility = !Permissions.hasAccessibility
        isHotkeyActive = hotkey.start()
        pipeline.prewarm(mode: settings.mode, appContext: nil)
        prepareNextSession()

        meetingWatcher.ownCaptureActive = { [weak self] in
            guard let self else { return false }
            return self.phase.isBusy || self.meetingSession.isRunning
        }
        meetingWatcher.onMeetingStart = { [weak self] bundle, name in
            guard let self, self.settings.offerMeetingTranscription,
                  !self.meetingSession.isRunning else { return }
            self.meetingPrompt = (bundle, name)
        }
        meetingWatcher.start()

        // Auto-stop when the meeting app quits.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            Task { @MainActor in
                guard let self, self.meetingSession.isRunning,
                      app.bundleIdentifier == self.meetingSession.appBundle else { return }
                self.stopMeeting()
            }
        }
    }

    // MARK: - Meetings

    func acceptMeetingPrompt() {
        guard let prompt = meetingPrompt else { return }
        meetingPrompt = nil
        Task { @MainActor in
            await meetingSession.start(bundle: prompt.bundle, name: prompt.name, locale: settings.locale)
            if meetingSession.isRunning {
                announce("Transcribing your side of \(prompt.name)", for: 3)
            } else {
                announce("Couldn't start the meeting transcript", for: 3)
            }
        }
    }

    func declineMeetingPrompt() {
        EventLog.log("meetings: declined")
        meetingPrompt = nil
    }

    func stopMeeting() {
        Task { @MainActor in
            if let url = await meetingSession.stop() {
                level = 0
                announce("Meeting transcript saved — \(url.lastPathComponent)", for: 4)
            }
        }
    }

    func updateHotkey() {
        hotkey.choice = settings.hotkey
        // Re-arm so the monitors log the new binding.
        isHotkeyActive = hotkey.start()
    }

    func stopListening() {
        hotkey.stop()
        isHotkeyActive = false
    }

    /// Re-checks permissions. Never touches the monitors mid-dictation.
    func refreshPermissionState() {
        needsAccessibility = !Permissions.hasAccessibility
        guard !phase.isBusy else { return }
        if !needsAccessibility && !isHotkeyActive {
            isHotkeyActive = hotkey.start()
        }
    }

    /// Builds the next recognition session in the background so a keypress never waits.
    private func prepareNextSession() {
        guard preparing == nil, prepared == nil else { return }
        preparing = Task { @MainActor [weak self] in
            defer { self?.preparing = nil }
            do {
                let transcriber = Transcriber()
                let locale = self?.settings.locale ?? Locale(identifier: "en-US")
                let format = try await transcriber.makeSession(locale: locale)
                self?.prepared = (transcriber, format)
                EventLog.log("session: prepared and waiting")
            } catch {
                EventLog.log("session: preparation FAILED — \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Dictation

    private func begin() {
        guard !phase.isBusy else {
            EventLog.log("begin: ignored, already \(phase.name)")
            return
        }

        notice = nil
        livePreview = ""
        contextForSession = settings.appAwareFormatting ? FrontmostApp.context : nil
        recordingStarted = Date()
        hotkey.isCapturing = true
        phase = .recording
        if settings.soundEnabled { Sounds.start() }

        guard let (transcriber, format) = prepared.take() else {
            // No session ready (first press after a failure, or preparation still
            // running). Start capture anyway the moment we can.
            EventLog.log("begin: no prepared session, building inline")
            beginInline()
            return
        }

        active = transcriber
        transcriber.onUpdate = { [weak self] finalized, volatile in
            Task { @MainActor in
                self?.livePreview = (finalized + volatile)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Capture starts NOW — synchronously, before the analyzer is attached.
        // The stream buffers, so nothing said in the first instant is lost.
        do {
            let stream = try capture.start(analyzerFormat: format)
            EventLog.log("begin: capture rolling")
            attachTask = Task { @MainActor in
                do {
                    try await transcriber.start(inputSequence: stream)
                    EventLog.log("begin: analyzer attached")
                    return true
                } catch {
                    EventLog.log("begin: analyzer attach FAILED — \(error.localizedDescription)")
                    return false
                }
            }
        } catch {
            EventLog.log("begin: capture FAILED — \(error.localizedDescription)")
            fail(error.localizedDescription)
        }
    }

    /// Fallback path when no session was pre-built.
    private func beginInline() {
        attachTask = Task { @MainActor in
            do {
                let transcriber = Transcriber()
                let format = try await transcriber.makeSession(locale: settings.locale)
                // The user may have released while we were setting up.
                guard self.phase == .recording else { return false }
                self.active = transcriber
                transcriber.onUpdate = { [weak self] finalized, volatile in
                    Task { @MainActor in
                        self?.livePreview = (finalized + volatile)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                let stream = try capture.start(analyzerFormat: format)
                try await transcriber.start(inputSequence: stream)
                EventLog.log("begin(inline): capture + analyzer up")
                return true
            } catch {
                EventLog.log("begin(inline): FAILED — \(error.localizedDescription)")
                return false
            }
        }
    }

    private func end() {
        guard phase == .recording else {
            EventLog.log("end: ignored, phase=\(phase.name)")
            return
        }

        let audioSeconds = recordingStarted.map { Date().timeIntervalSince($0) } ?? 0
        EventLog.log("end: released after \(String(format: "%.2f", audioSeconds))s")
        hotkey.isCapturing = false
        isLatched = false
        capture.stop()          // stop the mic promptly; the stream's backlog survives
        level = 0
        phase = .thinking
        if settings.soundEnabled { Sounds.stop() }

        let appName = FrontmostApp.name
        let context = contextForSession
        let mode = settings.mode

        Task { @MainActor in
            let attached = await attachTask?.value ?? false
            attachTask = nil
            let transcriber = active
            active = nil

            defer { prepareNextSession() }

            guard attached, let transcriber else {
                EventLog.log("end: no analyzer — dropping")
                fail("Recognition didn't start — try again.")
                return
            }

            // A sub-quarter-second hold is a brush of the key, not speech.
            guard audioSeconds > 0.25 else {
                EventLog.log("end: too short, cancelled")
                await transcriber.cancel()
                phase = .idle
                return
            }

            let raw = await transcriber.finish()
            EventLog.log("end: transcript \(raw.count) chars")

            guard !raw.isEmpty else {
                phase = .idle
                return
            }

            let result = await pipeline.run(transcript: raw, mode: mode,
                                            vocabulary: vocabulary, appContext: context)
            guard !result.text.isEmpty else { phase = .idle; return }

            TextInjector.insert(result.text)
            if settings.soundEnabled { Sounds.inserted() }
            EventLog.log("end: inserted \(result.text.count) chars (model=\(result.usedModel))")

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
            TranscriptArchive.append(result.text, app: appName)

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
        EventLog.log("cancel: user escape")
        hotkey.isCapturing = false
        hotkey.resetHold()
        capture.stop()
        level = 0
        livePreview = ""
        let transcriber = active
        active = nil
        attachTask = nil
        Task { await transcriber?.cancel() }
        phase = .idle
        if settings.soundEnabled { Sounds.cancel() }
        prepareNextSession()
    }

    // MARK: - Helpers

    private func fail(_ message: String) {
        hotkey.isCapturing = false
        hotkey.resetHold()
        capture.stop()
        phase = .failed(message)
        if settings.soundEnabled { Sounds.error() }
        scheduleReset(after: 3)
        prepareNextSession()
    }

    private func scheduleReset(after seconds: TimeInterval) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if !phase.isBusy { phase = .idle; livePreview = "" }
        }
    }

    func dismissNotice() { notice = nil }

    /// Shows a transient message in the floating bar.
    func announce(_ message: String, for seconds: TimeInterval = 4) {
        guard !phase.isBusy else { return }
        phase = .announce(message)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if case .announce = phase { phase = .idle }
        }
    }
}

private extension Optional {
    /// Returns the value and clears the optional in one move.
    mutating func take() -> Wrapped? {
        defer { self = nil }
        return self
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
