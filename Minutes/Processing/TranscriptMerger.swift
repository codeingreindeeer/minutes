import Foundation

/// Combines the microphone transcript ("Me") with the transcript of the sound
/// from other apps ("Others").
///
/// Without headphones the microphone also hears the other people through the
/// speakers, so their words would appear twice. A microphone phrase is dropped
/// when most of its words were said by the other side at the same moment.
enum TranscriptMerger {
    static func merge(microphone: [TranscribedPhrase], system: [TranscribedPhrase]) -> [TranscriptSegment] {
        let own = microphone.filter { !isEcho($0, of: system) }

        var segments = own.map { TranscriptSegment(start: $0.start, end: $0.end, speaker: .me, text: $0.text) }
            + system.map { TranscriptSegment(start: $0.start, end: $0.end, speaker: .others, text: $0.text) }
        segments.sort { $0.start < $1.start }

        // Speaker labels only mean something when both sides said something.
        let hasMe = segments.contains { $0.speaker == .me }
        let hasOthers = segments.contains { $0.speaker == .others }
        if !(hasMe && hasOthers) {
            for index in segments.indices { segments[index].speaker = .unknown }
        }
        return segments
    }

    static func isEcho(_ phrase: TranscribedPhrase, of system: [TranscribedPhrase]) -> Bool {
        let words = Self.words(phrase.text)
        guard !words.isEmpty else { return false }
        let window = (phrase.start - 2.5)...(phrase.end + 2.5)
        let nearby = system.filter { $0.end >= window.lowerBound && $0.start <= window.upperBound }
        guard !nearby.isEmpty else { return false }
        let heard = Set(nearby.flatMap { Self.words($0.text) })
        let shared = words.filter { heard.contains($0) }.count
        return Double(shared) / Double(words.count) >= 0.6
    }

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 1 }
    }
}
