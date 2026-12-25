import Foundation
import NaturalLanguage

/// Fits a pasted translation to the subtitle lines.
///
/// There are three ways to read what people paste: by number, as in an AI's answer; next to the
/// original, as on many web pages; and in order, when there is only the translation. Each of
/// them gives up when the text doesn't bear it out, and the one that places the most lines is
/// used. None of them guesses, because a translation on the wrong line is easy to overlook.
public enum TranslationParser {
    public struct Match: Equatable, Sendable {
        /// Translations by line number, for the lines that need one. Empty where the
        /// translation only repeats the original.
        public var texts: [Int: String] = [:]
        /// The rows that were found, when nothing tells which line each of them belongs to.
        public var unplaced: [String] = []

        public init(texts: [Int: String] = [:], unplaced: [String] = []) {
            self.texts = texts
            self.unplaced = unplaced
        }
    }

    public static func match(_ pasted: String, to request: TranslationRequest) -> Match {
        let text = pasted
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "[\\u200B\\uFEFF]", with: "", options: .regularExpression)
        let reader = Reader(request)

        // An answer to our prompt has notes first and the translation in a code block, or in
        // several when it was given in parts.
        let blocks = codeBlocks(in: text)
        var sections = Array(blocks.reversed())
        if blocks.count > 1 { sections.append(blocks.joined(separator: "\n\n")) }
        var pages = sections.map(Page.init)
        var texts = pages.map(reader.place).longest
        // A block with few of the lines may hold something else, such as alternatives.
        if texts.count * 2 < reader.wanted.count {
            let page = Page(text)
            pages.append(page)
            texts = [texts, reader.place(page)].longest
        }
        // The original on its own is no translation.
        guard texts.values.allSatisfy(\.isEmpty) else { return Match(texts: texts) }
        return Match(unplaced: pages.lazy.map(\.lines).first { !$0.isEmpty }?.map { $0.joined(separator: " ") } ?? [])
    }

    private static func codeBlocks(in text: String) -> [String] {
        var blocks: [String] = []
        var current: [Substring]?
        for row in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if isFence(row) {
                if let rows = current { blocks.append(rows.joined(separator: "\n")) }
                current = current == nil ? [] : nil
            } else {
                current?.append(row)
            }
        }
        // An answer that was cut off has no closing fence.
        if let rows = current { blocks.append(rows.joined(separator: "\n")) }
        return blocks
    }

    fileprivate static func isFence(_ row: Substring) -> Bool {
        row.drop { $0.isWhitespace }.hasPrefix("```")
    }
}

private extension [[Int: String]] {
    /// The first one of those with the most lines.
    var longest: [Int: String] { self.max { $0.count < $1.count } ?? [:] }
}

// MARK: - Reading rows

/// The rows of a pasted text, without timing and Markdown.
private struct Page {
    struct Row {
        /// The columns of a table are separated by tabs.
        var text: String
        /// There is an empty row above.
        var startsParagraph: Bool

        var cells: [String] {
            text.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }

    var rows: [Row] = []
    /// What may stand for one subtitle: a row, or the rows that are shown together in an SRT file.
    var lines: [[String]] = []
    /// Numbers in SRT and LRC files belong to the text; a translation is found by its place.
    var isTimed = false

    init(_ text: String) {
        if text.contains("-->") {
            let subtitles = SRTWriter.parse(text).map { $0.text.components(separatedBy: "\n") }
            if !subtitles.isEmpty {
                for texts in subtitles { add(texts) }
                lines = subtitles
                isTimed = true
                return
            }
        }
        if let texts = Self.withoutTimeTags(text) {
            add(texts)
            isTimed = true
        } else {
            add(text.split(separator: "\n", omittingEmptySubsequences: false).filter { !TranslationParser.isFence($0) }.map(Self.plain))
            // A dash can also mark a change of speaker, so it only goes when every row has one.
            if rows.allSatisfy({ $0.text.prefixMatch(of: Pattern.bullet) != nil }) {
                for index in rows.indices { rows[index].text.replace(Pattern.bullet, with: "") }
            }
        }
        lines = rows.flatMap { $0.cells.map { [$0] } }
    }

