import Foundation

/// One audio file of a recording, placed on the recording's timeline.
struct TrackFile: Sendable {
    var kind: AudioTrack.Kind
    var url: URL
    var offset: TimeInterval
}

/// Turns a recording's audio files into one transcript.
enum RecordingProcessor {
    /// Resolves "Automatic" to a concrete language by listening to the audio.
    static func resolveLanguage(
        _ identifier: String,
        tracks: [TrackFile],
        onStatus: @escaping @Sendable (String) -> Void
    ) async -> (identifier: String, detected: Bool) {
        guard identifier == Languages.automatic else { return (identifier, false) }
        let candidates = await Languages.automaticCandidates()
        onStatus("Detecting the language…")
        if let found = await LanguageDetector.detect(tracks: tracks, candidates: candidates, onStatus: onStatus) {
            return (found, true)
        }
        return (candidates.first ?? "en-US", false)
    }

    static func transcribe(
        tracks: [TrackFile],
        localeIdentifier: String,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws -> [TranscriptSegment] {
        let transcriber = Transcriber(localeIdentifier: localeIdentifier)
        var microphone: [TranscribedPhrase] = []
        var system: [TranscribedPhrase] = []
        var firstError: Error?
        var succeeded = 0
        let present = tracks.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        let twoSided = present.contains { $0.kind == .system }

        // One after the other on purpose. Two at the same time took 40 % less
        // time but changed a word or two in 20 minutes of speech ("price"
        // became "prize").
        for (index, track) in present.enumerated() {
            // Punctuation and naming come next. Loading their model meanwhile
            // doesn't change what the recogniser hears.
            let onNearEnd = index == present.count - 1 ? { @Sendable in TitleGenerator.loadModel() } : nil
            do {
                switch track.kind {
                case .microphone, .imported:
                    onStatus(twoSided ? "Transcribing your microphone…" : "Transcribing…")
                    microphone += try await transcriber.transcribe(
                        fileAt: track.url, offset: track.offset, farField: true,
                        onStatus: onStatus, onNearEnd: onNearEnd)
                case .system:
                    onStatus("Transcribing the other side…")
                    system += try await transcriber.transcribe(
                        fileAt: track.url, offset: track.offset, farField: false,
                        onStatus: onStatus, onNearEnd: onNearEnd)
                }
                succeeded += 1
            } catch {
                // An unsupported language fails every track the same way.
                if error is TranscriptionError { throw error }
                NSLog("Minutes: couldn't transcribe \(track.url.lastPathComponent): \(error)")
                firstError = firstError ?? error
            }
        }

        if succeeded == 0, let firstError { throw firstError }
        return TranscriptMerger.merge(microphone: microphone, system: system)
    }

    /// Adds punctuation when the transcriber didn't (Norwegian, for one).
    static func punctuateIfNeeded(
        _ segments: [TranscriptSegment],
        localeIdentifier: String,
        onStatus: @escaping @Sendable (String) -> Void
    ) async -> [TranscriptSegment] {
        guard Punctuator.needsPunctuation(segments), TitleGenerator.unavailableReason == nil else { return segments }
        onStatus("Adding punctuation…")
        return await Punctuator.punctuate(segments, localeIdentifier: localeIdentifier) { progress in
            onStatus("Adding punctuation… \(Int(progress * 100)) %")
        }
    }
}
