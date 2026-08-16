import SwiftUI
import AppKit

@main
struct MurmurApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() {
        // Handles --doctor / --selftest and exits before any UI is created.
        Doctor.runIfRequested()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuContent(controller: delegate.controller)
        } label: {
            Image(systemName: delegate.menuBarSymbol)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            SettingsView(controller: delegate.controller)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {

    let settings = AppSettings()
    let vocabulary = VocabularyStore()
    let history = HistoryStore()

    private(set) lazy var controller = DictationController(
        settings: settings, vocabulary: vocabulary, history: history
    )
    private lazy var bar = BarPanelController(controller: controller)

    @Published private(set) var menuBarSymbol = "mic"
    private var observation: NSKeyValueObservation?
    private var phaseWatcher: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.startListening()
        watchPhase()
        publishStatus()
        controller.announce("Hold \(settings.hotkey.title) to dictate · double-tap locks", for: 2.5)

        // Ask for microphone up front; Accessibility is prompted from the menu, since it
        // requires a trip to System Settings and a relaunch on first grant.
        Task { _ = await Permissions.requestMicrophone() }

        if !Permissions.hasAccessibility {
            Permissions.requestAccessibility()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.stopListening()
        phaseWatcher?.cancel()
    }

    /// Publishes the app's own permission state so `--doctor` reports the truth rather
    /// than what a terminal-launched process happens to see.
    private var statusWatcher: Task<Void, Never>?

    private func publishStatus() {
        statusWatcher = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                StatusFile.write(hotkeyTapInstalled: controller.isHotkeyActive,
                                 phase: controller.phase.name)
                // Permissions change while the app is running; keep it fresh.
                controller.refreshPermissionState()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Mirrors dictation state into the menu bar icon and shows/hides the floating bar.
    private func watchPhase() {
        phaseWatcher = Task { @MainActor [weak self] in
            var last: DictationController.Phase?
            while !Task.isCancelled {
                guard let self else { return }
                let phase = controller.phase
                if phase != last {
                    last = phase
                    switch phase {
                    case .idle:
                        menuBarSymbol = "mic"
                        bar.hide()
                    case .announce:
                        menuBarSymbol = "mic"
                        bar.show()
                    case .recording:
                        menuBarSymbol = "mic.fill"
                        bar.show()
                    case .thinking:
                        menuBarSymbol = "waveform"
                        bar.show()
                    case .inserted:
                        menuBarSymbol = "checkmark.circle"
                        bar.show()
                    case .failed:
                        menuBarSymbol = "exclamationmark.triangle"
                        bar.show()
                    }
                }
                if phase == .recording { bar.reposition() }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }
}
