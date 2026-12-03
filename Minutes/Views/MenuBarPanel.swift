import SwiftUI

/// The menu bar icon and what opens under it.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 4) {
            if model.isRecording {
                Image(systemName: "record.circle.fill")
                Text(Recording.clock(model.elapsed(at: model.clock)))
                    .monospacedDigit()
                if model.microphoneMuted {
                    Image(systemName: "mic.slash.fill")
                }
            } else if model.hasSession {
                Image(systemName: "pause.circle.fill")
            } else {
                Image(systemName: "waveform")
            }
        }
        .onAppear {
            // Lets the floating control reopen the main window after it was closed.
            model.openWindowAction = { openWindow(id: "main") }
        }
    }
}

struct MenuBarPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 14) {
            if model.hasSession {
                HStack(spacing: 8) {
                    if model.isRecording {
                        Circle().fill(.red).frame(width: 9, height: 9)
                        Text("Recording").font(.headline)
                    } else {
                        Image(systemName: "pause.fill").foregroundStyle(.secondary)
                        Text("Paused").font(.headline)
                    }
                    Spacer()
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(Recording.clock(model.elapsed(at: context.date)))
                            .font(.title3)
                            .monospacedDigit()
                    }
                }
                if let title = model.sessionRecording?.title {
                    Text(title)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack {
                    Button {
                        model.recordOrPause()
                    } label: {
                        Label(model.isRecording ? "Pause" : "Resume",
                              systemImage: model.isRecording ? "pause.fill" : "record.circle")
                            .frame(maxWidth: .infinity)
                    }
                    Button {
                        model.toggleMicrophoneMute()
                    } label: {
                        Label(model.microphoneMuted ? "Unmute" : "Mute",
                              systemImage: model.microphoneMuted ? "mic.slash.fill" : "mic.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(!model.isRecording)
                    .help(model.microphoneMuted
                          ? "Unmute the microphone (⇧⌘M)"
                          : "Mute the microphone and keep recording other apps (⇧⌘M)")
                    Button {
                        model.finishSession()
                    } label: {
                        Label("Finish", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .help("Stop and transcribe")
                }
                .controlSize(.large)
                Button("Finish and Start a New Recording") {
                    Task { await model.startNewRecording() }
                }
                .buttonStyle(.link)
            } else {
                Button {
                    model.recordOrPause()
                } label: {
                    Label("Start Recording", systemImage: "record.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }

            Divider()

            Picker("Language", selection: $model.languageIdentifier) {
                Text("Automatic").tag(Languages.automatic)
                ForEach(model.preferredLanguages) { Text($0.name).tag($0.id) }
                if let other = model.otherLanguages.first(where: { $0.id == model.languageIdentifier }) {
                    Text(other.name).tag(other.id)
                }
            }
            Toggle("Record sound from other apps", isOn: $model.recordSystemAudio)
                .disabled(model.isRecording)
            Toggle("Floating control while recording", isOn: $model.showFloatingControl)

            Divider()

            HStack {
                Button("Open Minutes") { model.openMainWindow() }
                Button("Upload…") { model.chooseRecordingsToUpload() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 310)
    }
}
