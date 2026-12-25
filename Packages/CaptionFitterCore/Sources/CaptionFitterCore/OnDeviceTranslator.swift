import Foundation
import FoundationModels

/// Translates subtitles with the language model that is part of macOS. Nothing leaves the Mac.
///
/// The model is small, and two things make up for that. It first retells a whole passage in
/// English, its strongest language, which settles who is speaking to whom and what the
/// original leaves out. Then it is asked for one line at a time in a single conversation.
/// Asked for a numbered list, it joins lines that belong to one sentence, and every line
/// after them ends up next to the wrong original.
public struct OnDeviceTranslator: Sendable {
    public enum Availability: Equatable, Sendable {
        case available
        /// This Mac can't run the model.
        case unsupportedDevice
        case appleIntelligenceOff
        /// Usually still downloading.
        case modelNotReady
        case unsupportedLanguage(SpeechLanguage)
    }

    public enum TranslationError: LocalizedError, Equatable {
        /// The model turned the text down, because of what it says or the language it is in.
        case declined
        case tooLong
        case failed(reason: String)

        public var errorDescription: String? {
            switch self {
            case .declined: return "The model declined to translate this text."
            case .tooLong: return "The text is too long for the model."
            case .failed(let reason): return "The model failed: \(reason)"
            }
        }
    }

    /// Answers what the user says, remembering what was said before.
    typealias Conversation = @Sendable (_ message: String) async throws -> String
    typealias Model = @Sendable (_ instructions: String) -> Conversation

    private let model: Model

    public init() {
        self.init(model: Self.systemConversation)
    }

    /// Lets tests run without the system's model.
    init(model: @escaping Model) {
        self.model = model
    }

    /// Whether the system's model can translate `request`.
    public static func availability(for request: TranslationRequest) -> Availability {
        if isConversion(request) { return .available }
        switch systemModel.availability {
        case .available: break
        case .unavailable(.deviceNotEligible): return .unsupportedDevice
        case .unavailable(.appleIntelligenceNotEnabled): return .appleIntelligenceOff
        case .unavailable: return .modelNotReady
        }
        for language in [request.target, request.source].compactMap({ $0 })
        where !systemModel.supportsLocale(Locale(identifier: language.id)) {
            return .unsupportedLanguage(language)
        }
        return .available
    }

    // MARK: - Translating

