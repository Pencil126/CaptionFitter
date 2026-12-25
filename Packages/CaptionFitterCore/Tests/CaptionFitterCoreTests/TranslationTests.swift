import Foundation
import Testing
@testable import CaptionFitterCore

@Suite struct TranslationPromptTests {
    private let japanese = SpeechLanguage.all.first { $0.id == "ja" }!
    private let traditional = SpeechLanguage.all.first { $0.id == "zh-Hant" }!

    private func document(_ lines: [(String, String)]) -> SubtitleDocument {
        SubtitleDocument(lines: lines.enumerated().map { index, line in
            SubtitleLine(start: Double(index), end: Double(index) + 1, text: line.0, secondaryText: line.1)
        })
    }

    @Test func promptHasEveryLineWithItsNumber() {
        let doc = document([("雨が降る", ""), ("♪", ""), ("街を歩く", "")])
        let request = TranslationRequest(doc, onlyMissing: false, source: japanese, target: traditional, background: "two friends,\nsaying goodbye")
        let prompt = request.prompt
        #expect(prompt.contains("from Japanese into Traditional Chinese (Taiwan)"))
        #expect(prompt.contains("Background: two friends, saying goodbye"))
        // Symbols need no translation, and the numbers stay those of the subtitle list.
        #expect(prompt.hasSuffix("\n\n1. 雨が降る\n3. 街を歩く\n"))
        #expect(!prompt.contains("♪"))
        #expect(!prompt.contains("Translate only these lines"))
    }

    @Test func promptOnlyAsksForMissingLines() {
        let doc = document([("一", "one"), ("二", ""), ("三", "three"), ("四", ""), ("五", ""), ("六", "")])
        let request = TranslationRequest(doc, onlyMissing: true, source: nil, target: SpeechLanguage.all.first { $0.id == "en" }!)
        #expect(request.wanted.map(\.number) == [2, 4, 5, 6])
        let prompt = request.prompt
        #expect(prompt.contains("Translate these subtitles into English."))
        #expect(prompt.contains("Translate only these lines: 2, 4-6."))
        #expect(prompt.contains("1. 一 => one\n2. 二\n3. 三 => three\n"))
        #expect(!prompt.contains("Background"))
        #expect(TranslationRequest(doc, onlyMissing: false, source: nil, target: traditional).wanted.count == 6)
    }

    @Test func targetFollowsTheInterfaceLanguage() {
        #expect(SpeechLanguage.translationTarget(forLocalization: "zh-Hant").id == "zh-Hant")
        #expect(SpeechLanguage.translationTarget(forLocalization: "en").id == "en")
        // The app shows English for any other system language.
        #expect(SpeechLanguage.translationTarget(forLocalization: "it").id == "en")
        #expect(SpeechLanguage.translationTarget(forLocalization: nil).id == "en")
        #expect(!SpeechLanguage.translationTargets.contains { $0.id == "auto" || $0.id == "yue" })
    }

    @Test func languageIsDetectedFromTheText() {
        #expect(SpeechLanguage.detect(in: ["雨上がりの道を", "ひとりで歩いていた"])?.id == "ja")
        #expect(SpeechLanguage.detect(in: ["下雨之後的街道", "只剩下我一個人慢慢走"])?.id == "zh-Hant")
        #expect(SpeechLanguage.detect(in: ["Sotto la pioggia cammino da solo", "e nessuno mi chiede dove vado"])?.code == "it")
        #expect(SpeechLanguage.detect(in: [""]) == nil)
        let doc = document([("下雨之後的街道", "")])
        #expect(TranslationRequest(doc, onlyMissing: false, source: traditional, target: traditional).isAlreadyInTarget)
        #expect(!TranslationRequest(doc, onlyMissing: false, source: nil, target: traditional).isAlreadyInTarget)
    }
}

@Suite struct TranslationParserTests {
    private static let originals = ["雨が降る", "街を歩く", "La la la", "傘がない", "雨が降る", "また明日"]
    private static let translations = ["下雨了", "走在街上", "La la la", "沒有帶傘", "下雨了", "明天見"]

