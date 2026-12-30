import Foundation

/// How well a subtitle line was matched against the recognised speech.
public enum LineConfidence: String, Codable, Sendable {
    /// Most of the line was found in the recognised speech.
    case good
    /// Only part of the line was found; timing is approximate.
    case partial
    /// Nothing matched; timing was interpolated from neighbouring lines.
    case interpolated
    /// The line was created or retimed by hand.
    case manual
    /// The line is not from the script: it was transcribed from speech the script does not cover.
    case transcribed

    /// Whether the user should have a look at the line.
    public var needsReview: Bool { self != .good && self != .manual }

    /// A state that only a newer version knows becomes one that asks the user to look.
    public init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .partial
    }
}

public struct SubtitleLine: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var start: Double
    public var end: Double
    public var text: String
    /// Shown together with `text`, usually its translation. Empty when there is none.
    public var secondaryText: String
    public var confidence: LineConfidence

    public init(id: UUID = UUID(), start: Double, end: Double, text: String, secondaryText: String = "",
                confidence: LineConfidence = .manual) {
        self.id = id
        self.start = start
        self.end = end
        self.text = text
        self.secondaryText = secondaryText
        self.confidence = confidence
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        start = try values.decode(Double.self, forKey: .start)
        end = try values.decode(Double.self, forKey: .end)
        text = try values.decode(String.self, forKey: .text)
        secondaryText = try values.decodeIfPresent(String.self, forKey: .secondaryText) ?? ""
        confidence = try values.decodeIfPresent(LineConfidence.self, forKey: .confidence) ?? .partial
    }

    public var duration: Double { max(0, end - start) }

    public var hasSecondaryText: Bool {
        !secondaryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var textKey: String { Self.key(for: text) }

    /// Two lines with the same key say the same thing, whatever their punctuation or spacing.
    static func key(for text: String) -> String {
        let characters = SequenceAligner.comparisonCharacters(text)
        // A line of symbols only, such as "♪", is compared as it is written.
        return characters.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : String(characters)
    }
}

/// Which of the two subtitles to export.
public enum SubtitleTracks: String, CaseIterable, Identifiable, Sendable {
    case both, main, secondary
    public var id: String { rawValue }
}

extension Sequence where Element == SubtitleLine {
    /// The lines as they look with only `tracks` shown. A secondary subtitle shown alone
    /// takes the main one's place.
    public func showing(_ tracks: SubtitleTracks) -> [SubtitleLine] {
        map { line in
            var line = line
            if tracks == .secondary { line.text = line.secondaryText }
            if tracks != .both { line.secondaryText = "" }
            return line
        }
    }
}

/// An editable list of subtitle lines. All editing operations keep lines sorted by start time.
public struct SubtitleDocument: Equatable, Codable, Sendable {
    public static let minimumDuration: Double = 0.1

    public var lines: [SubtitleLine]

    public init(lines: [SubtitleLine] = []) {
        self.lines = lines
    }

    public init(from decoder: Decoder) throws {
        lines = try decoder.container(keyedBy: CodingKeys.self).decode([SubtitleLine].self, forKey: .lines)
        // Lines are found by their id, so each needs one of its own.
        var seen: Set<SubtitleLine.ID> = []
        for i in lines.indices where !seen.insert(lines[i].id).inserted { lines[i].id = UUID() }
    }

    public func index(of id: SubtitleLine.ID) -> Int? {
        lines.firstIndex { $0.id == id }
    }

    /// The line that should be shown at `time`, if any.
    public func line(at time: Double) -> SubtitleLine? {
        lines.last { $0.start <= time && time < $0.end }
    }

    public mutating func setText(_ text: String, for id: SubtitleLine.ID) {
        guard let i = index(of: id) else { return }
        lines[i].text = text
    }

    public mutating func setStart(_ start: Double, for id: SubtitleLine.ID) {
        guard let i = index(of: id) else { return }
        let value = max(0, start)
        lines[i].start = value
        if lines[i].end < value + Self.minimumDuration {
            lines[i].end = value + Self.minimumDuration
        }
        lines[i].confidence = .manual
        sort()
    }

    public mutating func setEnd(_ end: Double, for id: SubtitleLine.ID) {
        guard let i = index(of: id) else { return }
        lines[i].end = max(lines[i].start + Self.minimumDuration, end)
        lines[i].confidence = .manual
    }

    public mutating func nudgeStart(by delta: Double, for id: SubtitleLine.ID) {
        guard let i = index(of: id) else { return }
        setStart(lines[i].start + delta, for: id)
    }

    public mutating func nudgeEnd(by delta: Double, for id: SubtitleLine.ID) {
        guard let i = index(of: id) else { return }
        setEnd(lines[i].end + delta, for: id)
    }

    /// Moves every line by `delta` seconds, clamping at zero.
    public mutating func shiftAll(by delta: Double) {
        for i in lines.indices {
            let duration = lines[i].duration
            lines[i].start = max(0, lines[i].start + delta)
            lines[i].end = lines[i].start + max(duration, Self.minimumDuration)
        }
    }

    /// Inserts an empty line after `id` (or at `time` when `id` is nil). Returns the new line's id.
    @discardableResult
    public mutating func insertLine(after id: SubtitleLine.ID?, at time: Double? = nil, defaultDuration: Double = 2) -> SubtitleLine.ID {
        var start = time ?? 0
        if time == nil, let id, let i = index(of: id) {
            start = lines[i].end
        }
        var end = start + defaultDuration
        if let next = lines.first(where: { $0.start > start }) {
            end = max(start + Self.minimumDuration, min(end, next.start))
        }
        let line = SubtitleLine(start: start, end: end, text: "", confidence: .manual)
        lines.append(line)
        sort()
        return line.id
    }

