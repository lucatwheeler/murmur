import AppKit
import CoreAudio

/// Notices when a meeting starts, without listening to anything.
///
/// Detection is metadata only: CoreAudio tells us when *some* process opens the default
/// microphone, and the running-app list tells us whether a meeting app is around to blame.
/// No audio is touched until the user says yes to the prompt — that's the whole contract:
/// per-meeting consent, not all-or-nothing.
@MainActor
final class MeetingWatcher {

    /// Fired once per mic-quiet→busy transition when a meeting app is running.
    var onMeetingStart: ((_ bundle: String, _ name: String) -> Void)?
    /// True while our own capture (dictation or meeting session) holds the mic,
    /// so we don't prompt about ourselves.
    var ownCaptureActive: () -> Bool = { false }

    private var deviceID = AudioDeviceID(kAudioObjectUnknown)
    private var micBusy = false
    private var listener: AudioObjectPropertyListenerBlock?

    static let meetingApps: [(bundle: String, name: String)] = [
        ("us.zoom.xos", "Zoom"),
        ("com.microsoft.teams2", "Teams"),
        ("com.microsoft.teams", "Teams"),
        ("com.cisco.webexmeetingsapp", "Webex"),
        ("com.webex.meetingmanager", "Webex"),
        ("com.apple.FaceTime", "FaceTime"),
        ("com.hnc.Discord", "Discord"),
        ("com.tinyspeck.slackmacgap", "Slack"),
    ]

    func start() {
        armDefaultDeviceListener()
        rearmDeviceListener()
        evaluate()
    }

    // MARK: - CoreAudio plumbing

    /// The default input can change (AirPods arrive); follow it.
    private func armDefaultDeviceListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.rearmDeviceListener() }
        }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
    }

    private func rearmDeviceListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                         &address, 0, nil, &size, &id) == noErr,
              id != deviceID else { return }

        deviceID = id
        var running = runningAddress()
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in self?.evaluate() }
        }
        listener = block
        AudioObjectAddPropertyListenerBlock(deviceID, &running, .main, block)
        EventLog.log("meetings: watching input device \(id)")
    }

    private func runningAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
    }

    private func isMicBusy() -> Bool {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown) else { return false }
        var address = runningAddress()
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr else {
            return false
        }
        return value != 0
    }

    // MARK: - Decision

    private func evaluate() {
        let busy = isMicBusy()
        guard busy != micBusy else { return }
        micBusy = busy
        guard busy else { return }                     // mic went quiet: nothing to ask
        guard !ownCaptureActive() else { return }      // that's us dictating

        let running = NSWorkspace.shared.runningApplications
        for (bundle, name) in Self.meetingApps
        where running.contains(where: { $0.bundleIdentifier == bundle }) {
            EventLog.log("meetings: mic active with \(name) running — prompting")
            onMeetingStart?(bundle, name)
            return
        }
        // Mic in use but no known meeting app (a browser call, a voice memo…).
        // Prompting here would be noise; stay quiet.
    }
}

/// Continuously transcribes the user's microphone during a meeting, straight to disk.
///
/// One side only: this hears the mic, so it captures what you say (and whatever your mic
/// picks up of the room). Remote participants come with system-audio capture, which is a
/// separate build. Text is streamed to the file as it finalises — a crash loses seconds,
/// not the meeting.
@MainActor
final class MeetingSession {

    private let capture = AudioCapture()
    private var transcriber: Transcriber?
    private var written = ""

    private(set) var isRunning = false
    private(set) var appName = ""
    private(set) var appBundle = ""
    private(set) var startedAt: Date?
    private(set) var fileURL: URL?

    var onLevel: (@Sendable (Float) -> Void)? {
        get { capture.onLevel }
        set { capture.onLevel = newValue }
    }

    static var directory: URL {
        TranscriptArchive.directory.appendingPathComponent("Meetings", isDirectory: true)
    }

    func start(bundle: String, name: String, locale: Locale) async {
        guard !isRunning else { return }
        do {
            let transcriber = Transcriber()
            let format = try await transcriber.makeSession(locale: locale)

            try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            let stamp = DateFormatter()
            stamp.dateFormat = "yyyy-MM-dd HHmm"
            let url = Self.directory.appendingPathComponent("\(stamp.string(from: Date())) \(name).md")
            try? "# \(name) — \(stamp.string(from: Date()))\n\n_Your side of the call (mic only)._\n\n"
                .data(using: .utf8)?.write(to: url)

            transcriber.onUpdate = { [weak self] finalized, _ in
                Task { @MainActor in self?.flush(finalized) }
            }

            let stream = try capture.start(analyzerFormat: format)
            try await transcriber.start(inputSequence: stream)

            self.transcriber = transcriber
            self.fileURL = url
            self.appName = name
            self.appBundle = bundle
            self.startedAt = Date()
            self.written = ""
            self.isRunning = true
            EventLog.log("meetings: transcribing \(name) -> \(url.lastPathComponent)")
        } catch {
            EventLog.log("meetings: session failed — \(error.localizedDescription)")
        }
    }

    /// Stops and returns the transcript file.
    func stop() async -> URL? {
        guard isRunning else { return nil }
        capture.stop()
        let final = await transcriber?.finish() ?? ""
        flush(final)
        transcriber = nil
        isRunning = false
        EventLog.log("meetings: stopped \(appName), \(written.count) chars")
        return fileURL
    }

    /// Appends whatever finalised text hasn't been written yet.
    private func flush(_ finalized: String) {
        guard finalized.count > written.count, let url = fileURL else { return }
        let delta = String(finalized.dropFirst(written.count))
        written = finalized
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(delta.utf8))
        }
    }
}
