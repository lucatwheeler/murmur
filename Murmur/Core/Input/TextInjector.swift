import AppKit
import ApplicationServices

/// Puts text into whatever app you were using.
///
/// Tries the accessibility API first, because it inserts text without touching your
/// clipboard. Many apps — notably anything Electron or web-based — don't implement it
/// properly, so there's a clipboard-and-paste fallback, which saves and restores whatever
/// you had copied.
enum TextInjector {

    enum Method {
        case accessibility
        case paste
    }

    /// When the previous dictation ended and this one begins mid-line, the takes run
    /// together ("now?It's"). Track our own insertions so the fallback heuristic knows
    /// a take just happened.
    private static var lastInsertion: Date?

    @discardableResult
    static func insert(_ text: String) -> Method {
        guard !text.isEmpty else { return .accessibility }

        var toInsert = text
        if needsLeadingSpace(before: text) {
            toInsert = " " + text
        }
        lastInsertion = Date()

        if insertViaAccessibility(toInsert) { return .accessibility }
        insertViaPaste(toInsert)
        return .paste
    }

    // MARK: - Spacing

    /// True when the character immediately before the caret would run into the new text.
    private static func needsLeadingSpace(before text: String) -> Bool {
        // Never pad text that opens with something that binds left anyway.
        guard let first = text.first, first.isLetter || first.isNumber else { return false }

        if let previous = characterBeforeCaret() {
            // Definitive answer: pad unless we're at a natural break already.
            return !(previous.isWhitespace || previous.isNewline || "([{\"'“‘/-—".contains(previous))
        }

        // The app wouldn't tell us (web views and Electron mostly). If we inserted
        // something in the last few minutes, odds are we're continuing the same line.
        if let last = lastInsertion, Date().timeIntervalSince(last) < 180 { return true }
        return false
    }

    /// Reads the single character before the insertion point via the accessibility API.
    /// Uses the parameterised range read, so a huge document costs nothing.
    private static func characterBeforeCaret() -> Character? {
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let element = focusedRef as! AXUIElement?
        else { return nil }

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeValue = rangeRef as! AXValue?
        else { return nil }

        var range = CFRange()
        guard AXValueGetValue(rangeValue, .cfRange, &range), range.location > 0 else { return nil }

        var before = CFRange(location: range.location - 1, length: 1)
        guard let param = AXValueCreate(.cfRange, &before) else { return nil }

        var charRef: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
                element, kAXStringForRangeParameterizedAttribute as CFString, param, &charRef) == .success,
              let s = charRef as? String
        else { return nil }
        return s.first
    }

    // MARK: - Accessibility

    private static func insertViaAccessibility(_ text: String) -> Bool {
        let system = AXUIElementCreateSystemWide()

        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused as! AXUIElement?
        else { return false }

        // Only attempt this on elements that actually behave like text fields; setting
        // selected text on anything else fails silently and eats the dictation.
        guard isTextElement(element), isSettable(element, kAXSelectedTextAttribute as CFString) else {
            return false
        }

        let result = AXUIElementSetAttributeValue(
            element, kAXSelectedTextAttribute as CFString, text as CFString
        )
        guard result == .success else { return false }

        // Verify: some apps report success without inserting anything.
        var check: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &check) == .success,
           let value = check as? String, !value.contains(text.trimmingCharacters(in: .whitespaces)) {
            // Only trust the failure signal for short insertions into short fields; long
            // documents may legitimately not contain the string verbatim after formatting.
            if value.count < 5000 && text.count < 200 { return false }
        }
        return true
    }

    private static func isTextElement(_ element: AXUIElement) -> Bool {
        var roleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success,
              let role = roleRef as? String
        else { return false }

        if role == kAXTextFieldRole || role == kAXTextAreaRole || role == kAXComboBoxRole {
            return true
        }
        // Web content and editors often report a generic role but still expose a text API.
        var selected: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selected) == .success
    }

    private static func isSettable(_ element: AXUIElement, _ attribute: CFString) -> Bool {
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(element, attribute, &settable) == .success else { return false }
        return settable.boolValue
    }

    // MARK: - Clipboard fallback

    private static func insertViaPaste(_ text: String) {
        let pasteboard = NSPasteboard.general

        // Snapshot everything, not just the string, so images and files survive.
        let saved = pasteboard.pasteboardItems?.compactMap { item -> [NSPasteboard.PasteboardType: Data] in
            var copy: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { copy[type] = data }
            }
            return copy
        }

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        pressCommandV()

        // Restore after the paste has had time to land. Too eager and the target app
        // reads the restored clipboard instead of our text.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            pasteboard.clearContents()
            guard let saved, !saved.isEmpty else { return }
            let items: [NSPasteboardItem] = saved.map { dict in
                let item = NSPasteboardItem()
                for (type, data) in dict { item.setData(data, forType: type) }
                return item
            }
            pasteboard.writeObjects(items)
        }
    }

    private static func pressCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        // Stop our synthetic ⌘V from being fed back into our own hotkey tap.
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents], state: .eventSuppressionStateSuppressionInterval
        )

        let vKey: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cgAnnotatedSessionEventTap)
        up?.post(tap: .cgAnnotatedSessionEventTap)
    }
}
