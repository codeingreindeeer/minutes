import AppKit
import AVFoundation
import Observation
import UniformTypeIdentifiers

struct AppAlert: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var settingsURL: URL?
}

/// Everything the window, the menu bar item and the floating control share:
/// the recordings, the recording in progress, and the
/// detect-transcribe-punctuate-name pipeline.
///
/// A recording is made of parts. Pausing ends a part and keeps the recording
/// open; resuming starts the next part, also after Minutes has quit and been
/// opened again. Finishing transcribes all the parts as one recording.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    let store = RecordingStore()
    var selection: UUID?
    var alert: AppAlert?

    private(set) var languages: [LanguageOption] = []
    private(set) var preferredLanguages: [LanguageOption] = []
    /// What Automatic chooses between.
    private(set) var automaticCandidates: [String] = []
    var otherLanguages: [LanguageOption] { languages.filter { !preferredLanguages.contains($0) } }

    /// The recording that is capturing audio right now.
    private(set) var activeRecordingID: UUID?
    /// When the current part started.
    private(set) var partStartedAt: Date?
    private(set) var capturingSystemAudio = false
    /// The microphone records silence while the recording carries on, for
    /// example to keep a side conversation out of the transcript. Every part
    /// starts unmuted.
    private(set) var microphoneMuted = false
    /// What a recording is doing right now, e.g. "Adding punctuation… 40 %".
    private(set) var statusText: [UUID: String] = [:]
    /// Ticks every second while recording, for the clock in the menu bar.
    private(set) var clock = Date()

    private var storedLanguage: String
    private var storedRecordSystemAudio: Bool
    private var storedShowFloatingControl: Bool
    private var storedClaudeCommand: String
    private var storedAIDestination: AIDestination

    @ObservationIgnored private var microphone: MicrophoneRecorder?
    @ObservationIgnored private var systemAudio: SystemAudioRecorder?
    @ObservationIgnored private var processingChain: Task<Void, Never>?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored var openWindowAction: (() -> Void)?

    /// Transcription language for new recordings, or `Languages.automatic`.
    var languageIdentifier: String {
        get { storedLanguage }
        set {
            storedLanguage = newValue
            UserDefaults.standard.set(newValue, forKey: "language")
        }
    }

    /// Also record Zoom, Teams, Meet and every other app's sound.
    var recordSystemAudio: Bool {
        get { storedRecordSystemAudio }
        set {
            storedRecordSystemAudio = newValue
            UserDefaults.standard.set(newValue, forKey: "recordSystemAudio")
        }
    }

    /// The small always-on-top control while a recording is open.
    var showFloatingControl: Bool {
        get { storedShowFloatingControl }
        set {
            storedShowFloatingControl = newValue
            UserDefaults.standard.set(newValue, forKey: "showFloatingControl")
            sessionDidChange()
        }
    }

    /// Typed into Claude before the transcript, e.g. a skill's slash command.
    /// Only used for Claude.
    var claudeCommand: String {
        get { storedClaudeCommand }
        set {
            storedClaudeCommand = newValue
            UserDefaults.standard.set(newValue, forKey: "claudeCommand")
        }
    }

    /// The AI "Open in …" uses; the last one chosen.
    var aiDestination: AIDestination {
        get { storedAIDestination }
        set {
            storedAIDestination = newValue
            UserDefaults.standard.set(newValue.rawValue, forKey: "aiDestination")
        }
    }

    var isRecording: Bool { activeRecordingID != nil }
    /// The most recent paused recording.
    var pausedRecording: Recording? { store.recordings.first { $0.status == .paused } }
    /// The recording the record, pause and finish controls act on.
    var sessionRecording: Recording? { activeRecordingID.flatMap { store.recording($0) } ?? pausedRecording }
    var hasSession: Bool { sessionRecording != nil }

    var microphoneLevel: Float { microphone?.level.value ?? 0 }
    var systemAudioLevel: Float { systemAudio?.level.value ?? 0 }
    var selectedRecording: Recording? { selection.flatMap { store.recording($0) } }

    private init() {
        storedLanguage = UserDefaults.standard.string(forKey: "language") ?? Languages.defaultIdentifier
        storedRecordSystemAudio = UserDefaults.standard.object(forKey: "recordSystemAudio") as? Bool ?? true
        storedShowFloatingControl = UserDefaults.standard.object(forKey: "showFloatingControl") as? Bool ?? true
        storedClaudeCommand = UserDefaults.standard.string(forKey: "claudeCommand") ?? AIHandoff.defaultClaudeCommand
        storedAIDestination = UserDefaults.standard.string(forKey: "aiDestination")
            .flatMap(AIDestination.init(rawValue:)) ?? .claude
        selection = store.recordings.first?.id
        resumeUnfinishedWork()
        Task {
            await loadLanguages()
            // After launch, so the floating control isn't made before the app is.
            sessionDidChange()
        }
    }

    private func loadLanguages() async {
        let all = await Languages.available()
        languages = all
        preferredLanguages = Languages.preferred(in: all)
        automaticCandidates = await Languages.automaticCandidates()
    }

    func languageName(_ identifier: String) -> String {
        if identifier == Languages.automatic { return "Automatic" }
        return languages.first { $0.id == identifier }?.name ?? Languages.displayName(identifier)
    }

    /// Length of the open recording at `date`, counting only time recorded.
    func elapsed(at date: Date) -> TimeInterval {
        guard let recording = sessionRecording else { return 0 }
        if recording.id == activeRecordingID, let partStartedAt {
            return recording.duration + date.timeIntervalSince(partStartedAt)
        }
        return recording.duration
    }

    // MARK: - Record, pause, resume, finish

    /// ⌘R: start, pause or resume, whichever fits.
    func recordOrPause() {
        if isRecording {
            pauseRecording()
        } else if let paused = pausedRecording {
            Task { await resumeRecording(paused.id) }
        } else {
            Task { await startNewRecording() }
        }
    }

    /// Finishes whatever is open and starts a fresh recording.
    func startNewRecording() async {
        if let open = sessionRecording { finishRecording(open.id) }
        let id = UUID()
        let now = Date()
        store.save(Recording(
            id: id, createdAt: now, title: Self.placeholderTitle(for: now),
            localeIdentifier: languageIdentifier, status: .paused))
        if await beginPart(of: id) {
            selection = id
        } else {
            store.discardEmpty(id)
        }
        sessionDidChange()
    }

    /// Mutes or unmutes the microphone while recording. The clock and the
    /// other apps' sound keep going.
    func toggleMicrophoneMute() {
        guard let microphone else { return }
        microphoneMuted.toggle()
        microphone.isMuted = microphoneMuted
    }

    func pauseRecording() {
        guard let id = endPart() else { return }
        store.update(id) { $0.status = .paused }
        sessionDidChange()
    }

    func resumeRecording(_ id: UUID) async {
        guard !isRecording, store.recording(id)?.status == .paused else { return }
        selection = id
        _ = await beginPart(of: id)
        sessionDidChange()
    }

    /// Stops for good and transcribes every part.
    func finishRecording(_ id: UUID) {
        if id == activeRecordingID { _ = endPart() }
        guard let recording = store.recording(id), recording.isSession else { return }
        if recording.tracks.isEmpty {
            store.discardEmpty(id)
        } else {
            store.update(id) { $0.localeIdentifier = languageIdentifier }
            process(id)
        }
        sessionDidChange()
    }

    func finishSession() {
        if let open = sessionRecording { finishRecording(open.id) }
    }

    /// Starts recording the next part into `id`. Returns false if nothing
    /// could be recorded.
    private func beginPart(of id: UUID) async -> Bool {
        guard await microphoneAccessGranted(), let recording = store.recording(id) else { return false }
        let part = recording.tracks.filter { $0.kind == .microphone }.count + 1
        let suffix = part == 1 ? "" : "-\(part)"
        let folder = store.folder(for: id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let micName = "microphone\(suffix).m4a"
        let mic = MicrophoneRecorder()
        do {
            try mic.start(writingTo: folder.appendingPathComponent(micName))
        } catch {
            alert = AppAlert(title: "Couldn't start recording", message: error.localizedDescription)
            return false
        }
        var tracks = [AudioTrack(kind: .microphone, fileName: micName, offset: recording.duration)]

        var system: SystemAudioRecorder?
        if recordSystemAudio {
            let systemName = "system\(suffix).m4a"
            let recorder = SystemAudioRecorder()
            do {
                try recorder.start(writingTo: folder.appendingPathComponent(systemName))
                system = recorder
                tracks.append(AudioTrack(kind: .system, fileName: systemName, offset: recording.duration))
            } catch {
                alert = AppAlert(
                    title: "Recording the microphone only",
                    message: "Minutes couldn't record sound from other apps. \(error.localizedDescription)")
            }
        }

        microphone = mic
        systemAudio = system
        capturingSystemAudio = system != nil
        microphoneMuted = false
        activeRecordingID = id
        partStartedAt = Date()
        store.update(id) {
            $0.tracks += tracks
            $0.status = .recording
        }
        return true
    }

    /// Stops capturing and adds the part's length to the recording.
    private func endPart() -> UUID? {
        guard let id = activeRecordingID else { return nil }
        microphone?.stop()
        systemAudio?.stop()
        if let systemAudio {
            let heardNothing = systemAudio.stats.heardNothing
            store.update(id) {
                if heardNothing {
                    $0.captureNote = $0.captureNote ?? Self.noSystemAudioNote
                } else {
                    $0.captureNote = nil
                }
            }
        }
        let length = Date().timeIntervalSince(partStartedAt ?? Date())
        microphone = nil
        systemAudio = nil
        capturingSystemAudio = false
        microphoneMuted = false
        activeRecordingID = nil
        partStartedAt = nil
        store.update(id) { $0.duration += length }
        return id
    }

    /// Keeps the menu bar clock and the floating control in step with the
    /// recording state.
    private func sessionDidChange() {
        if isRecording, ticker == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.clock = Date() }
            }
            RunLoop.main.add(timer, forMode: .common)
            ticker = timer
        } else if !isRecording {
            ticker?.invalidate()
            ticker = nil
        }
        clock = Date()
        FloatingControlPanel.shared.setVisible(hasSession && showFloatingControl, model: self)
        // An update found while recording is asked about once it stops.
        if !isRecording { UpdateChecker.shared.showPendingIfIdle() }
    }

    private func microphoneAccessGranted() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .audio) { return true }
        default:
            break
        }
        alert = AppAlert(
            title: "Minutes can't use the microphone",
            message: "Turn on Minutes in System Settings, under Privacy & Security, Microphone.",
            settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"))
        openMainWindow()
        return false
    }

    static let noSystemAudioNote = "No sound from other apps was recorded. If a call was playing, "
        + "turn on Minutes in System Settings, under Privacy & Security, Screen & System Audio Recording."
    static let systemAudioSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")

    static func placeholderTitle(for date: Date) -> String {
        "Recording " + date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }

    func openMainWindow() {
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindowAction?()
        }
    }

    // MARK: - Upload

    func chooseRecordingsToUpload() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Upload"
        panel.message = "Choose recordings to transcribe. Audio files and videos, such as Zoom recordings, work."
        NSApp.activate()
        if panel.runModal() == .OK {
            importAudio(panel.urls)
            openMainWindow()
        }
    }

    func importAudio(_ urls: [URL]) {
        var last: UUID?
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }

            let id = UUID()
            let folder = store.folder(for: id)
            let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension.lowercased()
            let fileName = "imported.\(ext)"
            let copy = folder.appendingPathComponent(fileName)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: copy)
            } catch {
                alert = AppAlert(title: "Couldn't upload \(url.lastPathComponent)", message: error.localizedDescription)
                continue
            }
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            store.save(Recording(
                id: id, createdAt: created, title: url.deletingPathExtension().lastPathComponent,
                localeIdentifier: languageIdentifier, tracks: [AudioTrack(kind: .imported, fileName: fileName)],
                status: .transcribing))
            statusText[id] = "Waiting…"
            last = id
            Task {
                await prepareUpload(id, file: copy)
                process(id)
            }
        }
        if let last { selection = last }
    }

    /// Videos and some audio formats can't be read directly; their sound is
    /// saved as .m4a first.
    private func prepareUpload(_ id: UUID, file: URL) async {
        var audio = file
        if (try? AVAudioFile(forReading: file)) == nil {
            statusText[id] = "Extracting the sound…"
            let output = file.deletingLastPathComponent().appendingPathComponent("imported-audio.m4a")
            if let session = AVAssetExportSession(asset: AVURLAsset(url: file), presetName: AVAssetExportPresetAppleM4A) {
                do {
                    try await session.export(to: output, as: .m4a)
                    try? FileManager.default.removeItem(at: file)
                    audio = output
                    store.update(id) { $0.tracks = [AudioTrack(kind: .imported, fileName: output.lastPathComponent)] }
                } catch {
                    NSLog("Minutes: couldn't extract the sound from \(file.lastPathComponent): \(error)")
                }
            }
        }
        let duration = (try? await AVURLAsset(url: audio).load(.duration).seconds) ?? 0
        store.update(id) { $0.duration = duration.isFinite ? duration : 0 }
    }

    // MARK: - Transcribe and name

    /// Queues a recording for transcription. One recording is processed at a
    /// time, in the order they were queued.
    func process(_ id: UUID) {
        store.update(id) {
            $0.status = .transcribing
            $0.errorMessage = nil
        }
        statusText[id] = statusText[id] ?? "Waiting…"
        let previous = processingChain
        processingChain = Task {
            await previous?.value
            await run(id)
        }
    }

    func transcribeAgain(_ id: UUID, languageIdentifier language: String) {
        store.update(id) {
            $0.localeIdentifier = language
            $0.languageDetected = nil
        }
        process(id)
    }

    private func run(_ id: UUID) async {
        guard let recording = store.recording(id) else { return }
        let tracks = recording.tracks.map {
            TrackFile(kind: $0.kind, url: store.audioURL($0, of: id), offset: $0.start)
        }
        let report: @Sendable (String) -> Void = { [weak self] text in
            Task { @MainActor in self?.statusText[id] = text }
        }
        defer { statusText[id] = nil }

        do {
            let language = await RecordingProcessor.resolveLanguage(
                recording.localeIdentifier, tracks: tracks, onStatus: report)
            store.update(id) {
                $0.localeIdentifier = language.identifier
                if language.detected { $0.languageDetected = true }
            }

            report("Transcribing…")
            var segments = try await RecordingProcessor.transcribe(
                tracks: tracks, localeIdentifier: language.identifier, onStatus: report)
            guard store.recording(id) != nil else { return }
            store.update(id) { $0.segments = segments }

            segments = await RecordingProcessor.punctuateIfNeeded(
                segments, localeIdentifier: language.identifier, onStatus: report)
            guard store.recording(id) != nil else { return }
            store.update(id) {
                $0.segments = segments
                $0.status = .naming
            }

            await name(id, replacingUserTitle: false)
            store.update(id) { $0.status = .ready }
        } catch {
            store.update(id) {
                $0.status = .failed
                $0.errorMessage = error.localizedDescription
            }
        }
    }

    func renameWithAppleIntelligence(_ id: UUID) {
        guard let recording = store.recording(id), recording.hasTranscript, !recording.isProcessing else { return }
        store.update(id) { $0.status = .naming }
        Task {
            await name(id, replacingUserTitle: true)
            store.update(id) { $0.status = .ready }
        }
    }

    private func name(_ id: UUID, replacingUserTitle: Bool) async {
        guard let recording = store.recording(id) else { return }
        guard replacingUserTitle || recording.titleSource != .user else { return }
        let transcript = recording.plainTranscript
        guard !transcript.isEmpty else { return }

        statusText[id] = "Naming with Apple Intelligence…"
        do {
            let title = try await TitleGenerator.suggestTitle(for: transcript, localeIdentifier: recording.localeIdentifier)
            // The user may have typed a title while this was running.
            guard replacingUserTitle || store.recording(id)?.titleSource != .user else { return }
            store.update(id) {
                $0.title = title
                $0.titleSource = .appleIntelligence
                $0.titleNote = nil
            }
        } catch {
            store.update(id) {
                $0.titleNote = "Apple Intelligence couldn't name this recording: \(error.localizedDescription)"
                if $0.titleSource == .placeholder, let fallback = TitleGenerator.firstWordsTitle(from: transcript) {
                    $0.title = fallback
                    $0.titleSource = .firstWords
                }
            }
        }
    }

    /// Picks up work that was going on when Minutes quit.
    private func resumeUnfinishedWork() {
        for recording in store.recordings.reversed() {
            switch recording.status {
            case .transcribing, .naming:
                process(recording.id)
            case .recording:
                // Minutes stopped without pausing (a crash or power cut). Keep
                // what was recorded as a paused recording.
                let lost = lastPartLength(recording)
                store.update(recording.id) {
                    $0.duration += lost
                    $0.status = .paused
                }
            case .paused, .ready, .failed:
                break
            }
        }
    }

    private func lastPartLength(_ recording: Recording) -> TimeInterval {
        guard let last = recording.tracks.filter({ $0.kind == .microphone }).max(by: { $0.start < $1.start }),
              let file = try? AVAudioFile(forReading: store.audioURL(last, of: recording.id))
        else { return 0 }
        return Double(file.length) / file.fileFormat.sampleRate
    }

    // MARK: - Editing

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, store.recording(id)?.title != trimmed else { return }
        store.update(id) {
            $0.title = trimmed
            $0.titleSource = .user
            $0.titleNote = nil
        }
    }

    func moveToTrash(_ id: UUID) {
        guard id != activeRecordingID else { return }
        let ids = store.recordings.map(\.id)
        let position = ids.firstIndex(of: id)
        do {
            try store.moveToTrash(id)
        } catch {
            alert = AppAlert(title: "Couldn't move the recording to the Trash", message: error.localizedDescription)
            return
        }
        if selection == id {
            let remaining = store.recordings
            if let position, !remaining.isEmpty {
                selection = remaining[min(position, remaining.count - 1)].id
            } else {
                selection = nil
            }
        }
        sessionDidChange()
    }

    func copyTranscript(_ id: UUID, includeTimestamps: Bool) {
        guard let recording = store.recording(id), recording.hasTranscript else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(recording.textForCopying(includeTimestamps: includeTimestamps), forType: .string)
    }

    /// Opens the transcript in an AI, typed into its message box when the
    /// service allows it, and always on the clipboard. Nothing is sent.
    func openInAI(_ id: UUID, _ destination: AIDestination? = nil) {
        guard let recording = store.recording(id), recording.hasTranscript else { return }
        let destination = destination ?? aiDestination
        aiDestination = destination
        let body = AIHandoff.body(for: recording, languageName: languageName(recording.localeIdentifier))
        if let notice = AIHandoff.open(body, in: destination, command: claudeCommand) {
            HandoffNotice.shared.show(notice)
        }
    }

    func showInFinder(_ id: UUID) {
        guard let recording = store.recording(id) else { return }
        let files = recording.tracks.map { store.audioURL($0, of: id) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        NSWorkspace.shared.activateFileViewerSelecting(files.isEmpty ? [store.folder(for: id)] : files)
    }
}
