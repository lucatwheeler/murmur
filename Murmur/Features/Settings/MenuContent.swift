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

        Text("Hold \(controller.settings.hotkey.title) to dictate")

        Divider()

        Picker("Mode", selection: $controller.settings.mode) {
            ForEach(RefineMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }

        Divider()

        if let last = controller.history.items.first {
            Button("Copy Last Dictation") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(last.final, forType: .string)
            }
        }

        SettingsLink { Text("Settings…") }
            .keyboardShortcut(",", modifiers: .command)

        Divider()

        Button("Quit Murmur") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q", modifiers: .command)
    }
}
