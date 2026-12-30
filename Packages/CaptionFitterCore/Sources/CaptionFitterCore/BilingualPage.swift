import Foundation

/// Tells which rows are translations of which, on a page that shows a text and its translation.
///
/// The two may alternate line by line or verse by verse, or one may follow the other as a
/// whole. There may be pronunciations between them, titles and remarks around them, and verses
/// that aren't in the subtitles. No fixed pattern covers all of that, so this divides the page
/// into groups, each with some rows of the original and as many rows of their translation, and
/// takes the division that explains the rows best: a row scores 1 where it fits perfectly.
enum BilingualPage {
    struct Row {
        var text: String
        /// Which of the originals this is; nil when the subtitles don't have it.
        var original: Int?
        var fit: Fit
        /// There is an empty row above.
        var startsParagraph: Bool
    }

    /// How well a text fits the language of the translation.
    enum Fit: Int, Comparable {
        /// A script that a translation would hardly be written in.
        case no
        /// Latin letters: a pronunciation, or a word that any translation may leave as it is.
        case latin
        case partly, yes

        static func < (a: Fit, b: Fit) -> Bool { a.rawValue < b.rawValue }

        // Scores for a row that isn't one of the originals.
        fileprivate var asUnknownOriginal: Double { [0, -0.5, -0.5, -2][rawValue] }
        fileprivate var asTranslation: Double { [-2, -1, 0.5, 1][rawValue] }
        fileprivate var asPronunciation: Double { [0.5, 1, 0, -1][rawValue] }
    }

    struct Entry {
        /// The row with the original.
        var row: Int
        /// nil when the page has none, or when it isn't certain which one it is.
        var translation: String?
    }

    /// The originals on the page, from top to bottom.
    /// - Parameter likeliest: picks the translation when there are pronunciations as well.
    static func entries(in rows: [Row], likeliest: ([[String]]) -> Int) -> [Entry] {
        // A page with the translation above its original is the same thing read from the bottom.
        var flipped = Array(rows.reversed())
        for index in flipped.indices {
            flipped[index].startsParagraph = index == 0 || rows[rows.count - index].startsParagraph
        }
        let below = Division.best(of: rows), above = Division.best(of: flipped)
        guard above.score > below.score else { return below.entries(likeliest) }
        return above.entries(likeliest).reversed().map { Entry(row: rows.count - 1 - $0.row, translation: $0.translation) }
    }

    /// Some rows of the original, followed by the same number of rows for each version of them.
    private struct Group {
        var start: Int
        var size: Int
        /// 1 for the translation alone, more if there are pronunciations as well.
        var versions: Int

        var end: Int { start + size * (versions + 1) }
        func rows(ofVersion version: Int) -> Range<Int> { (start + size * (version + 1))..<(start + size * (version + 2)) }
    }

    private struct Division {
        let rows: [Row]
        private(set) var groups: [Group] = []
        private(set) var score = 0.0

        static func best(of rows: [Row]) -> Division {
            // There is the same number of versions on most of a page.
            let divisions = (1...3).map { Division(of: rows, versions: $0) }
            return divisions.reduce(divisions[0]) { $1.score > $0.score ? $1 : $0 }
        }

        private init(of rows: [Row], versions usual: Int) {
            self.rows = rows
            // The best score from each row to the end, and the group that starts there, if any.
            var best = [Double](repeating: 0, count: rows.count + 1)
            var choice = [Group?](repeating: nil, count: rows.count)
            for start in rows.indices.reversed() {
                best[start] = best[start + 1] + scoreAlone(rows[start])
                var originals = 0.0
                for size in stride(from: 1, through: largestGroup(from: start), by: 1) {
                    let row = rows[start + size - 1]
                    originals += row.original != nil ? 1 : row.fit.asUnknownOriginal
                    if originals < -4 { break }
                    guard originals >= 0, canEnd(start, size) else { continue }
                    for (index, versions) in scoreVersions(start, size).enumerated() {
                        let group = Group(start: start, size: size, versions: index + 1)
                        let total = originals + versions + best[group.end] - cost(of: group, usual)
                        if total > best[start] {
                            best[start] = total
                            choice[start] = group
                        }
                    }
                }
            }
            score = best[0]
            var row = 0
            while row < rows.count {
                if let group = choice[row] { groups.append(group) }
                row = choice[row]?.end ?? row + 1
            }
        }

