// Command-line check of Minutes's transcription and naming, using the app's
// own source files. Build and run with scripts/check.sh.
//
//   minutes-check --locale auto --mic speech.aiff [--system other-side.aiff]
//
// A file can be given a start time in the recording, as for a recording that
// was paused and resumed: --mic part2.aiff@30

import Foundation

@main
struct MinutesCheck {
    static func main() async {
        var locale = Languages.defaultIdentifier
        var tracks: [TrackFile] = []
        var arguments = Array(CommandLine.arguments.dropFirst())

        func track(_ kind: AudioTrack.Kind, _ value: String) -> TrackFile {
            let parts = value.split(separator: "@", maxSplits: 1).map(String.init)
            return TrackFile(
                kind: kind, url: URL(fileURLWithPath: parts[0]),
                offset: parts.count > 1 ? TimeInterval(parts[1]) ?? 0 : 0)
        }

        while !arguments.isEmpty {
            let flag = arguments.removeFirst()
            guard let value = arguments.first else { break }
            arguments.removeFirst()
            switch flag {
            case "--locale": locale = value
            case "--mic": tracks.append(track(.microphone, value))
            case "--system": tracks.append(track(.system, value))
            default: print("unknown flag \(flag)"); exit(2)
            }
        }
        guard !tracks.isEmpty else {
            print("usage: minutes-check --locale auto|nb-NO|en-GB --mic file[@offset] [--system file[@offset]]")
            exit(2)
        }

        let status: @Sendable (String) -> Void = { print("status: \($0)") }
        do {
            let started = Date()
            let language = await RecordingProcessor.resolveLanguage(locale, tracks: tracks, onStatus: status)
            print("--- language: \(language.identifier)\(language.detected ? " (detected in \(String(format: "%.1f", Date().timeIntervalSince(started))) s)" : "")")

            let raw = try await RecordingProcessor.transcribe(
                tracks: tracks, localeIdentifier: language.identifier, onStatus: status)
            let segments = await RecordingProcessor.punctuateIfNeeded(
                raw, localeIdentifier: language.identifier, onStatus: status)
            let recording = Recording(
                title: "", localeIdentifier: language.identifier, segments: segments, status: .ready)
            print("--- transcript: \(segments.count) phrases, \(String(format: "%.1f", Date().timeIntervalSince(started))) s in all")
            for segment in segments {
                print(String(format: "  %6.2f-%6.2f %-7@ %@", segment.start, segment.end, segment.speaker.rawValue, segment.text))
            }
            print("--- as copied:")
            print(recording.transcriptText(includeTimestamps: true))

            if let reason = TitleGenerator.unavailableReason {
                print("--- Apple Intelligence unavailable: \(reason)")
                print("--- fallback title: \(TitleGenerator.firstWordsTitle(from: recording.plainTranscript) ?? "-")")
            } else {
                let titleStart = Date()
                let title = try await TitleGenerator.suggestTitle(
                    for: recording.plainTranscript, localeIdentifier: language.identifier)
                print("--- title (\(String(format: "%.1f", Date().timeIntervalSince(titleStart))) s): \(title)")
            }
        } catch {
            print("error: \(error.localizedDescription) [\(error)]")
            exit(1)
        }
    }
}
