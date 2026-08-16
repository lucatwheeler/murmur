import AppKit
import Carbon.HIToolbox

/// Which key you hold to dictate.
enum HotkeyChoice: String, CaseIterable, Codable, Identifiable {
    case rightOption
    case leftOption
    case rightCommand
    case fn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rightOption:  return "Right ⌥"
        case .leftOption:   return "Left ⌥"
        case .rightCommand: return "Right ⌘"
        case .fn:           return "Globe / fn"
        }
    }

    /// The device-dependent flag bit, which is what distinguishes left from right.
    /// NSEvent's modifierFlags carry the same underlying bits as CGEventFlags.
    var deviceFlagBits: UInt {
        switch self {
        case .rightOption:  return 0x000040   // NX_DEVICERALTKEYMASK
        case .leftOption:   return 0x000020   // NX_DEVICELALTKEYMASK
        case .rightCommand: return 0x000010   // NX_DEVICERCMDKEYMASK
        case .fn:           return UInt(NSEvent.ModifierFlags.function.rawValue)
        }
    }

    /// The physical key that generates the modifier change.
    ///
    /// Matching on the flag alone is not enough: macOS sets the fn flag on arrow keys
    /// and function keys too, so a plain Down-arrow would look exactly like "fn pressed".
    var keyCode: UInt16 {
        switch self {
        case .rightOption:  return 61
        case .leftOption:   return 58
        case .rightCommand: return 54
        case .fn:           return 63
        }
    }

    /// Whether this key needs the user to disable a system default before it's usable.
    var systemConflict: String? {
        switch self {
        case .fn:
            return "macOS also acts on the Globe key (System Settings → Keyboard → "
                 + "“Press 🌐 key to”). Set that to “Do Nothing” and log out and back in, "
                 + "or the system will fight Murmur for the held key."
        default:
            return nil
        }
    }
}

/// Global push-to-talk listener.
///
/// Built on `NSEvent` monitors rather than a CGEvent tap. Monitors are passive by
/// definition, are delivered on the main thread, and — unlike taps — are never disabled
/// behind your back for being slow. A dictation app doesn't need to modify events, so the
/// simpler mechanism with fewer failure modes wins.
final class HotkeyManager {

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onCancel: (() -> Void)?

    var choice: HotkeyChoice = .rightOption
    /// True while a dictation is in flight; enables the Escape watcher.
    var isCapturing = false

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var isDown = false

    /// Pending debounced release. macOS occasionally reports a modifier as briefly
    /// released while it is still physically held; a release only counts if no re-press
    /// arrives within the grace window.
    private var releaseTask: Task<Void, Never>?
    private let releaseGraceMs = 150

    /// Whether the monitors are installed. NSEvent global monitors silently deliver
    /// nothing without Accessibility permission, so installation alone isn't proof of
    /// life — the event log is the ground truth.
    private(set) var isInstalled = false

    @discardableResult
    func start() -> Bool {
        stop()

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        // The global monitor excludes our own windows (Settings, for instance);
        // the local one covers those.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }

        isInstalled = globalMonitor != nil
        EventLog.log("hotkey: monitors installed=\(isInstalled) key=\(choice.rawValue)")
        return isInstalled
    }

    func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        releaseTask?.cancel()
        releaseTask = nil
        isDown = false
        isInstalled = false
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            guard event.keyCode == choice.keyCode else { return }
            let down = (event.modifierFlags.rawValue & choice.deviceFlagBits) != 0
            EventLog.log("hotkey: \(choice.rawValue) \(down ? "DOWN" : "UP") flags=0x\(String(event.modifierFlags.rawValue, radix: 16))")

            if down {
                // A re-press inside the grace window is the tail of a micro-flap:
                // swallow it and let the ongoing dictation continue.
                if let pending = releaseTask {
                    pending.cancel()
                    releaseTask = nil
                    EventLog.log("hotkey: phantom release swallowed")
                    return
                }
                guard !isDown else { return }
                isDown = true
                onPress?()
            } else {
                guard isDown, releaseTask == nil else { return }
                releaseTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(self?.releaseGraceMs ?? 150))
                    guard !Task.isCancelled, let self else { return }
                    self.releaseTask = nil
                    self.isDown = false
                    self.onRelease?()
                }
            }

        case .keyDown:
            guard isCapturing, event.keyCode == UInt16(kVK_Escape) else { return }
            EventLog.log("hotkey: escape — cancelling")
            onCancel?()

        default:
            break
        }
    }
}