    /// - Returns: translations by line number, empty for lines that need none. Lines the model
    ///   couldn't translate are left out. Throws only when that goes for all of them.
    public func translate(_ request: TranslationRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> [Int: String] {
        if Self.isConversion(request) { return request.completed(Self.converted(request)) }

        // Lines that say the same thing are translated once.
        let reused = request.completed([:])
        var seen: Set<String> = []
        let pending = Set(request.wanted.filter {
            reused[$0.number] == nil && seen.insert($0.textKey).inserted
        }.map(\.number))

        var translations: [Int: String] = [:]
        var firstError: Error?
        var done = 0
        for range in Self.passages(in: request.lines) {
            let lines = request.lines[range].filter { pending.contains($0.number) }
            guard !lines.isEmpty else { continue }
            let known = translations.merging(request.completed(translations)) { own, _ in own }
            let instructions = try await instructions(for: range, of: request, translations: known)
            var conversation = model(instructions)
            for line in lines {
                for attempt in 1...2 {
                    try Task.checkCancellation()
                    do {
                        let answer = try await conversation(line.text)
                        translations[line.number] = Self.cleaned(answer, original: line.text, target: request.target)
                        break
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        // The conversation may have become too long, so the next try starts a new one.
                        conversation = model(instructions)
                        if attempt == 2 { firstError = firstError ?? error }
                    }
                }
                done += 1
                progress(Double(done) / Double(pending.count))
            }
        }
        try Task.checkCancellation()
        let result = request.completed(Self.withoutRunOns(translations, in: request.lines))
        if result.isEmpty, let firstError { throw firstError }
        return result
    }

    /// When a sentence goes on in the next line, the model likes to finish it early. The same
    /// words would then be on screen twice in a row.
    static func withoutRunOns(_ translations: [Int: String], in lines: [TranslationRequest.Line]) -> [Int: String] {
        var result = translations
        for (line, next) in zip(lines, lines.dropFirst()) {
            guard let text = translations[line.number], let following = translations[next.number],
                  !following.isEmpty, text.count > following.count, text.hasSuffix(following),
                  !mentions(line.textKey, next.textKey) else { continue }
            let rest = text.dropLast(following.count).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
            if !rest.isEmpty { result[line.number] = rest }
        }
        return result
    }

    /// Whether half of `next` is in `text` in one piece. Then its translation belongs there as well.
    private static func mentions(_ text: String, _ next: String) -> Bool {
        let next = Array(next)
        let half = (next.count + 1) / 2
        return (0...(next.count - half)).contains { text.contains(String(next[$0..<($0 + half)])) }
    }

    /// Lines shown before a passage, so that it doesn't begin in the middle of nothing.
    private static let overlap = 4

    /// Cuts the text where nothing is said for longest, into parts the model can keep in mind:
    /// it has room for 4,096 tokens on macOS 26, for the text, its meaning and all the answers.
    static func passages(in lines: [TranslationRequest.Line], maxLines: Int = 24, maxBytes: Int = 2_000) -> [Range<Int>] {
        var passages: [Range<Int>] = []
        var start = 0
        while start < lines.count {
            var end = start + 1
            var bytes = lines[start].text.utf8.count
            while end < lines.count, end - start < maxLines, bytes + lines[end].text.utf8.count <= maxBytes {
                bytes += lines[end].text.utf8.count
                end += 1
            }
            if end < lines.count {
                // Not in the first half, or there would be many short passages.
                let cuts = (start + (end - start + 1) / 2)...end
                end = cuts.max { (lines[$0].pause, $0) < (lines[$1].pause, $1) } ?? end
            }
            passages.append(start..<end)
            start = end
        }
        return passages
    }

    private func instructions(
        for range: Range<Int>, of request: TranslationRequest, translations: [Int: String]
    ) async throws -> String {
        let shown = request.lines[max(0, range.lowerBound - Self.overlap)..<range.upperBound]
        let source = request.source?.nameInEnglish ?? "another language"
        let target = request.target.nameInEnglish
        let background = request.background.isEmpty ? "" : "\n\nBackground: \(request.background)"

        var parts = ["""
        You are a professional subtitle translator and a native speaker of \(target). The user sends you a text in \(source), one line at a time. Answer each line with its translation and nothing else.
        Write it the way a native speaker would sing or say it: short, natural and clear, with the same feeling and the same images. Don't end it with a full stop.
        Many lines are only a part of a sentence. Then answer with that part only, because the user sends the rest in the next line. The whole text and its meaning are here so that you know who is speaking and what about.
        You MUST respond in \(target).\(background)
        """]
        // Apple's advice for answers in another language than the instructions.
        if request.target.id != "en" {
            parts[0] = "The person's locale is \(Self.localeID(of: request.target)).\n" + parts[0]
        }
        parts.append("The whole text:\n" + shown.map(\.text).joined(separator: "\n"))

        let used = shown.compactMap { line in
            (line.known ?? translations[line.number]).flatMap { $0.isEmpty ? nil : "\(line.text) => \($0)" }
        }
        if !used.isEmpty {
            parts.append("Translations already in use, for the tone:\n" + used.suffix(Self.overlap).joined(separator: "\n"))
        }

        // Going through English helps when neither side is English. Otherwise it only adds mistakes.
        if request.source?.id != "en", request.target.id != "en" {
            let retell = model("""
            You are an expert in \(source). The user gives you subtitles in \(source), from a song, a talk or a conversation. \
            Retell in clear English what they say, from beginning to end, in full sentences. Keep every detail and every image. \
            The original often leaves out who does something, so name the person: "I", "you", "we". Write nothing else.\(background)
            """)
            do {
                parts.append("What it means:\n" + (try await retell(shown.map(\.text).joined(separator: "\n"))))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // The lines can still be translated without it.
            }
        }
        return parts.joined(separator: "\n\n")
    }

    private static func localeID(of language: SpeechLanguage) -> String {
        switch language.id {
        case "zh-Hant": return "zh_TW"
        case "zh-Hans": return "zh_CN"
        default: return language.id
        }
    }

    /// The translation in an answer, without what the model sometimes adds to it.
    static func cleaned(_ answer: String, original: String, target: SpeechLanguage) -> String {
        var text = answer.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        for (open, close) in [("「", "」"), ("“", "”"), ("\"", "\"")]
        where text.count > 2 && text.hasPrefix(open) && text.hasSuffix(close) && !original.contains(where: { "「『“\"".contains($0) }) {
            text = String(text.dropFirst().dropLast())
        }
        let endsWithStop = { (text: String) in text.hasSuffix("。") || (text.hasSuffix(".") && !text.hasSuffix("..")) }
        if endsWithStop(text), !endsWithStop(original) { text.removeLast() }
        // It writes a Simplified character now and then. Other lines stay as they are, because the
        // conversion also changes characters that are right in Traditional text, such as 喂 and 沉.
        // 里 is the one that is common in both: "心里" should be "心裡", but "三公里外" is right.
        let isMixed = !text.canBeConverted(to: Self.big5) || text.firstMatch(of: #/里(?!外)/#) != nil
        guard target.id == "zh-Hant", isMixed else { return text }
        return CaptionBuilder.toTraditionalChinese(text)
    }

    /// Has no characters that are only used in Simplified Chinese.
    private static let big5 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
        CFStringEncoding(CFStringEncodings.dosChineseTrad.rawValue)
    ))

