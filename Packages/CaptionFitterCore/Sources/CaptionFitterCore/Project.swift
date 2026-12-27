import Foundation

// What a project consists of. Other versions of the app read and write the same files, so
// decoding is forgiving: a field that isn't there gets its default, and a choice this version
// doesn't know becomes an ordinary one. Only what every version writes has to be there.

/// Where the text of the subtitles comes from.
public enum ScriptSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case paste, transcribe, lyrics

    public var id: String { rawValue }

    public init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .paste
    }
}

/// Everything a project brings back when it is opened, except the video itself.
public struct ProjectContent: Equatable, Codable, Sendable {
    // MARK: Transcript

    public var languageID = SpeechLanguage.default.id
    public var source = ScriptSource.paste
    public var pastedScript = ""
    public var autoWrap = false
    public var maxLineWidth = 16.0
    public var trackName = ""
    public var artistName = ""
    /// The version that was chosen. The other search results aren't kept.
    public var lyrics: LyricsSearchResult?
    /// The text of `lyrics` with the user's changes.
    public var lyricsText = ""

    // MARK: Subtitles

    public var document = SubtitleDocument()
    public var report: AlignmentReport?
    /// Speech that isn't in the transcript, in seconds.
    public var unscriptedRanges: [ClosedRange<Double>] = []
    public var style = SubtitleStyle()
    public var showsSecondary = false
    public var secondaryStyle = SecondarySubtitleStyle()

    // MARK: Translation

    /// nil until one is chosen. Until then, it is the language the app is shown in.
    public var translationTargetID: String?
    public var translationBackground = ""

    /// A new project.
    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        document = try values.decode(SubtitleDocument.self, forKey: .document)

        try values.read(.languageID, into: &languageID)
        try values.read(.source, into: &source)
        try values.read(.pastedScript, into: &pastedScript)
        try values.read(.autoWrap, into: &autoWrap)
        try values.read(.maxLineWidth, into: &maxLineWidth)
        try values.read(.trackName, into: &trackName)
        try values.read(.artistName, into: &artistName)
        try values.read(.lyricsText, into: &lyricsText)
        try values.read(.style, into: &style)
        try values.read(.showsSecondary, into: &showsSecondary)
        try values.read(.secondaryStyle, into: &secondaryStyle)
        try values.read(.translationTargetID, into: &translationTargetID)
        try values.read(.translationBackground, into: &translationBackground)

        // The subtitles are worth opening without these.
        lyrics = try? values.decodeIfPresent(LyricsSearchResult.self, forKey: .lyrics)
        report = try? values.decodeIfPresent(AlignmentReport.self, forKey: .report)
        unscriptedRanges = (try? values.decodeIfPresent([IfKnown<ClosedRange<Double>>].self, forKey: .unscriptedRanges))?
            .compactMap(\.value) ?? []
    }
}

/// What the list shows about a project. It is in a file of its own, so that listing the
/// projects doesn't mean reading all of their subtitles.
public struct ProjectInfo: Equatable, Codable, Sendable {
    /// nil until the user gives it one. Until then it is called what its video is called.
    public var customName: String?
    /// Can contain tags that have been deleted. They come back with the tag.
    public var tagIDs: [ProjectTag.ID] = []
    public let created: Date
    /// When something was last changed. Playing the video changes nothing.
    public var modified: Date
    public var media: ProjectMedia?
    /// Where the playhead was, in seconds.
    public var position = 0.0

    public private(set) var lineCount = 0
    /// Lines the user should have a look at.
    public private(set) var reviewLineCount = 0

    public init(created: Date) {
        self.created = created
        modified = created
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        modified = try values.decode(Date.self, forKey: .modified)
        created = try values.decodeIfPresent(Date.self, forKey: .created) ?? modified

        try values.read(.customName, into: &customName)
        try values.read(.tagIDs, into: &tagIDs)
        try values.read(.media, into: &media)
        try values.read(.position, into: &position)
        try values.read(.lineCount, into: &lineCount)
        try values.read(.reviewLineCount, into: &reviewLineCount)
    }

    /// - Parameter untitled: what to call a project without a name or a video.
    public func name(untitled: String) -> String {
        customName ?? media?.file.nameWithoutExtension ?? untitled
    }

    public mutating func updateCounts(from document: SubtitleDocument) {
        lineCount = document.lines.count
        reviewLineCount = document.lines.count(where: \.confidence.needsReview)
    }

    public mutating func setTag(_ id: ProjectTag.ID, isOn: Bool) {
        tagIDs.removeAll { $0 == id }
        if isOn { tagIDs.append(id) }
    }

    /// Notes that the subtitles have been exported, unless the user has deleted that tag.
    public mutating func addExportedTag(from tags: [ProjectTag]) {
        let id = ProjectTag.BuiltIn.exported.rawValue
        guard tags.contains(where: { $0.id == id }), !tagIDs.contains(id) else { return }
        tagIDs.append(id)
    }
}

