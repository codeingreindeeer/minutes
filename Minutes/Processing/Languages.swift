import Foundation
import Speech

struct LanguageOption: Identifiable, Hashable, Sendable {
    /// BCP-47, e.g. "nb-NO", or `Languages.automatic`.
    let id: String
    let name: String
}

enum Languages {
    /// Find the language from the recording itself.
    static let automatic = "auto"
    static let defaultIdentifier = automatic

    static func displayName(_ identifier: String) -> String {
        if identifier == automatic { return "Automatic" }
        return Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }

    /// Every language this Mac can transcribe: Apple's long-form transcriber
    /// first, then the dictation languages it doesn't cover (Norwegian,
    /// Danish, Swedish and others).
    static func available() async -> [LanguageOption] {
        let speech = await SpeechTranscriber.supportedLocales
        let dictation = await DictationTranscriber.supportedLocales
        var seen = Set<String>()
        var options: [LanguageOption] = []
        for locale in speech + dictation {
            let id = locale.identifier(.bcp47)
            if seen.insert(id).inserted {
                options.append(LanguageOption(id: id, name: displayName(id)))
            }
        }
        // A language with only one region doesn't need the region in its name.
        let counts = Dictionary(grouping: options) { languageCode($0.id) }.mapValues(\.count)
        options = options.map { option in
            let code = languageCode(option.id)
            guard counts[code] == 1, let short = Locale.current.localizedString(forLanguageCode: code) else { return option }
            return LanguageOption(id: option.id, name: short)
        }
        return options.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The user's own languages, in the order of their system settings.
    static func preferred(in options: [LanguageOption]) -> [LanguageOption] {
        let wanted = Locale.preferredLanguages
        var result: [LanguageOption] = []
        for identifier in wanted {
            if let match = options.first(where: { $0.id == identifier }), !result.contains(match) {
                result.append(match)
            }
        }
        return result
    }

    /// What Automatic chooses between: the languages in System Settings, one
    /// variant per language (English (UK), not also English (US)).
    static func automaticCandidates() async -> [String] {
        var result: [String] = []
        var codes = Set<String>()
        for identifier in Locale.preferredLanguages {
            guard await Transcriber.resolve(identifier) != nil else { continue }
            if codes.insert(languageCode(identifier)).inserted {
                result.append(identifier)
            }
        }
        return result
    }

    static func languageCode(_ identifier: String) -> String {
        Locale(identifier: identifier).language.languageCode?.identifier ?? identifier
    }
}
