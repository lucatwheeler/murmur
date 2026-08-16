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

    func show() {
        if panel == nil { build() }
        reposition()
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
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
    /// displays without ever covering the caret.
    func reposition() {
        guard let panel, let hosting = panel.contentView else { return }

        let size = hosting.fittingSize
        panel.setContentSize(size)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }

        let x = frame.midX - size.width / 2
        let y = frame.minY + 96
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }
}

/// Bridges the observable controller into the panel and keeps the panel sized to content.
private struct BarHost: View {
    @Bindable var controller: DictationController

    var body: some View {
        BarView(
            phase: controller.phase,
            level: controller.level,
            preview: controller.livePreview,
            mode: controller.settings.mode
        )
        .padding(10)   // room for the shadow, which would otherwise clip
    }
}
