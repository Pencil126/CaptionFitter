import Foundation
import Testing
@testable import CaptionFitterCore

/// Runs without the system's model, which a build machine doesn't have.
@Suite struct OnDeviceTranslatorTests {
    /// Stands in for the model and keeps what it was told.
    private final class Script: @unchecked Sendable {
        private let lock = NSLock()
        private var started: [String] = []
        private var received: [String] = []
        private let answer: @Sendable (_ message: String, _ turn: Int) throws -> String

        init(_ answer: @escaping @Sendable (_ message: String, _ turn: Int) throws -> String) { self.answer = answer }

        /// The instructions of every conversation, in order.
        var instructions: [String] { lock.withLock { started } }
        /// The instructions of the conversations in which lines are translated.
        var passages: [String] { instructions.filter { !$0.contains("Retell") } }
        /// Everything that was said, without the texts to retell.
        var messages: [String] { lock.withLock { received } }

        var translator: OnDeviceTranslator {
            OnDeviceTranslator { instructions in
                self.lock.withLock { self.started.append(instructions) }
                let turns = Turns()
                return { message in
                    if instructions.contains("Retell") { return "THE MEANING" }
                    self.lock.withLock { self.received.append(message) }
                    return try self.answer(message, turns.next())
                }
            }
        }
    }