    private mutating func add(_ texts: [String]) {
        var startsParagraph = true
        for text in texts {
            if !text.isEmpty { rows.append(Row(text: text, startsParagraph: startsParagraph)) }
            startsParagraph = text.isEmpty
        }
    }

    /// The rows of an LRC file; nil for other texts, which may mention a time as well.
    private static func withoutTimeTags(_ text: String) -> [String]? {
        guard LyricsCleaner.isLRC(text) else { return nil }
        let rows = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.wholeMatch(of: Pattern.metadata) == nil }
        let filled = rows.filter { !$0.isEmpty }
        let tagged = filled.count { $0.prefixMatch(of: Pattern.timeTags) != nil }
        guard tagged * 2 >= filled.count else { return nil }
        if tagged == filled.count { return LyricsCleaner.parseLRC(text).map(\.text) }
        // Only the originals have a time, and their translations are below them.
        return rows.map { $0.replacing(Pattern.timeTags, with: "") }
    }

    private static func plain(_ row: Substring) -> String {
        var row = row.trimmingCharacters(in: .whitespaces)
        if row.hasPrefix("|") {
            // A table: one cell per column. The row of dashes under its header says nothing.
            let cells = row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            row = cells.allSatisfy { $0.allSatisfy { "-:".contains($0) } } ? "" : cells.joined(separator: "\t")
        }
        return row
            .replacingOccurrences(of: "**", with: "")
            .replacing(Pattern.quoteOrArrow, with: "")
            .replacing(Pattern.italics) { "\($0.1)" }
            .replacing(Pattern.escapedNumber) { "\($0.1)\($0.2)" }
    }
}

/// Kept here because a regular expression is compiled each time it is written out in a function.
private enum Pattern {
    nonisolated(unsafe) static let bullet = #/^[-*•]\s+/#
    nonisolated(unsafe) static let quoteOrArrow = #/^(?:>\s*)?(?:(?:→|⇒|->|=>)\s*)?/#
    nonisolated(unsafe) static let italics = #/^\*([^\s*].*)\*$/#
    nonisolated(unsafe) static let escapedNumber = #/^(\d+)\\([.)])/#
    nonisolated(unsafe) static let timeTags = #/^(?:\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]\s*)+/#
    nonisolated(unsafe) static let metadata = #/\[[A-Za-z#]+:.*\]/#
    /// `12. text`, `12) text`, `[12] text`, `12、text`, `12: text`, or a number in a column of its own.
    nonisolated(unsafe) static let numbered =
        #/^(?:[-*•]\s+)?(?:[(\[（［【]\s*(\d{1,4})\s*[)\]）］】]\s*[.．、:：]?|(\d{1,4})\s*(?:[.．:：](?!\d)|[、)）\t]))\s*(.*)$/#
}

// MARK: - Placing rows

private struct Reader {
    typealias Line = TranslationRequest.Line
    typealias Fit = BilingualPage.Fit

    let request: TranslationRequest
    let wanted: [Line]
    /// By line number, like `keys`.
    private let lines: [Int: Line]
    private let keys: [Int: String]
    /// What the lines say, each once, with an index for it.
    private let originals: [String: Int]
    private let isIntoChinese: Bool
    private let recognizer = NLLanguageRecognizer()

    init(_ request: TranslationRequest) {
        self.request = request
        wanted = request.wanted
        lines = Dictionary(uniqueKeysWithValues: request.lines.map { ($0.number, $0) })
        let isIntoChinese = ["zh-Hant", "zh-Hans"].contains(request.target.id)
        self.isIntoChinese = isIntoChinese
        keys = Dictionary(uniqueKeysWithValues: request.lines.map { ($0.number, Self.key($0.text, isIntoChinese)) })
        originals = Dictionary(uniqueKeysWithValues: Set(keys.values).enumerated().map { ($0.element, $0.offset) })
    }

