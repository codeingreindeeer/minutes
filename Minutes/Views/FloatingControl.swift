import AppKit
import SwiftUI

/// A small control that floats above every window, on every desktop and over
/// full-screen meetings, while a recording is open. Drag it anywhere; it
/// remembers where. Turn it off in Settings or from the menu bar.
@MainActor
final class FloatingControlPanel {
    static let shared = FloatingControlPanel()
    private var panel: NSPanel?

    func setVisible(_ visible: Bool, model: AppModel) {
        if visible {
            if panel == nil { panel = makePanel(model: model) }
            panel?.orderFrontRegardless()
        } else {
            panel?.orderOut(nil)
        }
    }

    private func makePanel(model: AppModel) -> NSPanel {
        let content = FirstMouseHostingView(rootView: FloatingControlView().environment(model))
        let size = content.fittingSize
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.contentView = content
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true

        let name = "FloatingRecordingControl"
        if !panel.setFrameUsingName(name), let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - size.width - 24, y: screen.maxY - size.height - 24))
        }
        panel.setFrameAutosaveName(name)
        return panel
    }
}

/// Lets a click on the floating control work straight away, without first
/// making its window active.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct FloatingControlView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if model.isRecording {
                    Circle().fill(.red).frame(width: 9, height: 9)
                } else {
                    Image(systemName: "pause.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 12)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(Recording.clock(model.elapsed(at: context.date)))
                    .font(.system(size: 15, weight: .medium))
                    .monospacedDigit()
            }
            .help(model.isRecording ? "Recording" : "Paused")

            Spacer(minLength: 0)

            Button {
                model.recordOrPause()
            } label: {
                Image(systemName: model.isRecording ? "pause.fill" : "record.circle")
                    .foregroundStyle(model.isRecording ? Color.primary : Color.red)
                    .frame(width: 22, height: 22)
            }
            .help(model.isRecording ? "Pause" : "Resume")
            .accessibilityLabel(model.isRecording ? "Pause" : "Resume")

            Button {
                model.finishSession()
            } label: {
                Image(systemName: "stop.fill")
                    .frame(width: 22, height: 22)
            }
            .help("Finish and transcribe")
            .accessibilityLabel("Finish and transcribe")

            Button {
                model.openMainWindow()
            } label: {
                Image(systemName: "macwindow")
                    .frame(width: 22, height: 22)
            }
            .help("Open Minutes")
            .accessibilityLabel("Open Minutes")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .frame(width: 228, height: 42)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }
}
