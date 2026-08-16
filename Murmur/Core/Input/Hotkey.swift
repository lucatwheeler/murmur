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
    var deviceFlag: CGEventFlags {
        switch self {
        case .rightOption:  return CGEventFlags(rawValue: 0x000040)   // NX_DEVICERALTKEYMASK
        case .leftOption:   return CGEventFlags(rawValue: 0x000020)   // NX_DEVICELALTKEYMASK
        case .rightCommand: return CGEventFlags(rawValue: 0x000010)   // NX_DEVICERCMDKEYMASK
        case .fn:           return .maskSecondaryFn
        }
    }

    /// The physical key that generates the modifier change.
    ///
    /// Matching on the flag alone is not enough: macOS sets the fn flag on arrow keys and
    /// function keys too, so a plain Down-arrow would look exactly like "fn pressed" and
    /// start a dictation. Pairing the flag with the originating keycode fixes that.
    var keyCode: Int64 {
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
            return "Set “Press 🌐 to” to “Do Nothing” in System Settings → Keyboard, then "
                 + "log out and back in — running system processes keep the old binding "
                 + "alive and will steal the held key until then."
        default:
            return nil
        }
    }
}

/// Global push-to-talk listener.
///
/// Uses a passive event tap so the modifier still does its normal job — holding right ⌥
/// to dictate doesn't stop ⌥ working as a modifier elsewhere. Escape is watched only while
/// recording, so it can cancel a dictation without swallowing Escape the rest of the time.
final class HotkeyManager {

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onCancel: (() -> Void)?

    var choice: HotkeyChoice = .rightOption
    /// True while a dictation is in flight; enables the Escape watcher.
    var isCapturing = false

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var isDown = false

    /// Pending debounced release. macOS sometimes reports a modifier as briefly released
    /// while it is still physically held — the Globe/fn key is notorious for this when the
    /// system has (or recently had) its own binding on it. A release only counts if no
    /// re-press arrives within the grace window, so a micro-flap can't end the dictation.
    private var releaseTask: Task<Void, Never>?
    private let releaseGraceMs = 180

    func start() -> Bool {
        stop()

        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)

        // `listenOnly` keeps us out of the way of every other app's key handling.
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(refcon).takeUnretainedValue()
                // The run loop source is installed on the main run loop below, so this
                // callback is always delivered on the main thread.
                MainActor.assumeIsolated { manager.handle(type: type, event: event) }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }

        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        self.runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
        releaseTask?.cancel()
        releaseTask = nil
        isDown = false
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS disables slow taps; re-arm rather than silently dying.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }

        case .flagsChanged:
            // Only react to the physical key we're bound to. Without the keycode check,
            // any key that merely *carries* the flag (arrows carry fn) would trigger.
            guard event.getIntegerValueField(.keyboardEventKeycode) == choice.keyCode else { return }
            let down = event.flags.contains(choice.deviceFlag)

            if down {
                // A re-press inside the grace window is the tail of a micro-flap:
                // swallow it and let the ongoing dictation continue uninterrupted.
                if let pending = releaseTask {
                    pending.cancel()
                    releaseTask = nil
                    return
                }
                guard !isDown else { return }
                isDown = true
                onPress?()
            } else {
                guard isDown, releaseTask == nil else { return }
                releaseTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(self?.releaseGraceMs ?? 180))
                    guard !Task.isCancelled, let self else { return }
                    self.releaseTask = nil
                    self.isDown = false
                    self.onRelease?()
                }
            }

        case .keyDown:
            guard isCapturing,
                  event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape)
            else { return }
            onCancel?()

        default:
            break
        }
    }
}