    private final class Turns: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int { lock.withLock { count += 1; return count } }
    }

    private final class Fractions: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Double] = []
        func add(_ value: Double) { lock.withLock { values.append(value) } }
        var all: [Double] { lock.withLock { values } }
    }

    private func language(_ id: String) -> SpeechLanguage { SpeechLanguage.all.first { $0.id == id }! }

    private func request(
        _ texts: [String], known: [Int: String] = [:], pauses: [Int: Double] = [:],
        from source: String = "ja", to target: String = "zh-Hant", background: String = ""
    ) -> TranslationRequest {
        var time = 0.0
        let lines = texts.enumerated().map { index, text in
            time += pauses[index + 1] ?? 0
            defer { time += 1 }
            return SubtitleLine(start: time, end: time + 1, text: text, secondaryText: known[index + 1] ?? "")
        }
        return TranslationRequest(
            SubtitleDocument(lines: lines), onlyMissing: true, source: language(source), target: language(target), background: background
        )
    }

    @Test func eachLineIsAskedForOnItsOwn() async throws {
        let script = Script { message, _ in "譯\(message)" }
        let fractions = Fractions()
        let texts = try await script.translator.translate(request(["一つ", "二つ", "♪", "一つ", "三つ"], background: "two friends")) { fractions.add($0) }
        // The repeated line is translated once, and symbols are left alone.
        #expect(script.messages == ["一つ", "二つ", "三つ"])
        #expect(texts == [1: "譯一つ", 2: "譯二つ", 4: "譯一つ", 5: "譯三つ"])
        #expect(fractions.all == [1.0 / 3, 2.0 / 3, 1])

        #expect(script.instructions.count == 2)
        #expect(script.instructions.allSatisfy { $0.contains("Background: two friends") })
        let passage = try #require(script.passages.first)
        #expect(passage.contains("The person's locale is zh_TW."))
        #expect(passage.contains("You MUST respond in Traditional Chinese (Taiwan)."))
        #expect(passage.contains("The whole text:\n一つ\n二つ\n一つ\n三つ"))
        #expect(passage.contains("What it means:\nTHE MEANING"))
    }

    @Test func englishNeedsNoDetour() async throws {
        for (source, target) in [("en", "zh-Hant"), ("ja", "en")] {
            let script = Script { _, _ in "x" }
            _ = try await script.translator.translate(request(["一", "二"], from: source, to: target)) { _ in }
            #expect(script.instructions.count == 1)
            #expect(script.instructions[0].contains("The person's locale") == (target != "en"))
        }
    }

    @Test func onlyMissingLinesAreTranslated() async throws {
        let script = Script { message, _ in "譯\(message)" }
        let texts = try await script.translator.translate(request(["一つ", "二つ", "三つ", "一つ"], known: [1: "一個", 3: "三個"])) { _ in }
        #expect(script.messages == ["二つ"])
        #expect(texts == [2: "譯二つ", 4: "一個"])
        #expect(script.passages[0].contains("Translations already in use, for the tone:\n一つ => 一個\n三つ => 三個"))

        // Nothing is left to do.
        let idle = Script { _, _ in "x" }
        #expect(try await idle.translator.translate(request(["一つ"], known: [1: "一個"])) { _ in } == [:])
        #expect(idle.instructions.isEmpty)
    }

    @Test func longTextsAreCutAtPauses() {
        func passages(_ request: TranslationRequest) -> [Range<Int>] { OnDeviceTranslator.passages(in: request.lines) }
        let texts = (1...60).map { "line \($0)" }
        #expect(passages(request(Array(texts.prefix(24)))) == [0..<24])
        // The longest pause wins, unless it is in the first half.
        #expect(passages(request(Array(texts.prefix(40)), pauses: [5: 9, 17: 4, 21: 2])) == [0..<16, 16..<40])
        // Without pauses, as many lines as fit.
        #expect(passages(request(texts)) == [0..<24, 24..<48, 48..<60])
        #expect(passages(request([])) == [])
        // Long lines fill a passage sooner, and one that is too long is on its own.
        let long = [String(repeating: "a", count: 900), String(repeating: "b", count: 900), String(repeating: "c", count: 3_000), "d"]
        #expect(passages(request(long)) == [0..<2, 2..<3, 3..<4])
    }

    @Test func laterPassagesKnowWhatCameBefore() async throws {
        let script = Script { message, _ in "T\(message)" }
        let texts = (1...30).map { "line \($0)" }
        let result = try await script.translator.translate(request(texts, from: "en")) { _ in }
        #expect(result.count == 30)
        #expect(script.passages.count == 2)
        let second = try #require(script.passages.last)
        #expect(second.contains("The whole text:\nline 21\nline 22\nline 23\nline 24\nline 25\n"))
        #expect(second.contains("for the tone:\nline 21 => Tline 21\n"))
        #expect(!second.contains("line 20"))
    }

    @Test func aFullConversationIsStartedAgain() async throws {
        let script = Script { message, turn in
            if turn > 2 { throw OnDeviceTranslator.TranslationError.tooLong }
            return "譯\(message)"
        }
        let texts = try await script.translator.translate(request(["一", "二", "三", "四", "五"])) { _ in }
        #expect(texts.count == 5)
        #expect(script.passages.count == 3)
        // The meaning is worked out once.
        #expect(script.instructions.count == 4)
    }

    @Test func linesTheModelDeclinesAreLeftOut() async throws {
        let script = Script { message, _ in
            if message == "二" { throw OnDeviceTranslator.TranslationError.declined }
            return "譯\(message)"
        }
        let fractions = Fractions()
        #expect(try await script.translator.translate(request(["一", "二", "三"])) { fractions.add($0) } == [1: "譯一", 3: "譯三"])
        #expect(fractions.all.last == 1)

        let refusing = Script { _, _ in throw OnDeviceTranslator.TranslationError.declined }
        await #expect(throws: OnDeviceTranslator.TranslationError.declined) {
            try await refusing.translator.translate(request(["一", "二"])) { _ in }
        }
    }

    @Test func cancellingStopsIt() async {
        let script = Script { message, _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return message
        }
        await #expect(throws: CancellationError.self) {
            try await script.translator.translate(request(["一", "二", "三"])) { _ in }
        }
        #expect(script.messages == ["一"])
    }

    @Test func answersAreTidiedUp() {
        func cleaned(_ answer: String, _ original: String = "x", _ target: String = "zh-Hant") -> String {
            OnDeviceTranslator.cleaned(answer, original: original, target: language(target))
        }
        #expect(cleaned("\n  下雨了。 \n\n（說明）") == "下雨了")
        #expect(cleaned("下雨了。", "雨が降る。") == "下雨了。")
        #expect(cleaned("It rains.", "雨", "en") == "It rains")
        #expect(cleaned("Then...", "そして", "en") == "Then...")
        #expect(cleaned("「下雨了」") == "下雨了")
        #expect(cleaned("「下雨了」", "「雨」") == "「下雨了」")
        #expect(cleaned("「你」和「我」們") == "「你」和「我」們")
        // Stray Simplified characters are converted, and nothing else is.
        #expect(cleaned("在家里只睡覺") == "在家裡只睡覺")
        #expect(cleaned("没有人說話") == "沒有人說話")
        #expect(cleaned("喂 你還在挽留沉默嗎") == "喂 你還在挽留沉默嗎")
        #expect(cleaned("三公里外") == "三公里外")
        #expect(cleaned("没有", "ない", "zh-Hans") == "没有")
    }

    @Test func aSentenceIsNotFinishedTwice() {
        let lines = request(["ポケットの切符は", "君のいない町へ続いてる", "La la la", "la la", "さよなら"]).lines
        let texts = [1: "口袋裡的車票，繼續前往沒有你的城市", 2: "繼續前往沒有你的城市", 3: "啦啦啦", 4: "啦啦", 5: "再見"]
        #expect(OnDeviceTranslator.withoutRunOns(texts, in: lines) == texts.merging([1: "口袋裡的車票"]) { $1 })
    }

    @Test func wordsTheOriginalRepeatsAreKept() {
        let lines = request(["明日を待ってる", "明日を", "I wait in the rain for you", "You"]).lines
        let texts = [1: "等待明天", 2: "明天", 3: "我在雨中等你", 4: "你"]
        #expect(OnDeviceTranslator.withoutRunOns(texts, in: lines) == texts)
    }

    @Test func traditionalAndSimplifiedAreConverted() async throws {
        let script = Script { _, _ in "x" }
        let texts = try await script.translator.translate(request(["你后来说过的话", "好"], from: "zh-Hans", to: "zh-Hant")) { _ in }
        #expect(texts == [1: "你後來說過的話", 2: ""])
        #expect(try await script.translator.translate(request(["愛與夢"], from: "zh-Hant", to: "zh-Hans")) { _ in } == [1: "爱与梦"])
        #expect(script.instructions.isEmpty)
        #expect(OnDeviceTranslator.availability(for: request(["愛"], from: "zh-Hant", to: "zh-Hans")) == .available)
    }
}