    private func request(
        _ originals: [String] = originals, known: [Int: String] = [:], target: String = "zh-Hant"
    ) -> TranslationRequest {
        let lines = originals.enumerated().map { index, text in
            SubtitleLine(start: Double(index), end: Double(index) + 1, text: text, secondaryText: known[index + 1] ?? "")
        }
        return TranslationRequest(
            SubtitleDocument(lines: lines), onlyMissing: true, source: nil,
            target: SpeechLanguage.all.first { $0.id == target }!
        )
    }

    /// What every complete translation of the sample gives: the refrain, which stays the same, is left empty.
    private let complete = [1: "下雨了", 2: "走在街上", 3: "", 4: "沒有帶傘", 5: "下雨了", 6: "明天見"]

    private func numbered(_ rows: [String], _ style: (Int, String) -> String = { "\($0). \($1)" }) -> String {
        rows.enumerated().map { style($0.offset + 1, $0.element) }.joined(separator: "\n")
    }

    /// One piece of text for each original and its translation.
    private func pairs(_ style: (String, String) -> String) -> [String] {
        zip(Self.originals, Self.translations).map { style($0.0, $0.1) }
    }

    @Test func readsAnAnswerWithNotesAndACodeBlock() {
        let answer = """
        **筆記**
        1. 說話的人獨自走在雨中。
        2. 第 4 行省略了主詞。

        ```text
        \(numbered(Self.translations))
        ```

        如果需要調整語氣，請告訴我！
        """
        #expect(TranslationParser.match(answer, to: request()).texts == complete)
    }

    @Test(arguments: [2, 3, 6]) func readsVersesFollowedByTheirTranslation(size: Int) {
        let verses = stride(from: 0, to: Self.originals.count, by: size).flatMap { start in
            [Self.originals, Self.translations].map { $0[start..<(start + size)].joined(separator: "\n") }
        }
        #expect(TranslationParser.match(verses.joined(separator: "\n\n"), to: request()).texts == complete)
    }

    @Test func readsTranslationsAboveTheOriginal() {
        #expect(TranslationParser.match(pairs { "\($1)\n\($0)" }.joined(separator: "\n"), to: request()).texts == complete)
        let table = "| 中文 | 日文 |\n|---|---|\n" + pairs { "| \($1) | \($0) |" }.joined(separator: "\n")
        #expect(TranslationParser.match(table, to: request()).texts == complete)
    }

    @Test(arguments: [SecondarySubtitleStyle.Placement.below, .above])
    func readsItsOwnSubtitleFile(placement: SecondarySubtitleStyle.Placement) {
        // The refrain is the same and one line has no translation, so both have a single row.
        let known = [1: "下雨了", 2: "走在街上", 5: "下雨了", 6: "明天見"]
        let lines = Self.originals.enumerated().map { index, text in
            SubtitleLine(start: Double(index), end: Double(index) + 1, text: text, secondaryText: known[index + 1] ?? "")
        }
        #expect(TranslationParser.match(SRTWriter.string(from: lines, placement: placement), to: request()).texts == known)
    }

    @Test func readsANumberedOriginalBeforeOrAfterTheTranslation() {
        let lists = [Self.originals, Self.translations].map { numbered($0) }
        #expect(TranslationParser.match(lists.joined(separator: "\n\n"), to: request()).texts == complete)
        #expect(TranslationParser.match(lists.reversed().joined(separator: "\n\n"), to: request()).texts == complete)
    }

    @Test func originalsMayBeWrittenALittleDifferently() {
        let page = pairs { "\($0)\n\($1)" }.joined(separator: "\n")
            .replacingOccurrences(of: "傘がない", with: "傘がないの").replacingOccurrences(of: "また明日", with: "また明日ね")
        #expect(TranslationParser.match(page, to: request()).texts == complete)
    }

    @Test func theOriginalOnItsOwnIsNoTranslation() {
        for text in [Self.originals.joined(separator: "\n"), numbered(Self.originals)] {
            let match = TranslationParser.match(text, to: request())
            #expect(match.texts.isEmpty)
            #expect(match.unplaced.count == Self.originals.count)
        }
    }

    @Test func readsAnAnswerWithoutTheCodeBlock() {
        let answer = "1. 說話的人獨自走在雨中。\n2. 語氣平靜。\n\n" + numbered(Self.translations) + "\n\n希望對你有幫助！"
        #expect(TranslationParser.match(answer, to: request()).texts == complete)
    }

