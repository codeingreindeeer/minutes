import Foundation
import FoundationModels

@Generable
struct SuggestedTitle {
    @Guide(description: "A short, specific title of 3 to 8 words that says what the recording is about")
    var title: String
}

enum TitleError: LocalizedError {
    case unavailable(String)
    case empty

    var errorDescription: String? {
        switch self {
        case let .unavailable(reason): reason
        case .empty: "Apple Intelligence didn't suggest a title."
        }
    }
}

/// Names recordings with the on-device Apple Intelligence model.
enum TitleGenerator {
    /// nil when Apple Intelligence can be used; otherwise why not.
    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return "This Mac doesn't support Apple Intelligence."
            case .appleIntelligenceNotEnabled: return "Apple Intelligence is turned off in System Settings."
            case .modelNotReady: return "Apple Intelligence is still downloading or getting ready."
            @unknown default: return "Apple Intelligence isn't available right now."
            }
        }
    }

    /// Loads the model ahead of its first use, which takes about 1.5 seconds.
    /// macOS drops it again when it isn't used within 5 to 10 seconds.
    static func loadModel() {
        guard unavailableReason == nil else { return }
        LanguageModelSession().prewarm()
    }

    static func suggestTitle(for transcript: String, localeIdentifier: String) async throws -> String {
        let model = SystemLanguageModel.default
        if let reason = unavailableReason { throw TitleError.unavailable(reason) }

        let language = Locale(identifier: "en").localizedString(forIdentifier: localeIdentifier) ?? localeIdentifier
        // The model has a 4,096-token window. Start with a generous excerpt and
        // halve it if the transcript still doesn't fit.
        var budget = 6000
        while true {
            let session = LanguageModelSession(model: model, instructions: instructions(language: language))
            let prompt = "Transcript:\n\n" + excerpt(of: transcript, maxCharacters: budget)
            do {
                let response = try await session.respond(
                    to: prompt, generating: SuggestedTitle.self, options: GenerationOptions(temperature: 0.3))
                let title = clean(response.content.title)
                guard !title.isEmpty else { throw TitleError.empty }
                return title
            } catch let error as LanguageModelSession.GenerationError {
                if case .exceededContextWindowSize = error, budget > 1000 {
                    budget /= 2
                    continue
                }
                throw error
            }
        }
    }

    private static func instructions(language: String) -> String {
        """
        You file recordings of meetings, calls and conversations under short, useful titles, \
        the way a careful person names their own notes.
        Read the transcript and give it a title that says what it is about: the main topic, \
        project, decision or purpose. Be specific. "Budget for the 2027 summer season" is \
        better than "Budget discussion".
        Write the title in \(language), in sentence case, 3 to 8 words, with no date, no \
        quotation marks and no full stop at the end.
        The transcript was made by speech recognition and may contain mistakes. Ignore them.
        """
    }

    /// The beginning, middle and end of a long transcript.
    static func excerpt(of text: String, maxCharacters: Int) -> String {
        guard text.count > maxCharacters else { return text }
        let head = maxCharacters / 2
        let part = maxCharacters / 4
        let start = text.prefix(head)
        let middleStart = text.index(text.startIndex, offsetBy: text.count / 2 - part / 2)
        let middle = text[middleStart...].prefix(part)
        let end = text.suffix(part)
        return "\(start)\n[…]\n\(middle)\n[…]\n\(end)"
    }

    static func clean(_ raw: String) -> String {
        var title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let line = title.split(whereSeparator: \.isNewline).first { title = String(line) }
        for prefix in ["Title:", "Tittel:", "Titel:"] where title.hasPrefix(prefix) {
            title = String(title.dropFirst(prefix.count))
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’«»*#").union(.whitespaces))
        while title.hasSuffix(".") { title.removeLast() }
        title = title.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return String(title.prefix(90))
    }

    /// Used when Apple Intelligence can't name the recording.
    static func firstWordsTitle(from transcript: String) -> String? {
        let words = transcript.split(whereSeparator: \.isWhitespace).prefix(8)
        guard !words.isEmpty else { return nil }
        let title = words.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)
        return title.isEmpty ? nil : title + (transcript.split(whereSeparator: \.isWhitespace).count > 8 ? "…" : "")
    }
}