    /// Translations by line number, for the lines that need one.
    func place(_ page: Page) -> [Int: String] {
        let lists = page.isTimed ? NumberedLists() : NumberedLists(page.rows, lines, isSame: isSame)
        let byNumber = placeByNumber(lists)
        var readings = [byNumber, placeBesideOriginal(page)]
        // The other rows of a numbered answer are notes.
        if byNumber.isEmpty {
            // Subtitles that show the original as well aren't only the translation.
            let isMixed = page.lines.contains { $0.count > 1 && $0.contains(where: isOriginal) }
            if !isMixed { readings.append(placeInOrder(page.lines.map { $0.reduce("", ScriptSegmenter.join) })) }
            if !lists.lists.isEmpty { readings.append(placeInOrder(lists.others)) }
        }
        return readings.map { $0.isEmpty ? [:] : request.completed($0) }.longest
    }

    // MARK: Comparing

    /// Equal for texts that say the same thing. Traditional and Simplified Chinese do, unless
    /// one may be the translation of the other.
    private static func key(_ text: String, _ isIntoChinese: Bool) -> String {
        String(SequenceAligner.comparisonCharacters(text, unifyingChinese: !isIntoChinese))
    }

    private func key(_ text: String) -> String { Self.key(text, isIntoChinese) }
    private func isOriginal(_ text: String) -> Bool { originals[key(text)] != nil }
    private func isSame(_ text: String, _ line: Line) -> Bool { key(text) == keys[line.number] }
    private func originalBehindNumber(_ text: String) -> String? { NumberedLists.split(text).map(\.text).flatMap { isOriginal($0) ? $0 : nil } }

    /// Originals are often written a little differently on a page: at least 70% of the
    /// characters are the same, in the same order.
    private static func isSimilar(_ a: String, _ b: String, atLeast percent: Int = 70) -> Bool {
        let a = Array(a.unicodeScalars), b = Array(b.unicodeScalars)
        let needed = max(1, (max(a.count, b.count) * percent + 99) / 100)
        guard min(a.count, b.count) >= needed else { return false }
        var lengths = [Int](repeating: 0, count: b.count + 1)
        for character in a {
            var diagonal = 0
            for index in b.indices {
                let above = lengths[index + 1]
                lengths[index + 1] = character == b[index] ? diagonal + 1 : max(above, lengths[index])
                diagonal = above
            }
        }
        return lengths[b.count] >= needed
    }

    /// What comes after the original in a row that starts with it; nil when it doesn't.
    private func remainder(of row: String, after original: String) -> String? {
        let start = key(original)
        guard !start.isEmpty, key(row).hasPrefix(start) else { return nil }
        var letters = start.count
        var index = row.startIndex
        while index < row.endIndex, letters > 0 {
            if row[index].isLetter || row[index].isNumber { letters -= 1 }
            index = row.index(after: index)
        }
        // "Rain" is not the beginning of "Rainbow".
        guard index == row.endIndex || !(row[index].isLetter || row[index].isNumber) else { return nil }
        let marks = CharacterSet(charactersIn: "/／|｜→⇒=＝>-–—:：.。,，!！?？、~～…")
        var rest = row[index...].trimmingCharacters(in: .whitespaces.union(marks))
        for (open, close) in [("(", ")"), ("（", "）")] where rest.hasPrefix(open) && rest.hasSuffix(close) {
            rest = String(rest.dropFirst().dropLast())
        }
        return rest
    }