    @Test func readsManyWaysOfNumbering() {
        let styles: [(Int, String) -> String] = [
            { "\($0)) \($1)" }, { "[\($0)] \($1)" }, { "\($0)、\($1)" }, { "（\($0)）\($1)" }, { "\($0)：\($1)" },
            { "**\($0).** \($1)" }, { "\($0)\\. \($1)" }, { "- \($0). \($1)" }, { "\t\($0).\t\($1)" }, { "\($0)\t\($1)" },
        ]
        for style in styles {
            let text = numbered(Self.translations, style)
            #expect(TranslationParser.match(text, to: request()).texts == complete, "\(text)")
        }
    }

    @Test func numbersInTheTextAreNotLineNumbers() {
        let text = "3 個人\n1.5 倍速\n10:30 出發\n2024年\n7-11 門口\n1,000 次"
        let match = TranslationParser.match(text, to: request(["a", "b", "c", "d", "e", "f"]))
        #expect(match.texts == [1: "3 個人", 2: "1.5 倍速", 3: "10:30 出發", 4: "2024年", 5: "7-11 門口", 6: "1,000 次"])
    }

    @Test func aCutOffAnswerFillsWhatIsThere() {
        let answer = "```\n" + numbered(Array(Self.translations.prefix(4)))
        // Line 5 has the same words as line 1.
        #expect(TranslationParser.match(answer, to: request()).texts == [1: "下雨了", 2: "走在街上", 3: "", 4: "沒有帶傘", 5: "下雨了"])
    }

    @Test func missingLinesMayBeNumberedFromOneAgain() {
        let known = [1: "下雨囉", 2: "走在街上", 3: "La la la"]
        // Line 5 repeats line 1, whose translation is in use already.
        #expect(TranslationParser.match("4. 沒有帶傘\n6. 明天見", to: request(known: known)).texts == [4: "沒有帶傘", 5: "下雨囉", 6: "明天見"])
        #expect(TranslationParser.match("1. 沒有帶傘\n2. 下雨了\n3. 明天見", to: request(known: known)).texts == [4: "沒有帶傘", 5: "下雨了", 6: "明天見"])
        // A translation of everything only fills the lines that need one.
        #expect(TranslationParser.match(numbered(Self.translations), to: request(known: known)).texts == [4: "沒有帶傘", 5: "下雨了", 6: "明天見"])
    }

    @Test func numberedRowsMayRepeatTheOriginal() {
        let arrows = numbered(pairs { "\($0) → \($1)" })
        let below = numbered(pairs { "\($0)\n   \($1)" })
        let cells = numbered(pairs { "\($0) | \($1) |" }) { "| \($0) | \($1)" }
        let table = "| # | 原文 | 翻譯 |\n|---|:---|---|\n" + cells
        for text in [arrows, below, table] {
            #expect(TranslationParser.match(text, to: request()).texts == complete, "\(text)")
        }
    }

    @Test func readsPagesWithTheOriginalNextToTheTranslation() {
        var pages: [String] = [
            pairs { "\($0)\n\($1)" }.joined(separator: "\n"),
            pairs { "\($0)\n\($1)" }.joined(separator: "\n\n"),
            pairs { "\($0)\n\n\($1)" }.joined(separator: "\n\n"),
            pairs { "\($0)\t\($1)" }.joined(separator: "\n"),
            pairs { "\($0) / \($1)" }.joined(separator: "\n"),
            pairs { "\($0)（\($1)）" }.joined(separator: "\n"),
        ]
        // The translation above its original, as in an SRT file exported that way.
        pages.append(pairs { "\($1)\n\($0)" }.joined(separator: "\n\n"))
        // The whole original first.
        pages.append(Self.originals.joined(separator: "\n") + "\n\n" + Self.translations.joined(separator: "\n"))
        // A title, then the pronunciation between the two.
        pages.append("歌名\n\n" + pairs { "\($0)\n(nihongo no yomi)\n\($1)" }.joined(separator: "\n"))
        for page in pages {
            #expect(TranslationParser.match(page, to: request()).texts == complete, "\(page)")
        }
    }