    /// Adds already timed lines, keeping the list in time order.
    public mutating func insert(_ newLines: [SubtitleLine]) {
        lines.append(contentsOf: newLines)
        sort()
    }

    /// Whether any visible subtitle sits inside `range`.
    public func hasLines(in range: ClosedRange<Double>) -> Bool {
        lines.contains { $0.duration > 0 && range.contains(($0.start + $0.end) / 2) }
    }

    /// Clears the "needs a look" state of a line the user has checked.
    public mutating func markReviewed(_ id: SubtitleLine.ID) {
        guard let i = index(of: id) else { return }
        lines[i].confidence = .manual
    }

    public mutating func delete(_ id: SubtitleLine.ID) {
        lines.removeAll { $0.id == id }
    }

    /// Splits a line in two at a character offset. The split time is proportional to the
    /// text length unless `time` (which must fall inside the line) is given.
    @discardableResult
    public mutating func split(_ id: SubtitleLine.ID, atCharacter offset: Int? = nil, time: Double? = nil) -> SubtitleLine.ID? {
        guard let i = index(of: id) else { return nil }
        let line = lines[i]
        let characters = Array(line.text)
        guard characters.count >= 2 else { return nil }
        let cut = min(max(offset ?? characters.count / 2, 1), characters.count - 1)
        let first = String(characters[..<cut]).trimmingCharacters(in: .whitespaces)
        let second = String(characters[cut...]).trimmingCharacters(in: .whitespaces)
        let secondary = ScriptSegmenter.cut(line.secondaryText, near: Double(cut) / Double(characters.count))

        var splitTime = line.start + line.duration * Double(cut) / Double(characters.count)
        if let time, time > line.start + Self.minimumDuration, time < line.end - Self.minimumDuration {
            splitTime = time
        }
        lines[i].text = first
        lines[i].secondaryText = secondary.0
        lines[i].end = splitTime
        let newLine = SubtitleLine(start: splitTime, end: line.end, text: second, secondaryText: secondary.1, confidence: line.confidence)
        lines.insert(newLine, at: i + 1)
        return newLine.id
    }

    /// Merges a line with the one that follows it.
    public mutating func mergeWithNext(_ id: SubtitleLine.ID) {
        guard let i = index(of: id), i + 1 < lines.count else { return }
        let next = lines[i + 1]
        lines[i].text = ScriptSegmenter.join(lines[i].text, next.text)
        lines[i].secondaryText = ScriptSegmenter.join(lines[i].secondaryText, next.secondaryText)
        lines[i].end = max(lines[i].end, next.end)
        if next.confidence != lines[i].confidence { lines[i].confidence = .manual }
        lines.remove(at: i + 1)
    }

    private mutating func sort() {
        lines.sort { ($0.start, $0.end) < ($1.start, $1.end) }
    }
}

// MARK: - Secondary subtitles

extension SubtitleDocument {
    public var hasSecondaryText: Bool { lines.contains(where: \.hasSecondaryText) }

    public mutating func setSecondaryText(_ text: String, for id: SubtitleLine.ID) {
        setSecondaryTexts([id: text])
    }

    /// Sets several lines at once. Lines are named by id, so a translation that took a while
    /// still lands on the right ones.
    /// - Parameter earlier: leave lines alone whose texts are no longer what they were here.
    public mutating func setSecondaryTexts(_ texts: [SubtitleLine.ID: String], unlessEditedSince earlier: SubtitleDocument? = nil) {
        let before = earlier.map { Dictionary($0.lines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
        for i in lines.indices {
            guard let text = texts[lines[i].id] else { continue }
            if let line = before?[lines[i].id], line.text != lines[i].text || line.secondaryText != lines[i].secondaryText { continue }
            lines[i].secondaryText = text
        }
    }

    /// The other lines with the same main text, e.g. the repeats of a chorus.
    public func linesMatching(_ id: SubtitleLine.ID) -> [SubtitleLine] {
        guard let i = index(of: id) else { return [] }
        let key = lines[i].textKey
        guard !key.isEmpty else { return [] }
        return lines.filter { $0.id != id && $0.textKey == key }
    }

    /// Gives every line with the same main text the secondary text of this one.
    public mutating func copySecondaryTextToMatchingLines(from id: SubtitleLine.ID) {
        guard let i = index(of: id) else { return }
        let text = lines[i].secondaryText
        setSecondaryTexts(Dictionary(uniqueKeysWithValues: linesMatching(id).map { ($0.id, text) }))
    }

    /// Takes over the secondary text of the lines this document shares with `previous`, so
    /// aligning again doesn't lose the translation. Lines are paired by their main text, in order.
    public mutating func carryOverSecondaryText(from previous: SubtitleDocument) {
        guard previous.hasSecondaryText else { return }
        let old = previous.lines.map(\.textKey)
        let new = lines.map(\.textKey)
        // Lines that moved, or a chorus now written out more often, take the translation of the same words.
        let known = Dictionary(
            previous.lines.filter { $0.hasSecondaryText && !$0.textKey.isEmpty }.map { ($0.textKey, $0.secondaryText) },
            uniquingKeysWith: { first, _ in first }
        )
        for i in lines.indices { lines[i].secondaryText = known[new[i]] ?? "" }
        for pair in SequenceAligner.commonElements(old, new) {
            lines[pair.second].secondaryText = previous.lines[pair.first].secondaryText
        }
    }
}
