import SwiftUI

/// The menu bar dropdown: state at a glance, mode switching, and the way into Settings.
struct MenuContent: View {
    @Bindable var controller: DictationController

    var body: some View {
        if controller.needsAccessibility {
            Button("Grant Accessibility Access…") {
                Permissions.requestAccessibility()
                Permissions.openAccessibilitySettings()
            }
            Text("Murmur can't type without it.")
            Divider()
        }

        if let notice = controller.notice {
            Text(notice)
            Divider()
        }

        Text("Hold \(controller.settings.hotkey.title) to dictate · double-tap to lock")

        if controller.meetingSession.isRunning {
            Divider()
            Button("Stop Transcribing \(controller.meetingSession.appName)") {
                controller.stopMeeting()
            }
        }

        Divider()

        Picker("Mode", selection: $controller.settings.mode) {
            ForEach(RefineMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }

        Divider()

        if !controller.history.items.isEmpty {
            Menu("Recent — click to copy") {
                ForEach(controller.history.items.prefix(10)) { item in
                    Button(String(item.final.prefix(48)) + (item.final.count > 48 ? "…" : "")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.final, forType: .string)
                    }
                }
            }
            Button("Open Transcript Archive") {
                NSWorkspace.shared.open(TranscriptArchive.directory)
            }
        }

        SettingsLink { Text("Settings…") }
            .keyboardShortcut(",", modifiers: .command)

        Divider()

        Button("Quit Murmur") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q", modifiers: .command)
    }
}
