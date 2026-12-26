import AVFoundation
import Speech

/// A piece of recognised speech with its place in the recording.
struct TranscribedPhrase: Sendable, Hashable {
    var start: TimeInterval
    var end: TimeInterval
    var text: String
}

enum TranscriptionError: LocalizedError {
    case unsupportedLanguage(String)

    var errorDescription: String? {
        switch self {
        case let .unsupportedLanguage(identifier):
            "This Mac can't transcribe \(Languages.displayName(identifier))."
        }
    }
}

/// Transcribes audio files on this Mac with Apple's Speech framework.
/// Nothing leaves the computer.
struct Transcriber: Sendable {
    enum Engine: Sendable {
        /// SpeechTranscriber: Apple's long-form model (English, German, French…).
        case speech
        /// DictationTranscriber: covers the languages above plus Norwegian,
        /// Danish, Swedish and others.
        case dictation
    }

    /// How well a short sample was understood in this language.
    struct Sample: Sendable {
        var text: String
        var words: Int
        /// 0-1, averaged over the recognised characters.
        var confidence: Double
        var characters: Int
    }

    var localeIdentifier: String

    static func resolve(_ identifier: String) async -> (Locale, Engine)? {
        let locale = Locale(identifier: identifier)
        if let match = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            return (match, .speech)
        }
        if let match = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            return (match, .dictation)
        }
        return nil
    }

    /// - Parameters:
    ///   - offset: where the file starts in the recording, added to every time.
    ///   - farField: the speaker is some distance from the microphone, as in a
    ///     meeting room.
    ///   - onNearEnd: called once when a few seconds of work are left, unless
    ///     nothing is said near the end.
    func transcribe(
        fileAt url: URL,
        offset: TimeInterval = 0,
        farField: Bool,
        onStatus: @escaping @Sendable (String) -> Void,
        onNearEnd: (@Sendable () -> Void)? = nil
    ) async throws -> [TranscribedPhrase] {
        try await recognise(url, farField: farField, confidence: false, onStatus: onStatus, onNearEnd: onNearEnd)
            .compactMap { TranscribedPhrase($0, offset: offset) }
    }

    /// Transcribes a short sample and reports how confident the recogniser
    /// was. Used to find which language a recording is in.
    func sample(fileAt url: URL, onStatus: @escaping @Sendable (String) -> Void) async throws -> Sample {
        let results = try await recognise(url, farField: false, confidence: true, onStatus: onStatus)
        var weighted = 0.0
        var characters = 0
        for result in results {
            for run in result.text.runs {
                guard let confidence = run.transcriptionConfidence else { continue }
                let count = result.text[run.range].characters.count
                weighted += confidence * Double(count)
                characters += count
            }
        }
        let text = results.map { String($0.text.characters) }.joined(separator: " ")
        return Sample(
            text: text,
            words: text.split(whereSeparator: \.isWhitespace).count,
            confidence: characters > 0 ? weighted / Double(characters) : 0,
            characters: characters)
    }

    struct Recognised: Sendable {
        var range: CMTimeRange
        var text: AttributedString
    }

    /// Calls `action` once, when the recogniser is less than `margin` from the
    /// end. It hears 35 to 75 seconds of speech per second.
    private struct EndWatch {
        static let margin: TimeInterval = 150
        var length: TimeInterval
        var action: (@Sendable () -> Void)?

        mutating func reached(_ time: TimeInterval) {
            guard time >= length - Self.margin else { return }
            action?()
            action = nil
        }
    }

    private func recognise(
        _ url: URL, farField: Bool, confidence: Bool, onStatus: @escaping @Sendable (String) -> Void,
        onNearEnd: (@Sendable () -> Void)? = nil
    ) async throws -> [Recognised] {
        guard let (locale, engine) = await Self.resolve(localeIdentifier) else {
            throw TranscriptionError.unsupportedLanguage(localeIdentifier)
        }
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0 else { return [] }
        let length = Double(file.length) / file.processingFormat.sampleRate

        switch engine {
        case .speech:
            var attributes: Set<SpeechTranscriber.ResultAttributeOption> = [.audioTimeRange]
            if confidence { attributes.insert(.transcriptionConfidence) }
            let module = SpeechTranscriber(
                locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: attributes)
            try await Self.installModels(for: module, onStatus: onStatus)
            let collector = Task { () async throws -> [Recognised] in
                var results: [Recognised] = []
                var end = EndWatch(length: length, action: onNearEnd)
                end.reached(0)
                for try await result in module.results {
                    results.append(Recognised(range: result.range, text: result.text))
                    end.reached(result.range.end.seconds)
                }
                return results
            }
            try await Self.analyze(file, with: module, collector: collector)
            return try await collector.value

        case .dictation:
            var attributes: Set<DictationTranscriber.ResultAttributeOption> = [.audioTimeRange]
            if confidence { attributes.insert(.transcriptionConfidence) }
            let module = DictationTranscriber(
                locale: locale,
                contentHints: farField ? [.farField] : [],
                transcriptionOptions: [.punctuation],
                reportingOptions: [],
                attributeOptions: attributes)
            try await Self.installModels(for: module, onStatus: onStatus)
            let collector = Task { () async throws -> [Recognised] in
                var results: [Recognised] = []
                var end = EndWatch(length: length, action: onNearEnd)
                end.reached(0)
                for try await result in module.results {
                    results.append(Recognised(range: result.range, text: result.text))
                    end.reached(result.range.end.seconds)
                }
                return results
            }
            try await Self.analyze(file, with: module, collector: collector)
            return try await collector.value
        }
    }

    /// Downloads the speech model for the language the first time it is used.
    private static func installModels(
        for module: any SpeechModule, onStatus: @escaping @Sendable (String) -> Void
    ) async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            onStatus("Downloading the speech model…")
            try await request.downloadAndInstall()
        }
    }

    private static func analyze(
        _ file: AVAudioFile, with module: any SpeechModule, collector: Task<[Recognised], Error>
    ) async throws {
        let analyzer = SpeechAnalyzer(modules: [module])
        do {
            if let end = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            collector.cancel()
            throw error
        }
    }
}

extension TranscribedPhrase {
    init?(_ recognised: Transcriber.Recognised, offset: TimeInterval) {
        let string = String(recognised.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !string.isEmpty else { return nil }
        let start = recognised.range.start.seconds
        let end = recognised.range.end.seconds
        let safeStart = start.isFinite ? start : 0
        let safeEnd = end.isFinite ? max(end, safeStart) : safeStart
        self.init(start: safeStart + offset, end: safeEnd + offset, text: string)
    }
}