        // MARK: Scores

        /// A row in no group: an original without a translation, a title or a remark. Something
        /// that looks like a translation but has no original is the least likely.
        private func scoreAlone(_ row: Row) -> Double {
            row.original != nil ? 0 : row.fit == .yes ? -1 : -0.5
        }

        /// Few and regular groups are more likely than many different ones.
        private func cost(of group: Group, _ usual: Int) -> Double {
            var cost = group.versions == usual ? 0.25 : 1.25
            if group.size > 1 {
                if !rows[group.start].startsParagraph { cost += 0.5 }
                if group.end < rows.count, !rows[group.end].startsParagraph { cost += 0.5 }
            }
            return cost
        }

        /// A long part starts where the page has a gap or a translation ends. Without this, a
        /// page with the whole original first would take very long.
        private func largestGroup(from start: Int) -> Int {
            let possible = (rows.count - start) / 2
            let isStart = start == 0 || rows[start].startsParagraph || rows[start - 1].original == nil || rows[start - 1].original == rows[start].original
            return isStart ? possible : min(possible, 8)
        }

        /// Whether `size` originals may end here.
        private func canEnd(_ start: Int, _ size: Int) -> Bool {
            let next = rows[start + size]
            return size == 1 || next.startsParagraph || next.original == nil || next.original == rows[start].original
        }

        /// Scores for one version below the originals, for two, and so on, as far as they fit.
        private func scoreVersions(_ start: Int, _ size: Int) -> [Double] {
            var scores: [Double] = []
            // One of the versions is the translation, and the others are pronunciations.
            var withTranslation = -Double.infinity
            var withoutTranslation = 0.0
            for version in 0..<3 {
                let first = start + size * (version + 1)
                guard first + size <= rows.count, let score = scoreVersion(first, of: start, size) else { break }
                withTranslation = max(withTranslation + score.asPronunciation, withoutTranslation + score.asTranslation)
                withoutTranslation += score.asPronunciation
                scores.append(withTranslation)
            }
            return scores
        }

        private func scoreVersion(_ first: Int, of start: Int, _ size: Int) -> (asTranslation: Double, asPronunciation: Double)? {
            var asTranslation = 0.0, asPronunciation = 0.0
            var gaps = 0.0
            var hasGapsInside = false
            var others = 0
            for offset in 0..<size {
                let row = rows[first + offset], original = rows[start + offset]
                if row.original == nil {
                    asTranslation += row.fit.asTranslation
                    asPronunciation += row.fit.asPronunciation
                } else if row.original == original.original {
                    // A refrain may stay as it is.
                    asTranslation += row.fit == .no ? -2 : 1
                    asPronunciation += row.fit == .no ? -1 : 0.5
                } else {
                    asTranslation -= 4
                    asPronunciation -= 4
                    others += 1
                    if others > 4 + min(size / 16, 8) { return nil }
                }
                // Both have their empty rows in the same places.
                if offset > 0 {
                    if row.startsParagraph != original.startsParagraph { gaps += 1.5 }
                    hasGapsInside = hasGapsInside || original.startsParagraph
                }
            }
            // An empty row keeps a line and its translation apart. Parts that have some of
            // their own need one between them, though.
            if size == 1, rows[first].startsParagraph { gaps += 1.5 }
            if hasGapsInside, !rows[first].startsParagraph { gaps += 2 }
            return (asTranslation - gaps, asPronunciation - gaps)
        }

        // MARK: Result

