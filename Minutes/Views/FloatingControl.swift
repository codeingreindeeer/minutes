import AppKit
import SwiftUI

/// A small control that floats above every window, on every desktop and over
/// full-screen meetings, while a recording is open. Drag it anywhere, also to
/// another display; it remembers where. Turn it off in Settings or from the
/// menu bar.
@MainActor
final class FloatingControlPanel {
    static let shared = FloatingControlPanel()
    private var panel: NSPanel?
    private var screensObserver: NSObjectProtocol?
    /// The mouse and the panel's origin when the current drag started.
    private var dragStart: (mouse: NSPoint, origin: NSPoint)?

    private static let frameName = "FloatingRecordingControl"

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
        // The SwiftUI view moves the panel itself (see `drag`): AppKit's
        // move-by-background doesn't reach through the hosting view.
        panel.isMovableByWindowBackground = false

        if panel.setFrameUsingName(Self.frameName) {
            // The saved frame may be from a smaller control.
            panel.setContentSize(size)
            panel.setFrameOrigin(Self.keptOnScreen(panel.frame, screen: Self.screen(showing: panel.frame)))
        } else if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - size.width - 24, y: screen.maxY - size.height - 24))
        }
        panel.setFrameAutosaveName(Self.frameName)

        // A display was unplugged or rearranged: bring the control back.
        screensObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let panel = self?.panel else { return }
                panel.setFrameOrigin(Self.keptOnScreen(panel.frame, screen: Self.screen(showing: panel.frame)))
            }
        }
        return panel
    }

    /// Follows the mouse while the control is dragged. `translation` is how
    /// far the drag has gone so far in the view's coordinates (y down); it
    /// only matters for the first call, to place the start where the mouse
    /// went down.
    func drag(translation: CGSize) {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        if dragStart == nil {
            dragStart = (NSPoint(x: mouse.x - translation.width, y: mouse.y + translation.height),
                         panel.frame.origin)
        }
        guard let start = dragStart else { return }
        var frame = panel.frame
        frame.origin = NSPoint(x: start.origin.x + mouse.x - start.mouse.x,
                               y: start.origin.y + mouse.y - start.mouse.y)
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? panel.screen
        panel.setFrameOrigin(Self.keptOnScreen(frame, screen: screen))
    }

    func endDrag() {
        dragStart = nil
        panel?.saveFrame(usingName: Self.frameName)
    }

    /// The display that shows most of `frame`, or the main one if none does.
    /// (A panel that isn't on screen yet has no `screen` of its own.)
    private static func screen(showing frame: NSRect) -> NSScreen? {
        let area = { (screen: NSScreen) -> CGFloat in
            let overlap = screen.frame.intersection(frame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        return NSScreen.screens.filter { area($0) > 0 }.max { area($0) < area($1) } ?? NSScreen.main
    }

    /// Anywhere on the display, including over the Dock, but entirely on it
    /// and below the menu bar, which would cover it.
    private static func keptOnScreen(_ frame: NSRect, screen: NSScreen?) -> NSPoint {
        guard let screen else { return frame.origin }
        let bounds = screen.frame
        let top = screen.visibleFrame.maxY
        return NSPoint(
            x: min(max(frame.minX, bounds.minX), bounds.maxX - frame.width),
            y: min(max(frame.minY, bounds.minY), top - frame.height))
    }
}

/// Lets a click on the floating control work straight away, without first
/// making its window active.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct FloatingControlView: View {
    @Environment(AppModel.self) private var model
    /// Resets when a drag ends or is cancelled.
    @GestureState private var isDragging = false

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
                model.toggleMicrophoneMute()
            } label: {
                Image(systemName: model.microphoneMuted ? "mic.slash.fill" : "mic.fill")
                    .foregroundStyle(model.microphoneMuted ? Color.red : Color.primary)
                    .frame(width: 22, height: 22)
            }
            .disabled(!model.isRecording)
            .help(model.microphoneMuted ? "Unmute microphone" : "Mute microphone")
            .accessibilityLabel(model.microphoneMuted ? "Unmute microphone" : "Mute microphone")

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
        .frame(width: 272, height: 42)
        // Drag from anywhere but the buttons, gaps included.
        .contentShape(.rect(cornerRadius: 12))
        .gesture(
            DragGesture(minimumDistance: 2)
                .updating($isDragging) { _, dragging, _ in dragging = true }
                .onChanged { FloatingControlPanel.shared.drag(translation: $0.translation) }
        )
        .onChange(of: isDragging) { _, dragging in
            if !dragging { FloatingControlPanel.shared.endDrag() }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }
}
