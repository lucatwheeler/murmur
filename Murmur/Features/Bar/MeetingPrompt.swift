import AppKit
import SwiftUI

/// The per-meeting consent card: "Zoom just went live — want your side transcribed?"
///
/// Unlike the bar, this panel accepts clicks — but still without activating, so answering
/// it never steals focus from the meeting you're joining.
@MainActor
final class MeetingPromptController {

    private var panel: NSPanel?
    private let controller: DictationController

    init(controller: DictationController) {
        self.controller = controller
    }

    func show(name: String) {
        hide()

        let hosting = NSHostingView(rootView: MeetingPromptView(
            name: name,
            onAccept: { [weak self] in self?.controller.acceptMeetingPrompt(); self?.hide() },
            onDecline: { [weak self] in self?.controller.declineMeetingPrompt(); self?.hide() }
        ))

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.becomesKeyOnlyIfNeeded = true
        self.panel = panel

        let size = hosting.fittingSize
        panel.setContentSize(size)
        if let frame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: (frame.midX - size.width / 2).rounded(),
                                         y: (frame.minY + 150).rounded()))
        }
        panel.orderFrontRegardless()

        // Unanswered after a while means "not now".
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard let self, self.panel != nil else { return }
            self.controller.declineMeetingPrompt()
            self.hide()
        }
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct MeetingPromptView: View {
    let name: String
    var onAccept: () -> Void
    var onDecline: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.2.wave.2.fill")
                .font(.system(size: 15))
                .foregroundStyle(.white.opacity(0.8))

            VStack(alignment: .leading, spacing: 1) {
                Text("\(name) meeting started")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Transcribe your side to ~/Dictation/Meetings?")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.6))
            }

            Button(action: onAccept) {
                Text("Transcribe")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(.white.opacity(0.92)))
                    .foregroundStyle(.black)
            }
            .buttonStyle(.plain)

            Button(action: onDecline) {
                Text("Not now")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .foregroundStyle(.white.opacity(0.65))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.9))
                .overlay {
                    Capsule(style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        }
        .environment(\.colorScheme, .dark)
        .padding(12)
        .fixedSize()
    }
}