        func entries(_ likeliest: ([[String]]) -> Int) -> [Entry] {
            // The translation is the same one of the versions on the whole page.
            var version: [Int: Int] = [:]
            for count in Set(groups.map(\.versions)) where count > 1 {
                let groups = groups.filter { $0.versions == count }
                version[count] = likeliest((0..<count).map { version in
                    groups.flatMap { $0.rows(ofVersion: version) }.map { rows[$0].text }
                })
            }
            var isAlone = [Bool](repeating: true, count: rows.count)
            for group in groups {
                for row in group.start..<group.end { isAlone[row] = false }
            }
            let pairs = groups.filter { $0.size == 1 }
            let verses = groups.filter { $0.size > 1 }
            let isSpacedOut = pairs.count { rows[$0.start + 1].startsParagraph } * 2 >= pairs.count

            func followsOriginal(_ group: Group) -> Bool {
                group.start > 0 && isAlone[group.start - 1] && rows[group.start - 1].original != nil
            }
            // With the whole original first, one row more or less moves all of the translation.
            let isUncertain = verses.count(where: followsOriginal) * 2 > verses.count

            /// Rows that stay as they are show whether the translation keeps pace with the original.
            func isOutOfStep(_ group: Group) -> Bool {
                let kept = group.rows(ofVersion: version[group.versions] ?? 0).enumerated().filter { rows[$0.element].original != nil }
                let inPlace = kept.count { rows[$0.element].original == rows[group.start + $0.offset].original }
                return kept.count > 2 * inPlace
            }

            /// Whether rows next to the group leave open which translation belongs to which original.
            func isDoubtful(_ group: Group) -> Bool {
                let isAfterOriginal = followsOriginal(group) && (!rows[group.start].startsParagraph || group.size > 1 && isUncertain)
                if group.size > 1 {
                    // A verse that is a row longer or shorter than its translation.
                    return isAfterOriginal || isOutOfStep(group) || group.end < rows.count && !rows[group.end].startsParagraph
                        && isAlone[group.end] && rows[group.end].original == nil
                }
                // A remark after the last line isn't its translation, unless every one is that far away.
                let isFarAway = rows[group.start + 1].startsParagraph
                return isFarAway && !isSpacedOut || isAfterOriginal && (isFarAway || verses.count > pairs.count)
            }

            let doubtful = groups.map(isDoubtful)
            /// Pairs right next to a doubtful verse are probably a part of it.
            func isPartOfDoubtful(_ index: Int) -> Bool {
                guard groups[index].size == 1 else { return false }
                let group = groups[index]
                let previous = index > 0 && doubtful[index - 1] && groups[index - 1].size > 1
                    && groups[index - 1].end == group.start && !rows[group.start].startsParagraph
                let next = index + 1 < groups.count && doubtful[index + 1] && groups[index + 1].size > 1
                    && group.end == groups[index + 1].start && !rows[group.end].startsParagraph
                return previous || next
            }

            var entries: [Entry] = []
            var row = 0
            for (index, group) in groups.enumerated() {
                entries += (row..<group.start).filter { rows[$0].original != nil }.map { Entry(row: $0) }
                let isCertain = !doubtful[index] && !isPartOfDoubtful(index)
                entries += (0..<group.size).map { offset in
                    let original = group.start + offset
                    guard isCertain else { return Entry(row: original) }
                    let versions = (0..<group.versions).map { group.rows(ofVersion: $0).lowerBound + offset }
                    var translation = versions[version[group.versions] ?? 0]
                    // Where the pronunciation is the same as the original, the translation may be on the other side.
                    if rows[translation].original != nil, let better = versions.first(where: { rows[$0].original == nil && rows[$0].fit == .yes }) {
                        translation = better
                    }
                    return Entry(row: original, translation: rows[translation].text)
                }
                row = group.end
            }
            return entries + (row..<rows.count).filter { rows[$0].original != nil }.map { Entry(row: $0) }
        }
    }
}
