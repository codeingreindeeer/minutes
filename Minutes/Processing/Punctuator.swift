import Foundation
import FoundationModels

/// Adds full stops, commas, question marks and capital letters to transcripts
/// that come back without them. Norwegian dictation never punctuates; English
/// does.
///
/// The words always stay exactly as transcribed. Apple Intelligence writes a
/// punctuated version of each part, the two are lined up word by word, and
/// only the punctuation and capitals of words that match are copied over. If
/// the model leaves words out or rephrases (the small model likes to tidy up),
/// those words simply get no punctuation.
enum Punctuator {
    /// Parts with the model at the same time. It writes one reply at a time,
    /// but a second one can be read and checked meanwhile. More than two gave
    /// nothing.
    private static let partsAtOnce = 2

    static func needsPunctuation(_ segments: [TranscriptSegment]) -> Bool {
        let text = segments.map(\.text).joined(separator: " ")
        let words = text.split(whereSeparator: \.isWhitespace).count
        guard words >= 6 else { return false }
        let marks = text.filter { ".?!".contains($0) }.count
        // English dictation gives roughly one sentence end per 10-15 words.
        return Double(marks) / Double(words) < 0.02
    }

    static func punctuate(
        _ segments: [TranscriptSegment],
        localeIdentifier: String,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async -> [TranscriptSegment] {
        guard SystemLanguageModel.default.isAvailable else { return segments }
        let language = Locale(identifier: "en").localizedString(forIdentifier: localeIdentifier) ?? localeIdentifier

        // Every word, with the segment it belongs to.
        var tokens: [String] = []
        var owner: [Int] = []
        for (index, segment) in segments.enumerated() {
            for word in segment.text.split(whereSeparator: \.isWhitespace) {
                tokens.append(String(word))
                owner.append(index)
            }
        }
        guard !tokens.isEmpty else { return segments }

        // Parts of about 90 words that never cross a change of speaker. Short
        // parts keep the model closer to the original wording.
        var windows: [Range<Int>] = []
        var start = 0
        while start < tokens.count {
            var end = start
            while end < tokens.count,
                  end - start < 90,
                  segments[owner[end]].speaker == segments[owner[start]].speaker {
                end += 1
            }
            windows.append(start..<end)
            start = end
        }

        let code = Languages.languageCode(localeIdentifier)
        await withTaskGroup(of: (Range<Int>, [String]).self) { group in
            var waiting = windows[...]
            func startNext() {
                guard !Task.isCancelled, let window = waiting.popFirst() else { return }
                let original = Array(tokens[window])
                group.addTask {
                    (window, await punctuatePart(original, language: language, languageCode: code))
                }
            }
            for _ in 0..<partsAtOnce { startNext() }
            var done = 0
            for await (window, punctuated) in group {
                tokens.replaceSubrange(window, with: punctuated)
                done += 1
                onProgress(Double(done) / Double(windows.count))
                startNext()
            }
        }

        // Capital letter at the start of every sentence, across the parts.
        for index in tokens.indices where index == 0 || endsSentence(tokens[index - 1]) {
            tokens[index] = capitalizedFirst(tokens[index])
        }

        var result = segments
        var texts = Array(repeating: [String](), count: segments.count)
        for (token, index) in zip(tokens, owner) { texts[index].append(token) }
        for index in result.indices where !texts[index].isEmpty {
            result[index].text = texts[index].joined(separator: " ")
        }
        return result
    }

    private static let smallestSplit = 24

    /// Punctuates a part; if the model can't, tries each half on its own.
    private static func punctuatePart(_ words: [String], language: String, languageCode: String) async -> [String] {
        if let suggestion = await suggest(words, language: language, languageCode: languageCode) {
            return transfer(from: suggestion, onto: words)
        }
        guard words.count >= smallestSplit else { return words }
        let middle = words.count / 2
        let first = await punctuatePart(Array(words[..<middle]), language: language, languageCode: languageCode)
        let second = await punctuatePart(Array(words[middle...]), language: language, languageCode: languageCode)
        return first + second
    }

    /// The model's punctuated version of the words, split into words.
    ///
    /// Without a worked example the small model often hands the text back
    /// unchanged; with one it punctuates reliably (tested on this Mac). If it
    /// still echoes the text, one more try with a little randomness usually
    /// gets it. When it gets stuck writing commas another try sticks too, but
    /// half the text goes well, so then this gives up at once.
    private static func suggest(_ words: [String], language: String, languageCode: String) async -> [String]? {
        let input = words.joined(separator: " ")
        let attempts: [GenerationOptions.SamplingMode] = [.greedy, .random(probabilityThreshold: 0.9, seed: 7)]
        for sampling in attempts {
            let session = LanguageModelSession(instructions: instructions(language: language, code: languageCode))
            do {
                let stream = session.streamResponse(
                    to: "Text: " + input,
                    options: GenerationOptions(samplingMode: sampling, maximumResponseTokens: words.count * 4 + 50))
                var reply = ""
                for try await partial in stream {
                    reply = partial.content
                    if words.count >= smallestSplit, isStuck(reply) {
                        debugLog("stuck: \(reply)")
                        return nil
                    }
                }
                reply = reply.trimmingCharacters(in: .whitespacesAndNewlines)
                if reply.hasPrefix("Reply:") { reply = String(reply.dropFirst("Reply:".count)) }
                debugLog("in:  \(input)\nout: \(reply)")
                let suggestion = reply.split(whereSeparator: \.isWhitespace).map(String.init)
                let sentenceEnds = suggestion.filter(endsSentence).count
                let marked = suggestion.filter { $0.last.map { punctuation.contains($0) } ?? false }.count
                // Too little: the text came back as it was. Too much: the
                // model sometimes puts a comma after every word.
                let tooLittle = sentenceEnds * 40 < words.count && words.count >= 12
                let tooMuch = marked * 3 > suggestion.count && suggestion.count >= 6
                if !tooLittle, !tooMuch { return suggestion }
            } catch {
                debugLog("punctuation failed: \(error)")
                return nil
            }
        }
        return nil
    }

    /// Eight commas and no sentence end between them: the model has started to
    /// put a comma after every few words and won't stop. Good replies had four
    /// at most, stuck ones got to eight a quarter of the way through.
    static func isStuck(_ reply: String) -> Bool {
        var commas = 0
        for character in reply {
            if character == "," {
                commas += 1
                if commas == 8 { return true }
            } else if character == "." || character == "?" || character == "!" {
                commas = 0
            }
        }
        return false
    }

    private static func instructions(language: String, code: String) -> String {
        let example = ["nb", "nn", "no"].contains(code)
            ? ("ok vi starter nå har alle fått agendaen ja fint da tar vi første punkt som er økonomien",
               "Ok, vi starter nå. Har alle fått agendaen? Ja, fint. Da tar vi første punkt, som er økonomien.")
            : ("ok let's start has everyone got the agenda yes good then the first item is the budget",
               "Ok, let's start. Has everyone got the agenda? Yes, good. Then the first item is the budget.")
        return """
            You punctuate text from speech recognition in \(language). The text has no punctuation \
            at all; your reply must have it.
            Split it into sentences: put a full stop at the end of every statement, a question mark \
            after every question, and commas where a speaker would pause. Capitalise the first word \
            of each sentence.
            Keep every word exactly as it is, in the same order. Do not translate, shorten or \
            correct anything. The text may start or end in the middle of a sentence.
            Example
            Text: \(example.0)
            Reply: \(example.1)
            Reply with the punctuated text only.
            """
    }

    /// Copies trailing punctuation and capitalised names from the suggestion
    /// onto the original words that it kept unchanged. Returns exactly the
    /// original words, in order, with punctuation added.
    static func transfer(from suggestion: [String], onto original: [String]) -> [String] {
        let a = original.map(normalized)
        let b = suggestion.map(normalized)
        let n = a.count, m = b.count

        // Longest common subsequence of the two word lists.
        var table = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i][j] = !a[i].isEmpty && a[i] == b[j]
                    ? table[i + 1][j + 1] + 1
                    : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var match = [Int?](repeating: nil, count: n)
        var i = 0, j = 0
        while i < n, j < m {
            if !a[i].isEmpty, a[i] == b[j] {
                match[i] = j
                i += 1
                j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }

        return original.indices.map { k in
            var word = original[k]
            guard let j = match[k] else { return word }
            let suggested = suggestion[j]
            let marks = String(suggested.reversed().prefix { punctuation.contains($0) }.reversed())
            if !marks.isEmpty, !(word.last.map { punctuation.contains($0) } ?? false) {
                word += marks
            }
            // A capital in the middle of a sentence is a name.
            let startsSentence = j == 0 || endsSentence(suggestion[j - 1])
            if !startsSentence, suggested.first?.isUppercase == true {
                word = capitalizedFirst(word)
            }
            return word
        }
    }

    private static let punctuation: Set<Character> = [".", ",", "?", "!", ":", ";"]

    static func endsSentence(_ word: String) -> Bool {
        guard let last = word.last else { return false }
        return last == "." || last == "?" || last == "!"
    }

    static func capitalizedFirst(_ word: String) -> String {
        guard let first = word.first, first.isLowercase else { return word }
        return first.uppercased() + word.dropFirst()
    }

    static func normalized(_ word: String) -> String {
        String(word.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func debugLog(_ message: String) {
        if ProcessInfo.processInfo.environment["MINUTES_DEBUG"] != nil { print(message) }
    }
}
