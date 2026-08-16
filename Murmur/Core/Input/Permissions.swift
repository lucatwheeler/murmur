import AppKit
import AVFoundation
import ApplicationServices

/// The three permissions Murmur needs, and honest reporting of which are missing.
enum Permissions {

    static var hasAccessibility: Bool {
        AXIsProcessTrusted()
    }

    /// Shows the system prompt. Returns the state at call time — macOS grants
    /// asynchronously, so callers should re-check rather than trust this.
    @discardableResult
    static func requestAccessibility() -> Bool {
        // The constant itself is a global `var` in the C header, which Swift 6 refuses to
        // touch from a concurrent context; its value is stable, so use it directly.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static var microphoneStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    static func openMicrophoneSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        NSWorkspace.shared.open(url)
    }
}

/// The app the user is typing into, used both for context-aware formatting and to
/// decide where the bar should appear.
enum FrontmostApp {
    static var name: String? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier
        else { return nil }
        return app.localizedName
    }

    static var bundleID: String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    /// A short description handed to the model so it can match register.
    /// Deliberately coarse — the model only needs a nudge, not a taxonomy.
    static var context: String? {
        guard let id = bundleID?.lowercased(), let name else { return nil }
        if id.contains("terminal") || id.contains("iterm") || id.contains("ghostty")
            || id.contains("warp") || id.contains("code") || id.contains("xcode")
            || id.contains("jetbrains") || id.contains("sublime") {
            return "\(name), a developer tool (keep it terse and technical, no prose formatting)"
        }
        if id.contains("mail") || id.contains("superhuman") || id.contains("spark") {
            return "\(name), an email client (write in complete, well-punctuated sentences)"
        }
        if id.contains("slack") || id.contains("discord") || id.contains("messages")
            || id.contains("whatsapp") || id.contains("telegram") {
            return "\(name), a chat app (keep it casual and short)"
        }
        if id.contains("notion") || id.contains("obsidian") || id.contains("bear")
            || id.contains("pages") || id.contains("word") || id.contains("scrivener") {
            return "\(name), a writing app (use paragraphs and full punctuation)"
        }
        return name
    }
}
