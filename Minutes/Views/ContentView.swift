import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model

        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 230, ideal: 280, max: 420)
        } detail: {
            DetailView()
        }
        .navigationTitle("Minutes")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    model.chooseRecordingsToUpload()
                } label: {
                    Label("Upload Recording", systemImage: "square.and.arrow.down")
                }
                .help("Upload audio or video files to transcribe (⌘O)")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                LanguageMenu()
                RecordControls()
            }
        }
        .alert(
            model.alert?.title ?? "",
            isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }),
            presenting: model.alert
        ) { alert in
            if let url = alert.settingsURL {
                Button("Open System Settings") { NSWorkspace.shared.open(url) }
            }
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
        .dropDestination(for: URL.self) { urls, _ in
            let media = urls.filter { url in
                guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
                return type.conforms(to: .audio) || type.conforms(to: .movie)
            }
            model.importAudio(media)
            return !media.isEmpty
        }
        .onAppear { model.openWindowAction = { openWindow(id: "main") } }
        .frame(minWidth: 760, minHeight: 480)
    }
}

struct DetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let recording = model.selectedRecording {
            if recording.isSession {
                LiveRecordingView(recording: recording)
            } else {
                RecordingDetailView(recording: recording)
                    .id(recording.id)
            }
        } else {
            ContentUnavailableView {
                Label(model.store.recordings.isEmpty ? "No recordings yet" : "No recording selected",
                      systemImage: "waveform")
            } description: {
                Text("Record a meeting, or upload or drop an audio file to transcribe it.")
            } actions: {
                HStack {
                    Button("Start Recording") { model.recordOrPause() }
                        .disabled(model.hasSession)
                    Button("Upload Recording…") { model.chooseRecordingsToUpload() }
                }
            }
        }
    }
}

/// Record when nothing is open; Pause and Finish while recording; Resume and
/// Finish while paused.
struct RecordControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.isRecording {
            Button {
                model.pauseRecording()
            } label: {
                Label("Pause", systemImage: "pause.fill")
                    .labelStyle(.titleAndIcon)
            }
            .help("Pause (⌘R). Resume whenever you like, also after quitting.")

            Button {
                model.finishSession()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "stop.fill").foregroundStyle(.red)
                    ElapsedText()
                }
            }
            .help("Finish and transcribe (⇧⌘R)")
        } else if model.pausedRecording != nil {
            Button {
                model.recordOrPause()
            } label: {
                Label {
                    Text("Resume")
                } icon: {
                    Image(systemName: "record.circle.fill").foregroundStyle(.red)
                }
                .labelStyle(.titleAndIcon)
            }
            .help("Keep recording into the paused recording (⌘R)")

            Button {
                model.finishSession()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "stop.fill")
                    ElapsedText()
                }
            }
            .help("Finish and transcribe (⇧⌘R)")
        } else {
            Button {
                model.recordOrPause()
            } label: {
                Label {
                    Text("Record")
                } icon: {
                    Image(systemName: "record.circle.fill").foregroundStyle(.red)
                }
                .labelStyle(.titleAndIcon)
            }
            .help("Start recording (⌘R)")
        }
    }
}

struct ElapsedText: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(Recording.clock(model.elapsed(at: context.date)))
                .monospacedDigit()
        }
    }
}

struct LanguageMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        Menu {
            Picker("Language", selection: $model.languageIdentifier) {
                Text("Automatic").tag(Languages.automatic)
                Divider()
                ForEach(model.preferredLanguages) { language in
                    Text(language.name).tag(language.id)
                }
            }
            .pickerStyle(.inline)

            Menu("Other Languages") {
                Picker("Other Languages", selection: $model.languageIdentifier) {
                    ForEach(model.otherLanguages) { language in
                        Text(language.name).tag(language.id)
                    }
                }
                .pickerStyle(.inline)
            }

            Divider()

            Toggle("Record Sound from Other Apps", isOn: $model.recordSystemAudio)
                .disabled(model.isRecording)
        } label: {
            Label(model.languageName(model.languageIdentifier), systemImage: "globe")
                .labelStyle(.titleAndIcon)
        }
        .help("Transcription language, and whether to record Zoom, Teams, Meet and other apps")
    }
}