    private func fit(_ text: String) -> Fit {
        var han = false, kana = false, hangul = false, other = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3041...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9D: kana = true
            case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: hangul = true
            case 0x3005...0x3007, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: han = true
            default: if scalar.properties.isAlphabetic { other = true }
            }
        }
        guard han || kana || hangul else {
            guard request.target.isWrittenInLatinLetters, other else { return .latin }
            // Most pronunciations are written in Latin letters as well.
            let likelihood = likelihood(ofLatin: text)
            return likelihood > 0.5 ? .yes : likelihood > 0.1 ? .partly : .latin
        }
        switch request.target.id {
        case "zh-Hant", "zh-Hans": return han && !kana && !hangul ? .yes : .no
        case "ja": return kana ? .yes : han ? .partly : .no
        case "ko": return hangul ? .yes : .no
        default: return other ? .partly : .no
        }
    }

    /// How likely the texts are the translation rather than notes or a pronunciation, 0...1.
    private func likelihood(of texts: [String]) -> Double {
        if request.target.isWrittenInLatinLetters { return likelihood(ofLatin: texts.joined(separator: "\n")) }
        return Double(texts.count { fit($0) >= .partly }) / Double(max(1, texts.count))
    }

    private func likelihood(ofLatin text: String) -> Double {
        recognizer.reset()
        recognizer.processString(text)
        return recognizer.languageHypotheses(withMaximum: 10)[NLLanguage(request.target.id)] ?? 0
    }

    /// The translation among the texts next to an original, which may include its pronunciation.
    private func likeliest(of texts: [String]) -> String? {
        let fits = texts.map(fit)
        let candidates = texts.indices.filter { fits[$0] == fits.max() }.map { texts[$0] }
        guard candidates.count > 1, request.target.isWrittenInLatinLetters else { return candidates.first }
        return candidates.max { likelihood(of: [$0]) < likelihood(of: [$1]) }
    }

    // MARK: By number

    private struct NumberedReading {
        var texts: [Int: String] = [:]
        /// How many lines get a translation, less when the list has other numbers as well.
        var worth = 0.0
        var looksLikeNotes = false
        /// Rows below an item that aren't used.
        var rowsLeftOver = 0
    }

    private func placeByNumber(_ page: NumberedLists) -> [Int: String] {
        var readings = page.lists.compactMap { list -> NumberedReading? in
            let numbers = list.map(\.number)
            guard numbers == Array(1...max(1, list.count)) else { return read(list, on: numbers.map { lines[$0] }) }
            // A part that comes up again may be left out, and then the numbers are not those of the lines.
            let rows = Set(list.map { key($0.texts[0]) })
            for lines in [request.lines, wanted].map(firstOfEach) where lines.count == list.count && rows.count == list.count {
                if let reading = read(list, on: lines) { return reading }
            }
            // The lines that were missing may be numbered from 1 again.
            let byNumber = read(list, on: numbers.map { lines[$0] })
            guard list.count == wanted.count, let inOrder = read(list, on: wanted) else { return byNumber }
            return inOrder.worth > byNumber?.worth ?? 0 ? inOrder : byNumber
        }
        // Every verse may start at 1.
        let all = page.lists.flatMap { $0 }
        if page.lists.count > 1, all.count == wanted.count, page.lists.allSatisfy({ $0.map(\.number) == Array(1...$0.count) }),
           Set(readings.map(\.looksLikeNotes)).count == 1, let reading = read(all, on: wanted) {
            readings = [reading]
        }

        // Notes may be numbered as well. They are sentences, and a translation has no full stops at the end.
        guard let most = readings.map(\.worth).max(), most > 0 else { return [:] }
        var rivals = readings.filter { $0.worth >= 0.8 * most }
        if rivals.count > 1 { rivals.removeAll(where: \.looksLikeNotes) }
        guard rivals.count == 1, let reading = rivals.first else { return [:] }

        // A list with few of the lines is only the translation if there isn't much else.
        let covered = wanted.count { reading.texts[$0.number] != nil }
        let isComplete = covered * 10 >= wanted.count * 9 && !(reading.looksLikeNotes && page.others.count >= wanted.count)
        return isComplete || reading.texts.count > page.others.count + reading.rowsLeftOver ? reading.texts : [:]
    }

    /// - Parameter lines: the line for each item.
    private func read(_ items: [NumberedLists.Item], on lines: [Line?]) -> NumberedReading? {
        let contents = zip(items, lines).map { item, line in line.map { content(of: item, for: $0) } }
        // An item may start with the original, or be nothing but a line that stays the same.
        let withOriginal = contents.count { if case .besideOriginal? = $0 { true } else { false } }
        let withoutOriginal = contents.count { if case .translation? = $0 { true } else { false } }
        guard withOriginal + withoutOriginal > 0 else { return nil }

        var reading = NumberedReading()
        var strays = 0
        for case let (line?, content?) in zip(lines, contents) {
            switch content {
            case .besideOriginal(let translation, let wholeRow):
                reading.texts[line.number] = withOriginal >= withoutOriginal ? translation : wholeRow
            case .original:
                if withOriginal <= withoutOriginal { reading.texts[line.number] = line.text }
            case .translation(let text, let rowsBelow):
                reading.texts[line.number] = text
                reading.rowsLeftOver += rowsBelow
                if isOriginal(text) { strays += 1 }
            }
        }
        // With the originals of other lines in it, the list has numbers of its own.
        guard strays * 4 <= items.count else { return nil }
        let translated = request.lines.compactMap { line in reading.texts[line.number].map { (line: line, text: $0) } }
        guard translated.count == request.lines.count || !isContradictory(translated) else { return nil }

        let covered = Double(wanted.count { reading.texts[$0.number] != nil })
        reading.worth = covered * covered / Double(items.count) * (0.5 + 0.5 * likelihood(of: translated.map(\.text)))
        reading.looksLikeNotes = translated.count { Self.endsSentence($0.text) && !Self.endsSentence($0.line.text) } * 2 > translated.count
        return reading
    }

    /// Lines that come up again mostly have the same translation. If they don't, the numbers
    /// aren't those of the lines.
    private func isContradictory(_ translated: [(line: Line, text: String)]) -> Bool {
        var first: [String: String] = [:]
        var same = 0, different = 0
        for (line, text) in translated {
            let original = keys[line.number] ?? ""
            if let other = first[original] {
                if other == key(text) { same += 1 } else { different += 1 }
            } else {
                first[original] = key(text)
            }
        }
        return different > 1 && different > same
    }

    private enum Content {
        case translation(String, rowsBelow: Int)
        case besideOriginal(String, wholeRow: String)
        case original
    }

    private func content(of item: NumberedLists.Item, for line: Line) -> Content {
        let texts = item.texts
        for (index, text) in texts.enumerated() {
            guard let rest = remainder(of: text, after: line.text) ?? (texts.count > 1 && isVariant(text, line) ? "" : nil) else { continue }
            if !rest.isEmpty { return .besideOriginal(rest, wholeRow: text) }
            // Rows below an original are often marked with a dash.
            var others = texts
            others.remove(at: index)
            guard let translation = likeliest(of: others) else { return .original }
            return .besideOriginal(translation.replacing(Pattern.bullet, with: ""), wholeRow: text)
        }
        // Rows below the first are remarks, unless only they are in the right language.
        let fits = texts.map(fit)
        let index = fits.firstIndex(of: fits.max() ?? .no) ?? 0
        return .translation(texts[index], rowsBelow: texts.count - 1 - index)
    }

    private func isVariant(_ text: String, _ line: Line) -> Bool {
        fit(text) == fit(line.text) && Self.isSimilar(key(text), keys[line.number] ?? "")
    }

    private static func endsSentence(_ text: String) -> Bool {
        text.hasSuffix("。") || text.hasSuffix(".") && !text.hasSuffix("..")
    }

    // MARK: Next to the original

    private func placeBesideOriginal(_ page: Page) -> [Int: String] {
        // In an SRT file, the rows that are shown together belong together.
        if page.isTimed, page.lines.contains(where: { $0.count > 1 }), page.lines.count(where: { !$0.contains(where: isOriginal) }) * 4 <= page.lines.count {
            return read(page.rows, isTimed: true, entries: entriesByParagraph)
        }
        let cells = cells(of: page.rows)
        var splits = 0
        // The two may also be on one row, such as "雨が降る / 下雨了".
        let halves = cells.flatMap { cell -> [Page.Row] in
            guard let (original, rest) = split(cell.text) else { return [cell] }
            splits += 1
            return [Page.Row(text: original, startsParagraph: true), Page.Row(text: rest, startsParagraph: false)]
        }
        return [cells, splits > 0 ? halves : []].map { read($0, isTimed: page.isTimed, entries: entriesByLayout) }.longest
    }

    /// The rows without numbers, and with the cells of a table below each other.
    private func cells(of rows: [Page.Row]) -> [Page.Row] {
        // The numbers belong to the text when the subtitles have them as well.
        let numbered = rows.map { NumberedLists.split($0.text)?.text }
        let balance = zip(rows, numbered).reduce(0) { balance, row in
            guard let text = row.1 else { return balance }
            return balance + (isOriginal(row.0.text) ? -1 : text.components(separatedBy: "\t").contains(where: isOriginal) ? 1 : 0)
        }
        // Empty rows between all of them say nothing.
        let isSpacedOut = rows.allSatisfy(\.startsParagraph)

        var cells: [Page.Row] = []
        var isBelowTable = false
        for (row, text) in zip(rows, numbered) {
            let withoutNumber = balance > 0 ? text : nil
            let texts = Page.Row(text: withoutNumber ?? row.text, startsParagraph: false).cells
            let startsParagraph = row.startsParagraph && !isSpacedOut || withoutNumber != nil || texts.count > 1 || isBelowTable
            for (index, text) in texts.enumerated() {
                cells.append(Page.Row(text: text, startsParagraph: index == 0 && startsParagraph))
            }
            isBelowTable = texts.count > 1
        }
        return cells
    }

    /// Cuts a row that starts with an original in two.
    private func split(_ row: String) -> (original: String, rest: String)? {
        let key = key(row)
        guard originals[key] == nil else { return nil }
        for length in stride(from: key.count - 1, through: 1, by: -1) {
            let start = String(key.prefix(length))
            if originals[start] != nil, let rest = remainder(of: row, after: start), !rest.isEmpty { return (start, rest) }
        }
        return nil
    }

    private func entriesByLayout(_ rows: [BilingualPage.Row]) -> [BilingualPage.Entry] {
        BilingualPage.entries(in: rows) { versions in
            let likelihoods = versions.map(likelihood)
            return likelihoods.firstIndex(of: likelihoods.max() ?? 0) ?? 0
        }
    }

    private func entriesByParagraph(_ rows: [BilingualPage.Row]) -> [BilingualPage.Entry] {
        let starts = rows.indices.filter { rows[$0].startsParagraph }
        return zip(starts, starts.dropFirst() + [rows.count]).compactMap { start, end in
            guard let original = (start..<end).first(where: { rows[$0].original != nil }) else { return nil }
            return BilingualPage.Entry(row: original, translation: likeliest(of: (start..<end).filter { $0 != original }.map { rows[$0].text }))
        }
    }

    private func read(_ cells: [Page.Row], isTimed: Bool, entries: ([BilingualPage.Row]) -> [BilingualPage.Entry]) -> [Int: String] {
        var rows: [BilingualPage.Row] = []
        var keys: [String] = []
        var startsParagraph = true
        for cell in cells {
            startsParagraph = startsParagraph || cell.startsParagraph
            let key = key(cell.text)
            guard originals[key] != nil || !key.isEmpty && !LyricsCleaner.isLabel(cell.text) else { continue }
            rows.append(BilingualPage.Row(text: cell.text, original: originals[key], fit: fit(cell.text), startsParagraph: startsParagraph))
            keys.append(key)
            startsParagraph = false
        }
        guard rows.contains(where: { $0.original != nil }), rows.contains(where: { $0.original == nil }) else { return [:] }
        findVariants(in: &rows, keys)

        let entries = entries(rows)
        let lines = request.lines.map { originals[self.keys[$0.number] ?? ""] }
        var pairs = SequenceAligner.commonElements(entries.enumerated().map { rows[$0.element.row].original ?? -1 - $0.offset }, lines.map { $0 ?? .max })
            .map { (entry: $0.first, line: $0.second) }
        pairs = withVariants(pairs, entries.map { rows[$0.row].original == nil ? keys[$0.row] : nil })
        guard isBilingual(rows, pairs.map { (entries[$0.entry].row, $0.line) }) else { return [:] }

        // Lines that are elsewhere on the page, or fewer times, take the translation of the same words.
        var translations: [Int: String] = [:]
        for entry in entries {
            guard let original = rows[entry.row].original, let text = entry.translation else { continue }
            translations[original] = translations[original] ?? text
        }
        // If most of the originals have none, the page is something else, or a row is missing.
        guard isTimed || Set(entries.compactMap { rows[$0.row].original }).count <= 2 * translations.count else { return [:] }
        var texts: [Int: String] = [:]
        for (line, original) in zip(request.lines, lines) { texts[line.number] = original.flatMap { translations[$0] } }
        for pair in pairs { if let text = entries[pair.entry].translation { texts[request.lines[pair.line].number] = text } }
        return texts
    }

    /// Looks for lines that aren't on the page as they are among the rows that aren't known.
    private func findVariants(in rows: inout [BilingualPage.Row], _ keys: [String]) {
        let onPage = Set(rows.compactMap(\.original))
        let missing = originals.filter { !onPage.contains($0.value) }.map { (key: $0.key, index: $0.value, fit: fit($0.key)) }
        guard rows.count * missing.count <= 400_000 else { return }
        for index in rows.indices where rows[index].original == nil {
            rows[index].original = missing.first { $0.fit == rows[index].fit && Self.isSimilar(keys[index], $0.key) }?.index
        }
    }

    /// Adds the pairs that only their place tells: between two lines that were found.
    /// - Parameter unknown: the key of each entry whose original the subtitles don't have.
    private func withVariants(_ pairs: [(entry: Int, line: Int)], _ unknown: [String?]) -> [(entry: Int, line: Int)] {
        var result: [(entry: Int, line: Int)] = []
        var entry = 0, line = 0
        for next in pairs + [(unknown.count, request.lines.count)] {
            let candidates = (entry..<next.entry).filter { unknown[$0] != nil }
            // As many as are missing need not look as much alike.
            let percent = candidates.count == next.line - line ? 30 : 70
            for candidate in candidates {
                guard let found = (line..<next.line).first(where: {
                    Self.isSimilar(unknown[candidate] ?? "", keys[request.lines[$0].number] ?? "", atLeast: percent)
                }) else { continue }
                result.append((candidate, found))
                line = found + 1
            }
            if next.entry < unknown.count { result.append(next) }
            (entry, line) = (next.entry + 1, next.line + 1)
        }
        return result
    }

    /// A translation on its own may have originals in it as well, such as an English refrain.
    private func isBilingual(_ rows: [BilingualPage.Row], _ found: [(row: Int, line: Int)]) -> Bool {
        // It wouldn't leave lines in a script of their own as they are.
        if found.count(where: { rows[$0.row].fit == .no }) * 2 > found.count { return true }
        // Its other rows are the lines in between, so there are no more of them.
        var row = -1, line = -1
        var others = 0, surplus = 0
        for next in found + [(rows.count, request.lines.count)] {
            let count = next.row - row - 1
            others += count
            surplus += max(0, count - (next.line - line - 1))
            (row, line) = next
        }
        return surplus * 2 > others
    }

    // MARK: In order

    /// Only when the number of rows fits: guessing would shift every line after the first gap.
    private func placeInOrder(_ texts: [String]) -> [Int: String] {
        let withWords = texts.filter { !key($0).isEmpty }
        for texts in [texts, withWords, withWords.filter { !LyricsCleaner.isLabel($0) }] where !texts.isEmpty {
            let rowKeys = texts.map { key(originalBehindNumber($0) ?? $0) }
            var lineups = [request.lines, wanted]
            // A repeated part is often translated only once. Then no row comes up twice.
            if Set(rowKeys).count == rowKeys.count { lineups += lineups.map(firstOfEach) }
            for lines in lineups where lines.count == texts.count {
                let lineKeys = lines.map { keys[$0.number] ?? "" }
                let isUnchanged = zip(rowKeys, lineKeys).map { $0 == $1 }
                // Rows that stay as they are have to be on their own line, and a translation
                // hardly leaves any in another script.
                guard SequenceAligner.commonElements(rowKeys, lineKeys).count <= isUnchanged.count(where: \.self),
                      zip(texts, isUnchanged).count(where: { $1 && fit($0) == .no }) * 4 < texts.count,
                      !isHalfOriginal(rowKeys, isUnchanged) else { continue }
                return Dictionary(uniqueKeysWithValues: zip(lines.map(\.number), texts))
            }
        }
        return [:]
    }

    /// Whether one half of the rows is the original: probably a page with a part of the lines
    /// and the translation of this part.
    private func isHalfOriginal(_ rows: [String], _ isUnchanged: [Bool]) -> Bool {
        let half = rows.count / 2
        return [rows.indices.prefix(half), rows.indices.suffix(half)].contains { part in
            part.allSatisfy { isUnchanged[$0] } && Set(part.map { rows[$0] }).count > 2
        }
    }

    private func firstOfEach(_ lines: [Line]) -> [Line] {
        var seen: Set<String> = []
        return lines.filter { seen.insert(keys[$0.number] ?? "").inserted }
    }
}