    // MARK: - Between Traditional and Simplified Chinese

    /// Only the characters differ, so there is nothing to translate.
    private static func isConversion(_ request: TranslationRequest) -> Bool {
        Set([request.source?.id, request.target.id]) == ["zh-Hant", "zh-Hans"]
    }

    private static func converted(_ request: TranslationRequest) -> [Int: String] {
        let transform = StringTransform(rawValue: request.target.id == "zh-Hant" ? "Simplified-Traditional" : "Traditional-Simplified")
        return Dictionary(uniqueKeysWithValues: request.wanted.map {
            ($0.number, $0.text.applyingTransform(transform, reverse: false) ?? $0.text)
        })
    }

    // MARK: - The system's model

    /// With the default guardrails, sad or violent lines are turned down. These are meant for
    /// rewriting text the user already has.
    private static let systemModel = SystemLanguageModel(guardrails: .permissiveContentTransformations)

    @Sendable private static func systemConversation(_ instructions: String) -> Conversation {
        let session = LanguageModelSession(model: systemModel, instructions: instructions)
        return { message in
            do {
                // The limit ends an answer that keeps repeating itself.
                return try await session.respond(to: message, options: options(limit: 200 + message.utf8.count)).content
            } catch {
                throw translationError(for: error)
            }
        }
    }

    /// Always the likeliest answer, so that translating again gives the same result.
    private static func options(limit: Int) -> GenerationOptions {
        // Xcode 26 only knows the old name.
        #if compiler(>=6.4)
        GenerationOptions(samplingMode: .greedy, maximumResponseTokens: limit)
        #else
        GenerationOptions(sampling: .greedy, maximumResponseTokens: limit)
        #endif
    }

    private static func translationError(for error: Error) -> Error {
        if error is CancellationError { return error }
        #if compiler(>=6.4)
        if #available(macOS 27, iOS 27, *), let error = error as? LanguageModelError {
            switch error {
            case .contextSizeExceeded: return TranslationError.tooLong
            case .guardrailViolation, .refusal, .unsupportedLanguageOrLocale: return TranslationError.declined
            default: break
            }
        }
        #endif
        // What macOS 26 throws.
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: return TranslationError.tooLong
            case .guardrailViolation, .refusal, .unsupportedLanguageOrLocale: return TranslationError.declined
            default: break
            }
        }
        return TranslationError.failed(reason: error.localizedDescription)
    }
}
