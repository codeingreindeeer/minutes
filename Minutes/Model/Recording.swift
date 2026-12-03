import Foundation

/// Who said something. Only known when both the microphone and the sound from
/// other apps were recorded and both produced text.
enum Speaker: String, Codable, Hashable, Sendable {
    case me
    case others
    case unknown

    var label: String {
        switch self {
        case .me: "Me"
        case .others: "Others"
        case .unknown: ""
        }
    }
}

struct TranscriptSegment: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var start: TimeInterval
    var end: TimeInterval
    var speaker: Speaker
    var text: String
}

struct AudioTrack: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case microphone
        case system
        case imported
    }

    var kind: Kind
    var fileName: String
    /// Where this file starts in the recording, in seconds. A recording that
    /// was paused and resumed has one file per part.
    var offset: TimeInterval?

    var start: TimeInterval { offset ?? 0 }
}

enum RecordingStatus: String, Codable, Sendable {
    case recording
    /// Stopped for now; can be resumed later, also after Minutes has quit.
    case paused
    case transcribing
    case naming
    case ready
    case failed
}

enum TitleSource: String, Codable, Sendable {
    /// Date-based name given when the recording starts.
    case placeholder
    case appleIntelligence
    /// First words of the transcript, used when Apple Intelligence can't name it.
    case firstWords
    /// Typed by the user. Never replaced automatically.
    case user
}

struct Recording: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var createdAt: Date
    var duration: TimeInterval
    var title: String
    var titleSource: TitleSource
    /// BCP-47 identifier of the transcription language, e.g. "nb-NO".
    var localeIdentifier: String
    var tracks: [AudioTrack]
    var segments: [TranscriptSegment]
    var status: RecordingStatus
    var errorMessage: String?
    /// Why Apple Intelligence didn't name the recording, if it didn't.
    var titleNote: String?
    /// The language was found automatically rather than chosen.
    var languageDetected: Bool?
    /// Set when sound from other apps was switched on but none arrived.
    var captureNote: String?

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        duration: TimeInterval = 0,
        title: String,
        titleSource: TitleSource = .placeholder,
        localeIdentifier: String,
        tracks: [AudioTrack] = [],
        segments: [TranscriptSegment] = [],
        status: RecordingStatus = .recording,
        errorMessage: String? = nil,
        titleNote: String? = nil,
        languageDetected: Bool? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.duration = duration
        self.title = title
        self.titleSource = titleSource
        self.localeIdentifier = localeIdentifier
        self.tracks = tracks
        self.segments = segments
        self.status = status
        self.errorMessage = errorMessage
        self.titleNote = titleNote
        self.languageDetected = languageDetected
    }

    var isProcessing: Bool { status == .transcribing || status == .naming }
    var isSession: Bool { status == .recording || status == .paused }
    var hasTranscript: Bool { !segments.isEmpty }
}

// MARK: - Transcript text

struct TranscriptParagraph: Identifiable, Hashable, Sendable {
    var id: Int
    var start: TimeInterval
    var speaker: Speaker
    var text: String
}

extension Recording {
    /// True when the transcript can say who spoke.
    var showsSpeakers: Bool {
        segments.contains { $0.speaker == .me } && segments.contains { $0.speaker == .others }
    }

    var paragraphs: [TranscriptParagraph] { Self.paragraphs(from: segments) }

    /// Joins short phrases into readable paragraphs: a new paragraph starts when
    /// the speaker changes, after a pause, or when a paragraph gets long.
    static func paragraphs(from segments: [TranscriptSegment]) -> [TranscriptParagraph] {
        var result: [TranscriptParagraph] = []
        var current: (start: TimeInterval, end: TimeInterval, speaker: Speaker, text: String)?

        func flush() {
            guard let c = current else { return }
            result.append(TranscriptParagraph(id: result.count, start: c.start, speaker: c.speaker, text: c.text))
        }

        for segment in segments.sorted(by: { $0.start < $1.start }) {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if var c = current,
               c.speaker == segment.speaker,
               segment.start - c.end < 4,
               c.text.count + text.count < 700 {
                c.text += " " + text
                c.end = max(c.end, segment.end)
                current = c
            } else {
                flush()
                current = (segment.start, segment.end, segment.speaker, text)
            }
        }
        flush()
        return result
    }

    var plainTranscript: String { transcriptText(includeTimestamps: false) }

    func transcriptText(includeTimestamps: Bool) -> String {
        let speakers = showsSpeakers
        return paragraphs.map { paragraph in
            var line = ""
            if includeTimestamps { line += "[\(Self.clock(paragraph.start))] " }
            if speakers { line += "\(paragraph.speaker.label): " }
            return line + paragraph.text
        }
        .joined(separator: "\n\n")
    }

    /// What Copy Transcript puts on the clipboard: when it was recorded, then
    /// the transcript.
    func textForCopying(includeTimestamps: Bool) -> String {
        let date = createdAt.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute())
        return "Recorded \(date)\n\n" + transcriptText(includeTimestamps: includeTimestamps)
    }

    /// 05:07 or 1:05:07
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds : 0))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    /// 45 s, 12 min, 1 h 4 min
    static func shortDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }
}
