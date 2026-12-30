import Foundation
import NaturalLanguage

/// Subtitles to translate, and what a language model should know about them.
public struct TranslationRequest: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public var id: SubtitleLine.ID
        /// The number the subtitle list shows for this line, from 1.
        public var number: Int
        public var text: String
        /// Seconds without a subtitle before this line.
        public var pause: Double
        /// The translation the line already has, for lines that don't need a new one.
        public var known: String?

        /// Equal for lines that say the same thing.
        let textKey: String

        public var needsTranslation: Bool { known == nil }
    }

    /// Every line with words in it, in order. Lines that don't need a translation are there
    /// so the model sees the whole text.
    public let lines: [Line]
    /// nil when the language can't be told.
    public let source: SpeechLanguage?
    public let target: SpeechLanguage
    /// What the user knows about the text, such as its title and who is speaking to whom.
    public let background: String

    /// - Parameter onlyMissing: leave lines that already have a secondary text as they are.
    public init(
        _ document: SubtitleDocument, onlyMissing: Bool,
        source: SpeechLanguage?, target: SpeechLanguage, background: String = ""
    ) {
        lines = document.lines.enumerated().compactMap { index, line in
            let characters = SequenceAligner.comparisonCharacters(line.text)
            guard !characters.isEmpty else { return nil }
            return Line(
                id: line.id, number: index + 1, text: Self.singleRow(line.text),
                pause: index > 0 ? max(0, line.start - document.lines[index - 1].end) : 0,
                known: onlyMissing && line.hasSecondaryText ? Self.singleRow(line.secondaryText) : nil,
                textKey: String(characters)
            )
        }
        self.source = source
        self.target = target
        self.background = Self.singleRow(background)
    }

    public var wanted: [Line] { lines.filter(\.needsTranslation) }

    /// Translating a text into its own language would only repeat it.
    public var isAlreadyInTarget: Bool { source?.id == target.id }

    private static func singleRow(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - Prompt

    /// Instructions to paste into any AI chat together with the subtitles.
    /// `TranslationParser` reads the answer.
    ///
    /// The notes come first because a model that has worked out who is speaking and which
    /// lines belong together translates the lines better. The code block keeps chat apps from
    /// turning the numbered lines into a list, and gives them a copy button of their own.
    public var prompt: String {
        let target = target.nameInEnglish
        var parts = [
            "Translate these subtitles\(source.map { " from \($0.nameInEnglish)" } ?? "") into \(target). They may be from a song, a talk or a conversation.",
        ]
        if !background.isEmpty { parts.append("Background: \(background)") }
        parts.append("""
        Read the whole text first. Then write a few short notes in \(target): who is speaking to whom, what happened between them, the mood, which sentences run across several lines, and which subjects the original leaves out.
        """)
        parts.append("""
        After the notes, give the translation in one code block:
        - Translate what each line means here and how it feels, not its words one by one. It should read like something a native songwriter or speaker would write.
        - Keep an image or a play on words if it works in the new language. Otherwise use something that has the same effect.
        - Keep the same tone, and the same way of addressing people, from beginning to end.
        - Keep lines short enough to read while they are on screen. Don't end them with a full stop.
        - When a sentence runs across several lines, divide its translation the same way, so that every line still fits its original.
        - Give a repeated line the same translation, unless it means something else there.
        - Write one row for each line and start it with the number of the line, like "\(wanted.first?.number ?? 1). …". Don't skip, join or add lines, and write nothing else in the code block.
        """)
        if wanted.count < lines.count {
            parts.append("""
            Translate only these lines: \(Self.ranges(wanted.map(\.number))). The other lines are there for context. After "=>" they show the translation that is already in use; match its tone and wording.
            """)
        }
        parts.append(lines.map { "\($0.number). \($0.text)\($0.known.map { " => \($0)" } ?? "")" }.joined(separator: "\n"))
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// `[1, 3, 4, 5]` as "1, 3-5".
    static func ranges(_ numbers: [Int]) -> String {
        var ranges: [ClosedRange<Int>] = []
        for number in numbers {
            if let last = ranges.last, number == last.upperBound + 1 {
                ranges[ranges.count - 1] = last.lowerBound...number
            } else {
                ranges.append(number...number)
            }
        }
        return ranges.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ", ")
    }

    // MARK: - Reusing translations

    /// Completes `translations`, given by line number, for the lines that need one: lines with
    /// the same words share a translation, and one that only repeats the original becomes
    /// empty, so the same words don't appear on screen twice.
    func completed(_ translations: [Int: String]) -> [Int: String] {
        var shared: [String: String] = [:]
        for line in lines {
            guard let text = line.known ?? translations[line.number], !text.isEmpty else { continue }
            shared[line.textKey] = shared[line.textKey] ?? text
        }
        var result: [Int: String] = [:]
        for line in wanted {
            let own = translations[line.number].flatMap { $0.isEmpty ? nil : $0 }
            guard let text = own ?? shared[line.textKey] else { continue }
            result[line.number] = Self.isSame(text, as: line.text) ? "" : text
        }
        return result
    }

    /// Traditional and Simplified Chinese count as different here: one can be the translation of the other.
    private static func isSame(_ text: String, as original: String) -> Bool {
        SequenceAligner.comparisonCharacters(text, unifyingChinese: false)
            == SequenceAligner.comparisonCharacters(original, unifyingChinese: false)
    }
}

extension SpeechLanguage {
    /// Languages to translate into. Written Cantonese is left out: models mostly answer in Mandarin.
    public static let translationTargets = all.filter { $0.code != nil && $0.id != "yue" }

    /// The language to translate into unless another is chosen: the one the interface is in.
    /// - Parameter localization: a localization of the app, such as "en" or "zh-Hant".
    public static func translationTarget(forLocalization localization: String?) -> SpeechLanguage {
        translationTargets.first { $0.id == localization } ?? translationTargets.first { $0.id == "en" } ?? .default
    }

    /// The language a text is written in; nil when it is too short to tell.
    public static func detect(in texts: [String]) -> SpeechLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(texts.joined(separator: "\n"))
        guard let id = recognizer.dominantLanguage?.rawValue, id != NLLanguage.undetermined.rawValue else { return nil }
        return all.first { $0.id == id }
            ?? SpeechLanguage(id: id, displayName: Locale(identifier: id).localizedString(forIdentifier: id) ?? id, code: id)
    }

    /// The name used in instructions to a language model.
    var nameInEnglish: String {
        switch id {
        case "zh-Hant": return "Traditional Chinese (Taiwan)"
        case "zh-Hans": return "Simplified Chinese"
        case "yue": return "Cantonese"
        default: return Locale(identifier: "en").localizedString(forIdentifier: id) ?? displayName
        }
    }
}