// MARK: - Numbered lists

private struct NumberedLists {
    struct Item {
        var number: Int
        /// The cells of the row the number is on, then the rows right below it.
        var texts: [String]
    }

    var lists: [[Item]] = []
    /// The rows that aren't part of a list.
    var others: [String] = []

    init() {}

    init(_ rows: [Page.Row], _ lines: [Int: TranslationRequest.Line], isSame: (String, TranslationRequest.Line) -> Bool) {
        var isBelowItem = false
        for row in rows {
            if row.startsParagraph { isBelowItem = false }
            if let (number, text) = Self.split(row.text) {
                let texts = Page.Row(text: text, startsParagraph: false).cells
                let last = lists.last?.last
                if isBelowItem, last?.number == number, let line = lines[number], last?.texts.count == 1,
                   last?.texts.contains(where: { isSame($0, line) }) != texts.contains(where: { isSame($0, line) }) {
                    // The original and its translation have the same number.
                    lists[lists.count - 1][lists[lists.count - 1].count - 1].texts += texts
                } else if let last, number > last.number {
                    lists[lists.count - 1].append(Item(number: number, texts: texts))
                } else {
                    // Numbers going down again start a new list. Its title is no use on its own.
                    if let title = others.last, title.hasSuffix("：") || title.hasSuffix(":") { others.removeLast() }
                    lists.append([Item(number: number, texts: texts)])
                }
                isBelowItem = true
            } else if isBelowItem {
                lists[lists.count - 1][lists[lists.count - 1].count - 1].texts += row.cells
            } else {
                others += row.cells
            }
        }
        for index in lists.indices { lists[index].removeAll(where: \.texts.isEmpty) }
        lists.removeAll(where: \.isEmpty)
        joinContinued(lines)
    }

    /// An answer that was cut off and continued has some of its last lines twice.
    private mutating func joinContinued(_ lines: [Int: TranslationRequest.Line]) {
        var index = 1
        while index < lists.count {
            let list = lists[index - 1], next = lists[index]
            if next[0].number > list[0].number, next[0].number <= list[list.count - 1].number, next[next.count - 1].number > list[list.count - 1].number,
               list.allSatisfy({ lines[$0.number]?.needsTranslation == true }) {
                lists[index - 1] = list.filter { $0.number < next[0].number } + next
                lists.remove(at: index)
            } else {
                index += 1
            }
        }
    }

    static func split(_ row: String) -> (number: Int, text: String)? {
        guard let match = row.wholeMatch(of: Pattern.numbered), let digits = match.1 ?? match.2 else { return nil }
        return (digits.reduce(0) { $0 * 10 + ($1.wholeNumberValue ?? 0) }, String(match.3))
    }
}

extension SpeechLanguage {
    /// Not quite right for languages such as Russian, but those need no distinction either.
    var isWrittenInLatinLetters: Bool { !["zh-Hant", "zh-Hans", "yue", "ja", "ko"].contains(id) }
}