// MARK: - Tags

/// A label the user gives projects, for example to see how far along they are.
public struct ProjectTag: Identifiable, Equatable, Codable, Sendable {
    /// The colors Finder has for its tags.
    public enum Color: String, Codable, CaseIterable, Identifiable, Sendable {
        case red, orange, yellow, green, blue, purple, gray

        public var id: String { rawValue }

        public init(from decoder: Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .gray
        }
    }

    /// The tags that are there from the beginning.
    public enum BuiltIn: String, CaseIterable, Sendable {
        case aligning, reviewing, translating, readyToExport, exported

        var tag: ProjectTag {
            switch self {
            case .aligning: ProjectTag(id: rawValue, color: .blue)
            case .reviewing: ProjectTag(id: rawValue, color: .orange)
            case .translating: ProjectTag(id: rawValue, color: .purple)
            case .readyToExport: ProjectTag(id: rawValue, color: .yellow)
            case .exported: ProjectTag(id: rawValue, color: .green)
            }
        }
    }

    public static let builtIn = BuiltIn.allCases.map(\.tag)

    public var id: String
    /// nil for a built-in tag that hasn't been renamed. The app names it in its own language.
    public var name: String?
    public var color: Color

    public init(id: String = UUID().uuidString, name: String? = nil, color: Color) {
        self.id = id
        self.name = name
        self.color = color
    }
}

extension [ProjectTag] {
    public var hasAllBuiltIn: Bool {
        ProjectTag.builtIn.allSatisfy { tag in contains { $0.id == tag.id } }
    }

    /// Adds the built-in tags that were deleted. Those that were only changed stay as they are.
    public mutating func restoreBuiltIn() {
        append(contentsOf: ProjectTag.builtIn.filter { tag in !contains { $0.id == tag.id } })
    }
}

// MARK: - The list

/// A project as the list shows it.
public struct ProjectEntry: Identifiable, Equatable, Sendable {
    public var id: UUID
    /// nil if there is a `problem`.
    public var info: ProjectInfo?
    /// Why the project can't be opened, as far as that shows without reading all of it.
    public var problem: ProjectStore.StoreError?
    /// When it was moved to the Trash; nil if it isn't in there.
    public var trashed: Date?
    public var usage = DiskUsage()
    /// Whether there is a copy of the video in it, even if the project can't be read.
    public var hasCopy = false
    /// When the picture was made; nil if there is none.
    public var thumbnailDate: Date?

    public init(id: UUID, info: ProjectInfo? = nil) {
        self.id = id
        self.info = info
    }

    /// How many days are left until it is deleted, counting a part of a day as a whole one;
    /// nil if it isn't in the Trash.
    public func daysLeft(now: Date) -> Int? {
        trashed.map { max(1, Int(($0.addingTimeInterval(ProjectStore.trashLifetime).timeIntervalSince(now) / (24 * 60 * 60)).rounded(.up))) }
    }
}

/// Which projects to show, and in what order.
public struct ProjectQuery: Equatable, Sendable {
    public enum Order: String, CaseIterable, Identifiable, Sendable {
        case modified, name, size

        public var id: String { rawValue }
    }

    public var search = ""
    public var tagID: ProjectTag.ID?
    public var order = Order.modified

    public init() {}

    /// - Parameter name: what the list calls a project. Some of the names depend on the app's language.
    public func results(in entries: [ProjectEntry], name: (ProjectEntry) -> String) -> [ProjectEntry] {
        let search = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = entries.map { (entry: $0, name: name($0)) }.filter { item in
            if let tagID, item.entry.info?.tagIDs.contains(tagID) != true { return false }
            guard !search.isEmpty else { return true }
            // A renamed project can still be found by the name of its video.
            return [item.name, item.entry.info?.media?.file.name].contains { $0?.localizedStandardContains(search) == true }
        }
        return found.sorted { a, b in
            switch order {
            case .size where a.entry.usage.total != b.entry.usage.total:
                return a.entry.usage.total > b.entry.usage.total
            case .name where a.name.localizedStandardCompare(b.name) != .orderedSame:
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            default:
                // Projects that can't be read have no date and go last.
                let dates = (a.entry.info?.modified ?? .distantPast, b.entry.info?.modified ?? .distantPast)
                return dates.0 == dates.1 ? a.entry.id.uuidString < b.entry.id.uuidString : dates.0 > dates.1
            }
        }.map(\.entry)
    }
}

// MARK: - Decoding

extension KeyedDecodingContainer {
    /// Replaces `value` if there is one for `key`.
    func read<Value: Decodable>(_ key: Key, into value: inout Value) throws {
        value = try decodeIfPresent(Value.self, forKey: key) ?? value
    }
}

/// An element of a list that may contain some this version can't read. They are left out,
/// instead of making the whole list unreadable.
struct IfKnown<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
