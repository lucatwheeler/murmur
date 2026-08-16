import AppKit
import SwiftUI

/// Hosts the bar in a floating panel that never steals focus.
///
/// Focus is the whole game here: if the panel activates, the text field you were typing
/// into loses focus and the dictation lands nowhere. Hence a non-activating panel that
/// ignores mouse events entirely.
@MainActor
final class BarPanelController {

    private var panel: NSPanel?
    private let controller: DictationController

    init(controller: DictationController) {
        self.controller = controller
    }

    private var hideTask: Task<Void, Never>?

    func show() {
        hideTask?.cancel()
        hideTask = nil
        if panel == nil { build() }
        guard let panel else { return }
        reposition()
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    /// Fades out after a short grace period instead of vanishing instantly. The grace
    /// matters as much as the fade: a rapid state flap (phantom key release, cancelled
    /// dictation) would otherwise blink the bar in and out.
    func hide() {
        guard hideTask == nil else { return }
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let panel = self?.panel else { return }
            // The async overload resumes when the fade finishes.
            await NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                panel.animator().alphaValue = 0
            }
            guard !Task.isCancelled else {
                panel.alphaValue = 1
                return
            }
            panel.orderOut(nil)
            panel.alphaValue = 1
            self?.hideTask = nil
        }
    }

    private func build() {
        let hosting = NSHostingView(rootView: BarHost(controller: controller))
        hosting.translatesAutoresizingMaskIntoConstraints = false

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 56),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false                      // the SwiftUI capsule draws its own
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        // Never let the panel become key; that would pull focus from the target app.
        panel.becomesKeyOnlyIfNeeded = true

        self.panel = panel
    }

    /// Sits above the Dock on the screen the pointer is on, so it follows you across
    /// displays without ever covering the caret. Only moves the panel when something
    /// actually changed — calling this on a timer must not make the bar tremble.
    func reposition() {
        guard let panel, let hosting = panel.contentView else { return }

        let size = hosting.fittingSize
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }

        let origin = NSPoint(x: (frame.midX - size.width / 2).rounded(),
                             y: (frame.minY + 96).rounded())
        let target = NSRect(origin: origin, size: size)
        if abs(panel.frame.width - size.width) > 1 || abs(panel.frame.height - size.height) > 1
            || abs(panel.frame.origin.x - origin.x) > 1 || abs(panel.frame.origin.y - origin.y) > 1 {
            panel.setFrame(target, display: true)
        }
    }
}

/// Bridges the observable controller into the panel and keeps the panel sized to content.
private struct BarHost: View {
    @Bindable var controller: DictationController

    var body: some View {
        BarView(
            phase: controller.phase,
            level: controller.level,
            isLatched: controller.isLatched,
            recordingStarted: controller.recordingStarted,
            meetingName: controller.meetingSession.isRunning ? controller.meetingSession.appName : nil
        )
        .padding(10)   // room for the shadow, which would otherwise clip
    }
}
