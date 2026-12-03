import AppKit
import SwiftUI

@main
struct MinutesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("Minutes", id: "main") {
            ContentView()
                .environment(model)
        }
        .defaultSize(width: 1040, height: 700)
        .commands { MinutesCommands(model: model) }

        Settings {
            SettingsView()
                .environment(model)
        }

        MenuBarExtra {
            MenuBarPanel()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            UpdateChecker.shared.start()
        }
    }

    /// Files dropped on the Dock icon, or opened with Open With > Minutes.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            AppModel.shared.importAudio(urls)
            AppModel.shared.openMainWindow()
        }
    }

    /// Pause rather than lose a recording in progress. It can be resumed or
    /// finished the next time Minutes opens.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            AppModel.shared.pauseRecording()
        }
        return .terminateNow
    }
}

struct MinutesCommands: Commands {
    let model: AppModel

    private var recordTitle: String {
        if model.isRecording { return "Pause Recording" }
        if model.pausedRecording != nil { return "Resume Recording" }
        return "Start Recording"
    }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                Task { await UpdateChecker.shared.checkNow() }
            }
        }

        CommandGroup(replacing: .newItem) {
            Button(recordTitle) { model.recordOrPause() }
                .keyboardShortcut("r", modifiers: .command)

            Button("Finish Recording") { model.finishSession() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!model.hasSession)

            Button(model.microphoneMuted ? "Unmute Microphone" : "Mute Microphone") {
                model.toggleMicrophoneMute()
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            .disabled(!model.isRecording)

            Button("New Recording") { Task { await model.startNewRecording() } }
                .keyboardShortcut("n", modifiers: .command)

            Divider()

            Button("Upload Recording…") { model.chooseRecordingsToUpload() }
                .keyboardShortcut("o", modifiers: .command)
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy Transcript") {
                if let id = model.selection { model.copyTranscript(id, includeTimestamps: false) }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(model.selectedRecording?.hasTranscript != true)

            Button("Copy Transcript with Timestamps") {
                if let id = model.selection { model.copyTranscript(id, includeTimestamps: true) }
            }
            .disabled(model.selectedRecording?.hasTranscript != true)

            Button("Open in \(model.aiDestination.name)") {
                if let id = model.selection { model.openInAI(id) }
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(model.selectedRecording?.hasTranscript != true)
        }
    }
}
