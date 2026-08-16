import SwiftUI
import Speech

struct SettingsView: View {
    @Bindable var controller: DictationController

    var body: some View {
        TabView {
            GeneralSettings(controller: controller)
                .tabItem { Label("General", systemImage: "gearshape") }
            VocabularySettings(controller: controller)
                .tabItem { Label("Vocabulary", systemImage: "character.book.closed") }
            HistorySettings(controller: controller)
                .tabItem { Label("History", systemImage: "clock") }
        }
        .frame(width: 560, height: 460)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Bindable var controller: DictationController
    @State private var installedLocales: [String] = []

    private var modelStatus: (ok: Bool, message: String?) { LLMRefiner.availability }

    var body: some View {
        Form {
            Section {
                Picker("Hold to dictate", selection: $controller.settings.hotkey) {
                    ForEach(HotkeyChoice.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: controller.settings.hotkey) { controller.updateHotkey() }

                if let conflict = controller.settings.hotkey.systemConflict {
                    Label(conflict, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Open Keyboard Settings…") {
                        NSWorkspace.shared.open(
                            URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!
                        )
                    }
                    .controlSize(.small)
                }

                Picker("Language", selection: $controller.settings.localeIdentifier) {
                    ForEach(installedLocales, id: \.self) { id in
                        Text(Locale.current.localizedString(forIdentifier: id) ?? id).tag(id)
                    }
                }
            }

            Section("Cleanup") {
                Picker("Mode", selection: $controller.settings.mode) {
                    ForEach(RefineMode.allCases) { mode in
                        VStack(alignment: .leading) {
                            Text(mode.title)
                            Text(mode.subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)

                if !modelStatus.ok, let message = modelStatus.message {
                    Label(message, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("Match the tone of the app I'm typing into",
                       isOn: $controller.settings.appAwareFormatting)
            }

            Section("Behaviour") {
                Toggle("Learn new words when I correct them",
                       isOn: $controller.settings.learnFromCorrections)
                Toggle("Play sounds", isOn: $controller.settings.soundEnabled)
                Toggle("Keep a local history of dictations",
                       isOn: $controller.settings.keepHistory)
                Toggle("Ask to transcribe my side of meetings (Zoom, Teams…)",
                       isOn: $controller.settings.offerMeetingTranscription)
            }

            Section("Permissions") {
                LabeledContent("Accessibility") {
                    if Permissions.hasAccessibility {
                        Label("Granted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Grant…") {
                            Permissions.requestAccessibility()
                            Permissions.openAccessibilitySettings()
                        }
                    }
                }
                LabeledContent("Microphone") {
                    if Permissions.microphoneStatus == .authorized {
                        Label("Granted", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Open Settings…") { Permissions.openMicrophoneSettings() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task { await loadLocales() }
    }

    /// Loaded asynchronously — `installedLocales` reaches into the speech asset store.
    private func loadLocales() async {
        let installed = await SpeechTranscriber.installedLocales.map { $0.identifier }
        let current = controller.settings.localeIdentifier
        installedLocales = installed.contains(current) ? installed : [current] + installed
    }
}

// MARK: - Vocabulary

private struct VocabularySettings: View {
    @Bindable var controller: DictationController
    @State private var newTerm = ""
    @State private var isSeeding = false
    @State private var seedSummary: String?

    private var vocabulary: VocabularyStore { controller.vocabulary }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Words Murmur should always get right. Corrections you make are added here automatically.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack {
                TextField("Add a word or phrase", text: $newTerm)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add).disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                Button(isSeeding ? "Scanning…" : "Scan a Folder…", action: seed)
                    .disabled(isSeeding)
            }

            if let seedSummary {
                Text(seedSummary).font(.caption).foregroundStyle(.secondary)
            }

            Table(vocabulary.terms.sorted { $0.weight > $1.weight }) {
                TableColumn("Term") { term in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(term.term)
                        if !term.aliases.isEmpty {
                            Text("heard as: " + term.aliases.joined(separator: ", "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                TableColumn("Source") { term in
                    Text(term.origin.rawValue.capitalized)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .width(70)
                TableColumn("Uses") { term in
                    Text("\(term.weight)").font(.caption).foregroundStyle(.secondary)
                }
                .width(40)
                TableColumn("") { term in
                    Button {
                        vocabulary.remove(term.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
                .width(30)
            }
        }
        .padding()
    }

    private func add() {
        let value = newTerm.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        vocabulary.add(value, origin: .manual)
        newTerm = ""
    }

    private func seed() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        picker.prompt = "Scan"
        picker.message = "Pick a folder of your own code or writing. Murmur will learn the names you use."
        guard picker.runModal() == .OK, let url = picker.url else { return }

        isSeeding = true
        seedSummary = nil
        Task.detached(priority: .userInitiated) {
            let scanned = VocabularySeeder.scan(root: url)
            await MainActor.run {
                let found = VocabularySeeder.filterToUnusual(scanned)
                vocabulary.addMany(found.map(\.term), origin: .seeded)
                seedSummary = found.isEmpty
                    ? "Nothing new found in \(url.lastPathComponent)."
                    : "Added \(found.count) terms from \(url.lastPathComponent)."
                isSeeding = false
            }
        }
    }
}

// MARK: - History

private struct HistorySettings: View {
    @Bindable var controller: DictationController
    @State private var editing: Dictation?
    @State private var editedText = ""

    private var history: HistoryStore { controller.history }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Recent dictations. Fix one and Murmur learns the word.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear", role: .destructive) { history.clear() }
                    .disabled(history.items.isEmpty)
            }

            if history.items.isEmpty {
                ContentUnavailableView("No dictations yet",
                                       systemImage: "waveform",
                                       description: Text("Hold \(controller.settings.hotkey.title) and say something."))
                    .frame(maxHeight: .infinity)
            } else {
                List(history.items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.final).font(.body)

                        if item.raw != item.final {
                            Text(item.raw)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            Text(item.date, style: .time)
                            if let app = item.appName { Text("· \(app)") }
                            Text("· \(item.mode.title)")
                            if item.guardTripped != nil {
                                Label("kept verbatim", systemImage: "shield")
                                    .foregroundStyle(.orange)
                            }
                            Spacer()
                            Button("Correct…") {
                                editing = item
                                editedText = item.final
                            }
                            .buttonStyle(.link)
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .padding()
        .sheet(item: $editing) { item in
            CorrectionSheet(original: item.final, text: $editedText) {
                applyCorrection(from: item)
            }
        }
    }

    private func applyCorrection(from item: Dictation) {
        let lessons = CorrectionLearner.lessons(inserted: item.final, corrected: editedText)
        if controller.settings.learnFromCorrections {
            for lesson in lessons {
                CorrectionLearner.apply(lesson, to: controller.vocabulary)
            }
        }
        editing = nil
    }
}

private struct CorrectionSheet: View {
    let original: String
    @Binding var text: String
    var onSave: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Fix what Murmur heard")
                .font(.headline)
            Text("Change only the words that were wrong. Murmur will remember how you said them.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextEditor(text: $text)
                .font(.body)
                .frame(height: 120)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save & Learn") { onSave(); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(text == original)
            }
        }
        .padding()
        .frame(width: 440)
    }
}
