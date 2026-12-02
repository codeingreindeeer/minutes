import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @State private var searchText = ""
    @State private var pendingTrash: Recording?

    private var visibleRecordings: [Recording] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return model.store.recordings }
        return model.store.recordings.filter { recording in
            recording.title.localizedStandardContains(query)
                || recording.segments.contains { $0.text.localizedStandardContains(query) }
        }
    }

    var body: some View {
        @Bindable var model = model

        List(selection: $model.selection) {
            ForEach(visibleRecordings) { recording in
                RecordingRow(recording: recording)
                    .tag(recording.id)
                    .contextMenu {
                        RecordingActions(recording: recording) { pendingTrash = recording }
                    }
            }
        }
        .searchable(text: $searchText, placement: .sidebar, prompt: "Search")
        .onDeleteCommand {
            if let recording = model.selectedRecording, recording.id != model.activeRecordingID {
                pendingTrash = recording
            }
        }
        .overlay {
            if model.store.recordings.isEmpty {
                Text("Your recordings will show up here.")
                    .foregroundStyle(.secondary)
                    .padding()
            } else if visibleRecordings.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .confirmationDialog(
            "Move “\(pendingTrash?.title ?? "")” to the Trash?",
            isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } }),
            presenting: pendingTrash
        ) { recording in
            Button("Move to Trash", role: .destructive) { model.moveToTrash(recording.id) }
        } message: { _ in
            Text("The audio and transcript go to the Trash, where you can put them back.")
        }
    }
}

struct RecordingRow: View {
    @Environment(AppModel.self) private var model
    let recording: Recording

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(recording.title)
                .lineLimit(2)
            HStack(spacing: 6) {
                switch recording.status {
                case .recording:
                    Image(systemName: "circle.fill")
                        .foregroundStyle(.red)
                        .imageScale(.small)
                    Text("Recording")
                case .paused:
                    Image(systemName: "pause.circle.fill")
                    Text("Paused")
                    Text(Recording.shortDuration(recording.duration))
                case .transcribing:
                    ProgressView().controlSize(.mini)
                    Text("Transcribing")
                case .naming:
                    ProgressView().controlSize(.mini)
                    Text("Naming")
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Couldn't transcribe")
                case .ready:
                    Text(recording.createdAt, format: .dateTime.day().month(.abbreviated).hour().minute())
                    Text(Recording.shortDuration(recording.duration))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }
}

/// The actions offered in the sidebar's context menu and the detail view's
/// More menu.
struct RecordingActions: View {
    @Environment(AppModel.self) private var model
    let recording: Recording
    let onTrash: () -> Void

    var body: some View {
        Button("Copy Transcript") { model.copyTranscript(recording.id, includeTimestamps: false) }
            .disabled(!recording.hasTranscript)
        Button("Copy Transcript with Timestamps") { model.copyTranscript(recording.id, includeTimestamps: true) }
            .disabled(!recording.hasTranscript)
        Menu("Open in") {
            ForEach(AIDestination.allCases) { destination in
                Button(destination.name) { model.openInAI(recording.id, destination) }
            }
        }
        .disabled(!recording.hasTranscript || recording.isProcessing)

        Divider()

        Button("Rename with Apple Intelligence") { model.renameWithAppleIntelligence(recording.id) }
            .disabled(!recording.hasTranscript || recording.isProcessing || TitleGenerator.unavailableReason != nil)

        Menu("Transcribe Again In") {
            Button("Automatic") { model.transcribeAgain(recording.id, languageIdentifier: Languages.automatic) }
            Divider()
            ForEach(model.preferredLanguages) { language in
                Button(language.name) { model.transcribeAgain(recording.id, languageIdentifier: language.id) }
            }
            Menu("Other Languages") {
                ForEach(model.otherLanguages) { language in
                    Button(language.name) { model.transcribeAgain(recording.id, languageIdentifier: language.id) }
                }
            }
        }
        .disabled(recording.isProcessing || recording.isSession)

        Divider()

        Button("Show in Finder") { model.showInFinder(recording.id) }
        Button("Move to Trash…", role: .destructive) { onTrash() }
            .disabled(recording.id == model.activeRecordingID)
    }
}
