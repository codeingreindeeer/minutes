import SwiftUI

/// A recording that is still open: recording now, or paused.
struct LiveRecordingView: View {
    @Environment(AppModel.self) private var model
    let recording: Recording

    private var isActive: Bool { recording.id == model.activeRecordingID }

    var body: some View {
        VStack(spacing: 28) {
            Spacer()

            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    if isActive {
                        Circle().fill(.red).frame(width: 10, height: 10)
                        Text("Recording").font(.headline)
                    } else {
                        Image(systemName: "pause.fill").foregroundStyle(.secondary)
                        Text("Paused").font(.headline)
                    }
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(Recording.clock(isActive ? model.elapsed(at: context.date) : recording.duration))
                        .font(.system(size: 56, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(isActive ? .primary : .secondary)
                }
                Text(recording.title)
                    .foregroundStyle(.secondary)
            }

            if isActive {
                // The levels live outside SwiftUI's observation, so redraw them
                // on a timer instead.
                TimelineView(.animation(minimumInterval: 1.0 / 15)) { _ in
                    VStack(alignment: .leading, spacing: 12) {
                        LevelRow(title: "Microphone", level: model.microphoneLevel, muted: model.microphoneMuted)
                        if model.capturingSystemAudio {
                            LevelRow(title: "Other apps", level: model.systemAudioLevel)
                        }
                    }
                }
                .frame(maxWidth: 380)
            } else {
                Text("Resume to keep recording into this recording, now or later. Finish to transcribe it.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }

            HStack(spacing: 12) {
                if isActive {
                    Button {
                        model.pauseRecording()
                    } label: {
                        Label("Pause", systemImage: "pause.fill")
                            .frame(minWidth: 120)
                    }

                    Button {
                        model.toggleMicrophoneMute()
                    } label: {
                        Label(model.microphoneMuted ? "Unmute" : "Mute",
                              systemImage: model.microphoneMuted ? "mic.slash.fill" : "mic.fill")
                            .frame(minWidth: 120)
                    }
                    .help(model.microphoneMuted
                          ? "Unmute the microphone (⇧⌘M)"
                          : "Mute the microphone. The recording and the sound from other apps carry on. (⇧⌘M)")
                } else {
                    Button {
                        Task { await model.resumeRecording(recording.id) }
                    } label: {
                        Label("Resume", systemImage: "record.circle")
                            .frame(minWidth: 120)
                    }
                    .disabled(model.isRecording)
                }

                Button {
                    model.finishRecording(recording.id)
                } label: {
                    Label("Finish and Transcribe", systemImage: "stop.fill")
                        .frame(minWidth: 170)
                }
                .buttonStyle(.borderedProminent)
                .tint(isActive ? .red : .accentColor)
            }
            .controlSize(.large)

            Text(model.languageIdentifier == Languages.automatic
                 ? "The language is detected when you finish."
                 : "Transcribed in \(model.languageName(model.languageIdentifier)) when you finish.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct LevelRow: View {
    let title: String
    let level: Float
    var muted = false

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
            if muted {
                Label("Muted", systemImage: "mic.slash.fill")
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(.quaternary)
                        RoundedRectangle(cornerRadius: 3)
                            .fill(.green)
                            .frame(width: geometry.size.width * CGFloat(level))
                    }
                }
                .frame(height: 6)
            }
        }
        .font(.callout)
        .frame(height: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) level")
        .accessibilityValue(muted ? "Muted" : "\(Int(level * 100)) percent")
    }
}
