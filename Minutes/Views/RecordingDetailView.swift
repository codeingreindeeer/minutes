import SwiftUI

struct RecordingDetailView: View {
    @Environment(AppModel.self) private var model
    let recording: Recording

    @State private var titleDraft = ""
    @State private var player = PlaybackController()
    @State private var pendingTrash = false
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if player.isReady {
                Divider()
                PlayerBar(player: player)
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Menu {
                    ForEach(AIDestination.allCases) { destination in
                        Button("Open in \(destination.name)") { model.openInAI(recording.id, destination) }
                    }
                } label: {
                    Label("Open in \(model.aiDestination.name)", systemImage: "arrow.up.forward.app")
                        .labelStyle(.titleAndIcon)
                } primaryAction: {
                    model.openInAI(recording.id)
                }
                .disabled(!recording.hasTranscript || recording.isProcessing)
                .help("Put the transcript into \(model.aiDestination.name). Click the arrow to choose another AI (⇧⌘L).")

                Button {
                    model.copyTranscript(recording.id, includeTimestamps: false)
                } label: {
                    Label("Copy Transcript", systemImage: "doc.on.doc")
                }
                .disabled(!recording.hasTranscript)
                .help("Copy the whole transcript (⇧⌘C)")

                Menu {
                    RecordingActions(recording: recording) { pendingTrash = true }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .help("More actions")
            }
        }
        .task(id: recording.id) {
            titleDraft = recording.title
            await player.load(recording.tracks.map { (model.store.audioURL($0, of: recording.id), $0.start) })
        }
        .onChange(of: recording.title) { _, newTitle in
            if !titleFocused { titleDraft = newTitle }
        }
        .onChange(of: titleFocused) { _, focused in
            if !focused { commitTitle() }
        }
        .onDisappear { player.unload() }
        .confirmationDialog("Move “\(recording.title)” to the Trash?", isPresented: $pendingTrash) {
            Button("Move to Trash", role: .destructive) { model.moveToTrash(recording.id) }
        } message: {
            Text("The audio and transcript go to the Trash, where you can put them back.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Title", text: $titleDraft)
                .textFieldStyle(.plain)
                .font(.title2.weight(.semibold))
                .focused($titleFocused)
                .onSubmit { commitTitle() }

            HStack(spacing: 14) {
                Text(recording.createdAt, format: .dateTime.weekday(.wide).day().month(.wide).year().hour().minute())
                Text(Recording.shortDuration(recording.duration))
                Text(languageLine)
                if recording.titleSource == .appleIntelligence {
                    Text("Named by Apple Intelligence")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            if let note = recording.titleNote {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let note = recording.captureNote {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(note)
                    if let url = AppModel.systemAudioSettingsURL {
                        Button("Open System Settings") { NSWorkspace.shared.open(url) }
                            .buttonStyle(.link)
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private var content: some View {
        switch recording.status {
        case .transcribing, .naming, .recording, .paused:
            if recording.hasTranscript {
                VStack(spacing: 0) {
                    progressLine
                    Divider()
                    transcript
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(model.statusText[recording.id] ?? "Transcribing…")
                        .foregroundStyle(.secondary)
                }
            }

        case .failed:
            ContentUnavailableView {
                Label("Couldn't transcribe this recording", systemImage: "exclamationmark.triangle")
            } description: {
                Text(recording.errorMessage ?? "Something went wrong.")
            } actions: {
                Button("Try Again") { model.process(recording.id) }
            }

        case .ready:
            if recording.hasTranscript {
                transcript
            } else {
                ContentUnavailableView {
                    Label("No speech found", systemImage: "waveform.slash")
                } description: {
                    Text("Nothing could be transcribed in \(model.languageName(recording.localeIdentifier)). If the meeting was in another language, choose Transcribe Again In from the More menu.")
                }
            }
        }
    }

    private var progressLine: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(model.statusText[recording.id] ?? "Working…")
                .foregroundStyle(.secondary)
            Spacer()
        }
        .font(.callout)
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }

    private var transcript: some View {
        TranscriptTextView(recording: recording) { time in
            player.seek(to: time, play: true)
        }
    }

    private var languageLine: String {
        if recording.localeIdentifier == Languages.automatic { return "Detecting the language" }
        let name = model.languageName(recording.localeIdentifier)
        return recording.languageDetected == true ? "\(name), detected" : name
    }

    private func commitTitle() {
        model.rename(recording.id, to: titleDraft)
        if titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            titleDraft = recording.title
        }
    }
}

struct PlayerBar: View {
    @Bindable var player: PlaybackController

    var body: some View {
        HStack(spacing: 12) {
            Button {
                player.togglePlayback()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.borderless)
            .help(player.isPlaying ? "Pause" : "Play")

            Text(Recording.clock(player.currentTime))
                .monospacedDigit()
                .foregroundStyle(.secondary)

            Slider(
                value: Binding(get: { player.currentTime }, set: { player.currentTime = $0 }),
                in: 0...max(player.duration, 1)
            ) { editing in
                player.isScrubbing = editing
                if !editing { player.seek(to: player.currentTime) }
            }
            .controlSize(.small)

            Text(Recording.clock(player.duration))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}