    @Test func pronunciationIsNotTakenForEnglish() {
        let english = ["It is raining", "Walking through the town", "La la la", "I have no umbrella", "It is raining", "See you tomorrow"]
        let pronunciations = ["ame ga furu", "machi wo aruku", "la la la", "kasa ga nai", "ame ga furu", "mata ashita"]
        var page = ""
        for index in english.indices { page += "\(Self.originals[index])\n\(pronunciations[index])\n\(english[index])\n\n" }
        let expected = [1: "It is raining", 2: "Walking through the town", 3: "", 4: "I have no umbrella", 5: "It is raining", 6: "See you tomorrow"]
        #expect(TranslationParser.match(page, to: request(target: "en")).texts == expected)
    }

    @Test func readsPlainTextLRCAndSRT() {
        let plain = Self.translations.joined(separator: "\n")
        let verses = "[主歌]\n下雨了\n走在街上\n\nLa la la\n沒有帶傘\n\n[副歌]\n下雨了\n明天見\n"
        var lrc = "", both = "", lines: [SubtitleLine] = []
        for (index, text) in Self.translations.enumerated() {
            lrc += "[00:\(10 + index).00]\(text)\n"
            // Two rows with the same time: the original and its translation.
            both += "[00:\(10 + index)]\(Self.originals[index])\n[00:\(10 + index)]\(text)\n"
            lines.append(SubtitleLine(start: Double(index), end: Double(index) + 1, text: text))
        }
        let spaced = plain.replacingOccurrences(of: "\n", with: "\r\n\r\n")
        for text in [plain, verses, lrc, both, SRTWriter.string(from: lines), spaced] {
            #expect(TranslationParser.match(text, to: request()).texts == complete, "\(text)")
        }
    }

    @Test func exportedSubtitlesCanBeReadBack() {
        var doc = SubtitleDocument(lines: Self.originals.indices.map { index in
            SubtitleLine(start: Double(index), end: Double(index) + 1, text: Self.originals[index], secondaryText: Self.translations[index])
        })
        doc.setSecondaryText("", for: doc.lines[1].id)
        for placement in SecondarySubtitleStyle.Placement.allCases {
            let texts = TranslationParser.match(SRTWriter.string(from: doc.lines, placement: placement), to: request()).texts
            #expect(texts == complete.filter { $0.key != 2 })
        }
    }

    @Test func aRepeatedPartMayBeTranslatedOnce() {
        #expect(TranslationParser.match("下雨了\n走在街上\nLa la la\n沒有帶傘\n明天見", to: request()).texts == complete)
    }

    @Test func aTranslationThatKeepsSomeOriginalLinesIsNotAPageWithBoth() {
        let originals = ["Baby don't go", "雨が降る", "Baby don't go", "街を歩く", "Stay with me", "傘がない"]
        let translation = ["Baby don't go", "下雨了", "Baby don't go", "走在街上", "Stay with me", "沒有帶傘"]
        let expected = [1: "", 2: "下雨了", 3: "", 4: "走在街上", 5: "", 6: "沒有帶傘"]
        #expect(TranslationParser.match(translation.joined(separator: "\n"), to: request(originals)).texts == expected)
        // One row short: nothing tells which one is missing.
        let short = TranslationParser.match(translation.dropLast().joined(separator: "\n"), to: request(originals))
        #expect(short.texts.isEmpty)
        #expect(short.unplaced.count == 5)
    }

    @Test func doesNotGuessWhenTheCountIsOff() {
        let match = TranslationParser.match("下雨了\n\n走在街上\n沒有帶傘\n明天見", to: request())
        #expect(match.texts.isEmpty)
        #expect(match.unplaced == ["下雨了", "走在街上", "沒有帶傘", "明天見"])
        #expect(TranslationParser.match(" \n ", to: request()) == TranslationParser.Match())
    }

    @Test func pastedTextStaysAsItIs() {
        // No conversion between Simplified and Traditional; the user chose this text.
        let texts = TranslationParser.match(numbered(["- 你在哪里？", "- 我在这里。"]), to: request(["Where are you?", "Here."])).texts
        #expect(texts == [1: "- 你在哪里？", 2: "- 我在这里。"])
        // From Traditional to Simplified, only lines that look the same on screen are left empty.
        let converted = TranslationParser.match(numbered(["爱", "你好"]), to: request(["愛", "你好"], target: "zh-Hans")).texts
        #expect(converted == [1: "爱", 2: ""])
    }
}
