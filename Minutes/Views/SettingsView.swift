import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    private var automaticDescription: String {
        let names = model.automaticCandidates.map { model.languageName($0) }
        guard !names.isEmpty else { return "" }
        let list = names.count > 1
            ? names.dropLast().joined(separator: ", ") + " and " + names.last!
            : names[0]
        return "Automatic chooses between \(list), the languages in System Settings, General, Language & Region."
    }

    var body: some View {
        @Bindable var model = model
        @Bindable var updates = UpdateChecker.shared

        Form {
            Section {
                Picker("Transcription language", selection: $model.languageIdentifier) {
                    Text("Automatic").tag(Languages.automatic)
                    Section("Your languages") {
                        ForEach(model.preferredLanguages) { Text($0.name).tag($0.id) }
                    }
                    Section("All languages") {
                        ForEach(model.otherLanguages) { Text($0.name).tag($0.id) }
                    }
                }
            } footer: {
                Text(automaticDescription)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Record sound from other apps", isOn: $model.recordSystemAudio)
                    .disabled(model.isRecording)
                Toggle("Show a floating control while recording", isOn: $model.showFloatingControl)
            }

            Section {
                Picker("Open transcripts in", selection: $model.aiDestination) {
                    ForEach(AIDestination.allCases) { Text($0.name).tag($0) }
                }
                TextField("Claude command", text: $model.claudeCommand, prompt: Text("None"))
            } footer: {
                Text("The transcript is typed into the AI's message box when it fits, and is always on the clipboard. Nothing is sent until you press Return. The command is typed in before the transcript, in Claude only.")
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Apple Intelligence") {
                    Text(TitleGenerator.unavailableReason ?? "Names recordings and adds punctuation")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Recordings") {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.store.rootURL])
                    }
                }
            }

            Section {
                Toggle("Check for updates automatically", isOn: $updates.checksAutomatically)
                LabeledContent("Version \(updates.currentVersion)") {
                    Button("Check Now") {
                        Task { await updates.checkNow() }
                    }
                }
            } footer: {
                Text("Once a day Minutes asks GitHub whether there is a newer version, and asks you before downloading anything.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }
}
