import AVFoundation
import NaturalLanguage

/// Finds which of the user's languages a recording is in.
///
/// macOS has no detector for spoken language, so this transcribes short
/// samples in each candidate language and keeps the one the recogniser
/// understood best. Measured on this Mac: the right language scores
/// 0.82-0.95 confidence, the wrong one 0.15-0.44. Apple's text-language
/// recogniser agreeing with the candidate adds a little on top, which settles
/// close calls.
///
/// The candidates listen one at a time, and the first one that clearly
/// understood the sample is the answer: a recogniser that hears the wrong
/// language takes up to seven times longer than the right one. Not in
/// parallel: a recogniser that is stopped goes on for a moment inside macOS,
/// and that changes the transcription that starts right after.
enum LanguageDetector {
    static let sampleLength: TimeInterval = 45
    /// Understood this well, no other language can be the right one.
    static let clearConfidence = 0.85
    static let clearAgreement = 0.9
    /// Stop sampling once this many words have been heard in the best language.
    static let enoughWords = 15
    static let maximumSamples = 6

    static func detect(
        tracks: [TrackFile],
        candidates: [String],
        onStatus: @escaping @Sendable (String) -> Void
    ) async -> String? {
        guard candidates.count > 1 else { return candidates.first }

        var weighted = [String: Double]()
        var characters = [String: Int]()
        var texts = [String: String]()
        var bestWords = 0
        var samples = 0

        // How well a candidate has understood everything it has heard so far.
        func understanding(_ id: String) -> (confidence: Double, agreement: Double)? {
            guard let count = characters[id], count > 0 else { return nil }
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(texts[id] ?? "")
            let code = Languages.languageCode(id)
            let agreement = recognizer.languageHypotheses(withMaximum: 5).first { $0.key.rawValue == code }?.value ?? 0
            return ((weighted[id] ?? 0) / Double(count), agreement)
        }

        // The long-form engine first: it is quick in the wrong language too.
        var quick: [String] = [], slow: [String] = []
        for id in candidates {
            if case .speech? = await Transcriber.resolve(id)?.1 { quick.append(id) } else { slow.append(id) }
        }

        // Earliest audio first; skip ahead past silence at the start.
        let ordered = tracks
            .filter { FileManager.default.fileExists(atPath: $0.url.path) }
            .sorted { $0.offset < $1.offset }

        sampling: for track in ordered {
            var start: TimeInterval = 0
            while samples < maximumSamples {
                guard let sample = makeSample(of: track.url, start: start, length: sampleLength) else { break }
                defer { try? FileManager.default.removeItem(at: sample) }
                samples += 1
                var words = [String: Int]()
                for id in quick + slow {
                    guard let result = try? await Transcriber(localeIdentifier: id).sample(fileAt: sample, onStatus: onStatus)
                    else { continue }
                    weighted[id, default: 0] += result.confidence * Double(result.characters)
                    characters[id, default: 0] += result.characters
                    texts[id, default: ""] += " " + result.text
                    words[id] = result.words
                    if result.words >= enoughWords, let heard = understanding(id),
                       heard.confidence >= clearConfidence, heard.agreement >= clearAgreement {
                        NSLog("Minutes: language %@ confidence %.2f agreement %.2f, clear", id, heard.confidence, heard.agreement)
                        return id
                    }
                }
                bestWords += words.values.max() ?? 0
                if bestWords >= enoughWords { break sampling }
                start += sampleLength
            }
        }

        var best: (id: String, score: Double)?
        for id in candidates {
            guard let (confidence, agreement) = understanding(id) else { continue }
            let score = confidence + 0.2 * agreement
            NSLog("Minutes: language %@ confidence %.2f agreement %.2f score %.2f", id, confidence, agreement, score)
            if best == nil || score > best!.score { best = (id, score) }
        }
        return bestWords > 0 ? best?.id : nil
    }

    /// Copies part of an audio file to a temporary file.
    static func makeSample(of url: URL, start: TimeInterval, length: TimeInterval) -> URL? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let startFrame = AVAudioFramePosition(start * format.sampleRate)
        guard startFrame < file.length else { return nil }
        let frames = AVAudioFrameCount(min(Double(file.length - startFrame), length * format.sampleRate))
        guard frames > AVAudioFrameCount(format.sampleRate),  // at least a second
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)
        else { return nil }
        do {
            file.framePosition = startFrame
            try file.read(into: buffer, frameCount: frames)
            let output = FileManager.default.temporaryDirectory
                .appendingPathComponent("minutes-sample-\(UUID().uuidString).caf")
            let sample = try AVAudioFile(
                forWriting: output, settings: format.settings,
                commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            try sample.write(from: buffer)
            return output
        } catch {
            return nil
        }
    }
}
