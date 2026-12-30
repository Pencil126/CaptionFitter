import Foundation
import Testing
@testable import CaptionFitterCore

private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
private let day: TimeInterval = 24 * 60 * 60

/// A project in which nothing has its default value.
private let sampleContent: ProjectContent = {
    var content = ProjectContent()
    content.languageID = "ja"
    content.source = .lyrics
    content.pastedScript = "第一行\n第二行"
    content.autoWrap = true
    content.maxLineWidth = 20
    content.trackName = "Track"
    content.artistName = "Artist"
    content.lyrics = LyricsSearchResult(
        id: 7, trackName: "Track", artistName: "Artist", albumName: "Album", duration: 180.5,
        instrumental: true, plainLyrics: "One\nTwo", syncedLyrics: "[00:01.00]One"
    )
    content.lyricsText = "One"
    content.document = SubtitleDocument(lines: [
        SubtitleLine(start: 1.23, end: 4.5, text: "第一行", secondaryText: "The first line", confidence: .good),
        SubtitleLine(start: 5, end: 6, text: "第二行", confidence: .partial),
        SubtitleLine(start: 6, end: 6, text: "第三行", confidence: .interpolated),
        SubtitleLine(start: 7, end: 8, text: "第四行", confidence: .manual),
        SubtitleLine(start: 8, end: 9, text: "第五行", confidence: .transcribed),
    ])
    content.report = AlignmentReport(lines: content.document.lines, mediaDuration: 100, scriptDuration: 180.5)
    content.unscriptedRanges = [10.5...12, 20...30]
    content.style = SubtitleStyle(
        fontName: "Helvetica Neue", fontWeight: 5, fontFace: "HelveticaNeue-Light", fontScale: 0.07,
        textColor: RGBAColor(red: 1, green: 0.5, blue: 0.25), outlineColor: RGBAColor(red: 0, green: 0, blue: 0.5),
        outlineScale: 0.1, shadow: .soft, verticalPosition: 0.9
    )
    content.showsSecondary = true
    content.secondaryStyle = SecondarySubtitleStyle(placement: .above, custom: SubtitleStyle(fontScale: 0.03))
    content.translationTargetID = "en"
    content.translationBackground = "An interview"
    return content
}()

private let sampleInfo: ProjectInfo = {
    var info = ProjectInfo(created: now - 30 * day)
    info.modified = now
    info.customName = "Interview"
    info.tagIDs = ["aligning", "translating"]
    info.media = ProjectMedia(
        bookmark: Data([1, 2, 3]),
        file: MediaFile(name: "Video.mp4", folder: "/Movies/", size: 1234, modified: now.addingTimeInterval(-day)),
        duration: 100, hasVideo: false
    )
    info.media?.copyID = UUID()
    info.position = 12.5
    info.updateCounts(from: sampleContent.document)
    return info
}()

private func decode<Value: Decodable>(_ json: String) throws -> Value {
    try JSONDecoder().decode(Value.self, from: Data(json.utf8))
}

/// Names of the properties that are the same in both.
private func equalProperties(_ a: Any, _ b: Any) -> [String] {
    zip(Mirror(reflecting: a).children, Mirror(reflecting: b).children)
        .filter { String(reflecting: $0.value) == String(reflecting: $1.value) }
        .compactMap(\.0.label)
}

@Suite struct ProjectFormatTests {
    @Test func everythingIsReadBack() throws {
        let content = sampleContent, info = sampleInfo
        // Many of the initializers that decode are written by hand. This notices a property that
        // was added without reading it back, by insisting that the samples set it.
        #expect(equalProperties(content, ProjectContent()) == [])
        #expect(equalProperties(content.document.lines[0], SubtitleLine(start: 0, end: 0, text: "")) == [])
        #expect(equalProperties(content.style, SubtitleStyle()) == [])
        #expect(equalProperties(content.secondaryStyle, SecondarySubtitleStyle()) == [])
        #expect(equalProperties(try #require(content.report), AlignmentReport(lines: [], mediaDuration: nil)) == [])
        #expect(equalProperties(try #require(content.lyrics), LyricsSearchResult(id: 0, trackName: "", artistName: "")) == [])
        #expect(equalProperties(info, ProjectInfo(created: .distantPast)) == [])

        #expect(try JSONDecoder().decode(ProjectContent.self, from: JSONEncoder().encode(content)) == content)
        #expect(try JSONDecoder().decode(ProjectInfo.self, from: JSONEncoder().encode(info)) == info)
    }

    @Test func missingFieldsGetTheirDefaults() throws {
        #expect(try decode(#"{"document": {"lines": []}}"#) == ProjectContent())
        #expect(try decode(#"{"modified": 800000000}"#) == ProjectInfo(created: now))

        let line: SubtitleLine = try decode(#"{"start": 1, "end": 2, "text": "Hello"}"#)
        #expect(line.text == "Hello" && line.secondaryText == "" && line.confidence == .partial)
    }

    @Test func unknownValuesDoNotMakeAProjectUnreadable() throws {
        let content: ProjectContent = try decode("""
        {
            "document": {"lines": [{"start": 1, "end": 2, "text": "Hello", "confidence": "excellent"}]},
            "source": "clipboard",
            "style": {"shadow": "glow", "fontName": "Futura"},
            "secondaryStyle": {"placement": "beside"},
            "report": {
                "totalLines": 9, "goodLines": 6, "partialLines": 2, "interpolatedLines": 1,
                "warnings": [{"tooLoud": {"decibels": 90}}, {"endsEarly": {"percent": 40}}]
            },
            "unscriptedRanges": [[1, 2], [4, 3], "none"],
            "lyrics": {"title": "No id"},
            "somethingNew": true
        }
        """)
        #expect(content.document.lines.map(\.confidence) == [.partial])
        #expect(content.source == .paste)
        #expect(content.style == SubtitleStyle(fontName: "Futura"))
        #expect(content.secondaryStyle == SecondarySubtitleStyle())
        #expect(content.report?.totalLines == 9)
        #expect(content.report?.warnings == [.endsEarly(percent: 40)])
        #expect(content.unscriptedRanges == [1...2])
        #expect(content.lyrics == nil)

        let tag: ProjectTag = try decode(#"{"id": "a", "name": "A", "color": "ultraviolet"}"#)
        #expect(tag == ProjectTag(id: "a", name: "A", color: .gray))
    }

    @Test func everyLineGetsAnIDOfItsOwn() throws {
        let id = UUID()
        let document: SubtitleDocument = try decode("""
        {"lines": [
            {"id": "\(id)", "start": 1, "end": 2, "text": "A"},
            {"id": "\(id)", "start": 3, "end": 4, "text": "B"}
        ]}
        """)
        #expect(document.lines[0].id == id)
        #expect(document.lines[1].id != id)
        #expect(document.lines.map(\.text) == ["A", "B"])
    }
}

@Suite final class ProjectStoreTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("ProjectStoreTests-\(UUID())")
    private var folder: URL { root.appendingPathComponent("Projects") }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ path: String) -> URL { folder.appendingPathComponent(path) }

    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: file(path).path) }

    private func replace(_ path: String, with text: String) throws {
        try Data(text.utf8).write(to: file(path))
    }

    private func contents(of path: String) throws -> String { try String(contentsOf: file(path), encoding: .utf8) }

    /// The damaged files that were kept, by the name of the file that replaced them.
    private func keptAside(_ name: String, in place: String = "") throws -> [String] {
        try FileManager.default.contentsOfDirectory(at: file(place), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("\(name)-damaged-") }
            .map { try String(contentsOf: $0, encoding: .utf8) }
    }

    /// Creates a project and returns its id.
    private func add(to store: ProjectStore, name: String? = nil, modified: Date = now) async throws -> UUID {
        let id = UUID()
        var info = sampleInfo
        info.customName = name
        info.modified = modified
        try await store.save(id, content: sampleContent, info: info, isNew: true)
        return id
    }

    // MARK: Names and pictures

    @Test func renaming() async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store)
        let before = try await store.load(id)
        try await store.rename(id, to: "  Episode 3\n")
        var info = try await store.load(id).info
        #expect(info.customName == "Episode 3")
        // It keeps its place in the list.
        #expect(info.modified == before.info.modified)
        try await store.rename(id, to: "  ")
        info = try await store.load(id).info
        #expect(info.customName == nil && info.media == before.info.media)
        #expect(try await store.load(id).content == before.content)

        try await store.moveToTrash(id, now: now)
        await #expect(throws: ProjectStore.StoreError.missing) { try await store.rename(id, to: "Late") }
    }

    @Test func thumbnails() async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store)
        #expect(await store.thumbnail(of: id) == nil)
        #expect(try await store.entries(now: now).first?.thumbnailDate == nil)
        try await store.setThumbnail(nil, of: id)

        try await store.setThumbnail(Data("picture".utf8), of: id)
        #expect(await store.thumbnail(of: id) == Data("picture".utf8))
        #expect(try await store.entries(now: now).first?.thumbnailDate != nil)

        try await store.moveToTrash(id, now: now)
        #expect(await store.thumbnail(of: id) == Data("picture".utf8))
        // One that is made late doesn't bring the project back.
        await #expect(throws: ProjectStore.StoreError.missing) { try await store.setThumbnail(Data(), of: id) }
        try await store.putBack(id)
        try await store.setThumbnail(nil, of: id)
        #expect(await store.thumbnail(of: id) == nil)
    }

    // MARK: Copies of videos

    /// Makes a video, and a project that knows where it is.
    private func addWithVideo(to store: ProjectStore) async throws -> (id: UUID, video: URL, info: ProjectInfo) {
        let video = root.appendingPathComponent("Interview 1.mp4")
        try Data((0..<100_000).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: video)
        try FileManager.default.setAttributes([.modificationDate: now - day], ofItemAtPath: video.path)
        var info = sampleInfo
        info.media = ProjectMedia(bookmark: Data([1]), file: try #require(MediaFile(at: video)))
        let id = UUID()
        try await store.save(id, content: sampleContent, info: info, isNew: true)
        return (id, video, info)
    }

    private func copyNames(_ id: UUID) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: file("\(id)/Media").path)) ?? []
    }

    @Test(arguments: [true, false])
    func keepsACopyOfTheVideo(isCloned: Bool) async throws {
        let store = try ProjectStore(folder: folder)
        var (id, video, info) = try await addWithVideo(to: store)
        // The copy of a locked file must not be locked.
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: video.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: video.path) }

        let copy = try await store.newCopy(of: video, for: id)
        #expect(await store.copy(copy.id, of: id) == nil)
        if isCloned {
            guard try root.resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning == true else { return }
            #expect(try copy.clone())
        } else {
            try await copy.copyData { #expect($0 > 0 && $0 <= 1) }
        }
        let url = try #require(await store.copy(copy.id, of: id))
        #expect(url.lastPathComponent == "Interview 1.mp4")
        #expect(FileManager.default.contentsEqual(atPath: url.path, andPath: video.path))
        #expect(try #require(MediaFile(at: url)).hasSameContent(as: #require(MediaFile(at: video))))

        info.media?.copyID = copy.id
        try await store.save(id, info: info)
        await store.removeCopies(of: id, except: copy.id)
        #expect(try await store.load(id).info == info && copyNames(id) == [copy.id.uuidString])

        // It goes to the Trash and back with the project, and is gone with it.
        try await store.moveToTrash(id, now: now)
        try await store.putBack(id)
        #expect(await store.copy(copy.id, of: id) != nil)
        await store.removeCopies(of: id, except: nil)
        #expect(!exists("\(id)/Media") && FileManager.default.fileExists(atPath: video.path))
    }

    @Test func aCopyIsReplacedOnlyOnceTheProjectIsSaved() async throws {
        let store = try ProjectStore(folder: folder)
        var (id, video, info) = try await addWithVideo(to: store)
        let old = try await store.newCopy(of: video, for: id)
        try await old.copyData { _ in }
        info.media?.copyID = old.id
        try await store.save(id, info: info)

        // The same name, so they must not get in each other's way.
        try Data(count: 5000).write(to: video)
        let new = try await store.newCopy(of: video, for: id)
        try await new.copyData { _ in }
        #expect(Set(copyNames(id)) == [old.id.uuidString, new.id.uuidString])

        // The app quit before the project was saved, so the old one still counts.
        #expect(try await store.load(id).info.media?.copyID == old.id)
        #expect(copyNames(id) == [old.id.uuidString])
    }

    @Test func aCopyThatIsCancelledLeavesNothing() async throws {
        let store = try ProjectStore(folder: folder)
        var (id, video, info) = try await addWithVideo(to: store)
        let old = try await store.newCopy(of: video, for: id)
        try await old.copyData { _ in }
        info.media?.copyID = old.id
        try await store.save(id, info: info)

        try Data(count: 50_000_000).write(to: video)
        let new = try await store.newCopy(of: video, for: id)
        let task = Task { try await new.copyData { _ in withUnsafeCurrentTask { $0?.cancel() } } }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(copyNames(id) == [old.id.uuidString] && copyExists(old.id, in: id))

        try FileManager.default.removeItem(at: video)
        let missing = try await store.newCopy(of: video, for: id)
        await #expect(throws: CocoaError.self) { try await missing.copyData { _ in } }
        #expect(copyNames(id) == [old.id.uuidString])
    }

    private func copyExists(_ copyID: UUID, in id: UUID) -> Bool { exists("\(id)/Media/\(copyID)/Interview 1.mp4") }

    @Test func aVideoThatChangesWhileItIsCopiedIsNotKept() async throws {
        let store = try ProjectStore(folder: folder)
        let (id, video, _) = try await addWithVideo(to: store)
        try Data(count: 20_000_000).write(to: video)
        let copy = try await store.newCopy(of: video, for: id)
        await #expect(throws: MediaCopy.CopyError.self) {
            try await copy.copyData { _ in try? Data(count: 20_000_001).write(to: video) }
        }
        #expect(copyNames(id) == [])
    }

    @Test func openingCleansUpAfterACrash() async throws {
        let store = try ProjectStore(folder: folder)
        let (id, video, info) = try await addWithVideo(to: store)
        // One that was finished, but the project wasn't saved with it, and one that was not finished.
        let copy = try await store.newCopy(of: video, for: id)
        try await copy.copyData { _ in }
        let unfinished = try await store.newCopy(of: video, for: id)
        try Data(count: 10).write(to: unfinished.unfinished.appendingPathComponent("Interview 1.mp4"))
        // The list knows about it even before the project is opened.
        let entry = try #require(try await store.entries(now: now).first)
        #expect(entry.hasCopy && entry.info?.media?.copyID == copy.id)
        #expect(try await store.load(id).info.media?.copyID == copy.id)
        #expect(copyNames(id) == [copy.id.uuidString])
        #expect(try String(contentsOf: folder.appendingPathComponent("\(id)/project.json"), encoding: .utf8).contains(copy.id.uuidString))

        // A copy of something else is of no use.
        try await store.save(id, info: info)
        try Data(count: 10).write(to: video)
        let other = try await store.newCopy(of: video, for: id)
        try await other.copyData { _ in }
        await store.removeCopies(of: id, except: other.id)
        #expect(try await store.load(id).info.media?.copyID == nil)
        #expect(!exists("\(id)/Media"))
    }

    @Test func filesOfTheFinderAreNotTakenForTheCopy() async throws {
        let store = try ProjectStore(folder: folder)
        var (id, video, info) = try await addWithVideo(to: store)
        let copy = try await store.newCopy(of: video, for: id)
        try await copy.copyData { _ in }
        info.media?.copyID = copy.id
        try await store.save(id, info: info)
        let place = folder.appendingPathComponent("\(id)/Media/\(copy.id)")
        for name in [".DS_Store", "._Interview 1.mp4"] { try Data(count: 1_000_000).write(to: place.appendingPathComponent(name)) }
        #expect(await store.copy(copy.id, of: id)?.lastPathComponent == "Interview 1.mp4")

        // Without the copy, they are all that is left.
        try FileManager.default.removeItem(at: place.appendingPathComponent("Interview 1.mp4"))
        #expect(await store.copy(copy.id, of: id) == nil)
        #expect(try await store.entries(now: now).first?.hasCopy == false)
    }

    @Test func theListKnowsAboutTheCopyOfAProjectThatCannotBeRead() async throws {
        let store = try ProjectStore(folder: folder)
        let (id, video, _) = try await addWithVideo(to: store)
        #expect(try await store.entries(now: now).first?.hasCopy == false)
        try await store.newCopy(of: video, for: id).copyData { _ in }
        try replace("\(id)/project.json", with: "{")
        try replace("\(id)/content.json", with: "{")
        try await store.moveToTrash(id, now: now)
        let entry = try #require(try await store.entries(now: now).first)
        #expect(entry.problem == .damaged && entry.info == nil && entry.hasCopy)
    }

    @Test func aDamagedInfoDoesNotCostTheCopy() async throws {
        let store = try ProjectStore(folder: folder)
        var (id, video, info) = try await addWithVideo(to: store)
        let copy = try await store.newCopy(of: video, for: id)
        try await copy.copyData { _ in }
        info.media?.copyID = copy.id
        try await store.save(id, info: info)
        try FileManager.default.removeItem(at: video)

        try replace("\(id)/project.json", with: "{")
        let media = try #require(try await store.load(id).info.media)
        #expect(media.copyID == copy.id && media.bookmark == nil && media.file.folder == "")
        #expect(media.file.hasSameContent(as: try #require(info.media).file) && media.file.name == "Interview 1.mp4")
        #expect(await store.copy(copy.id, of: id) != nil)
    }

    @Test func daysUntilDeletion() {
        var entry = ProjectEntry(id: UUID())
        #expect(entry.daysLeft(now: now) == nil)
        entry.trashed = now
        #expect(entry.daysLeft(now: now) == 7)
        #expect(entry.daysLeft(now: now + 1) == 7)
        #expect(entry.daysLeft(now: now + day) == 6)
        #expect(entry.daysLeft(now: now + 7 * day - 1) == 1)
        #expect(entry.daysLeft(now: now + 8 * day) == 1)
    }

    // MARK: Saving

    @Test func projectsAreThereTheNextTime() async throws {
        let id = UUID()
        var content = sampleContent, info = sampleInfo
        do {
            let store = try ProjectStore(folder: folder)
            #expect(try await store.entries(now: now) == [])
            try await store.save(id, content: content, info: info, isNew: true)

            content.pastedScript = "Changed"
            info.customName = "Renamed"
            try await store.save(id, content: content, info: info)
            info.position = 50
            try await store.save(id, info: info)
        }
        let store = try ProjectStore(folder: folder)
        let entry = try #require(try await store.entries(now: now).first)
        #expect(entry.id == id && entry.info == info && entry.problem == nil && entry.trashed == nil)
        #expect(entry.usage.total > 0)
        let saved = try await store.load(id)
        #expect(saved.content == content && saved.info == info)
    }

    @Test func savesBeforeTheAppQuits() async throws {
        let store = try ProjectStore(folder: folder)
        let id = UUID()
        try store.sync { try $0.save(id, content: sampleContent, info: sampleInfo, isNew: true) }
        #expect(try await store.load(id).content == sampleContent)
    }

    /// The app can save a new project again before it knows whether the first time worked.
    @Test func aNewProjectIsCreatedOnce() async throws {
        let store = try ProjectStore(folder: folder)
        let id = UUID()
        var content = sampleContent
        content.maxLineWidth = .nan
        await #expect(throws: EncodingError.self) {
            try await store.save(id, content: content, info: sampleInfo, isNew: true)
        }
        #expect(!exists(id.uuidString), "What couldn't be saved must not be left half finished")
        await #expect(throws: ProjectStore.StoreError.missing) { try await store.save(id, info: sampleInfo, isNew: true) }

        try await store.save(id, content: ProjectContent(), info: sampleInfo, isNew: true)
        try await store.save(id, content: sampleContent, info: sampleInfo, isNew: true)
        try await store.save(id, info: sampleInfo, isNew: true)
        #expect(try await store.load(id).content == sampleContent)
        #expect(try await store.entries(now: now).count == 1)
    }

    @Test func aSaveThatFailsHalfwayLeavesTheInfoAsItWas() async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store)
        let before = try await store.entries(now: now)
        var content = sampleContent
        content.maxLineWidth = .nan
        await #expect(throws: EncodingError.self) { try await store.save(id, content: content, info: sampleInfo) }
        #expect(try await store.entries(now: now) == before)
    }

    /// If this fails, people who update the app lose something. The files below must never
    /// change; if the format has to, add the new files beside them.
    @Test func filesOfVersion1AreReadCompletely() async throws {
        let id = UUID()
        let files = ["\(id)/project.json": projectFile1, "\(id)/content.json": contentFile1, "tags.json": tagsFile1]
        try FileManager.default.createDirectory(at: file(id.uuidString), withIntermediateDirectories: true)
        for (path, text) in files { try replace(path, with: text) }

        let store = try ProjectStore(folder: folder)
        #expect(try await store.entries(now: now).map(\.problem) == [nil])
        let project = try await store.load(id)
        try await store.save(id, content: project.content, info: project.info)
        try await store.save(try await store.tags())
        for (path, text) in files {
            #expect(try missing(from: contents(of: path), of: text) == [], "\(path)")
        }
    }

    /// Paths of the values in the first text that aren't in the second one. Those that were added don't matter.
    private func missing(from new: String, of old: String) throws -> [String] {
        func compare(_ old: Any, _ new: Any?, _ path: String) -> [String] {
            if let old = old as? [String: Any] {
                return old.flatMap { compare($1, (new as? [String: Any])?[$0], "\(path)/\($0)") }
            }
            if let old = old as? [Any], let new = new as? [Any], old.count == new.count {
                return zip(old, new).enumerated().flatMap { compare($1.0, $1.1, "\(path)/\($0)") }
            }
            return (old as? NSObject) == (new as? NSObject) ? [] : [path]
        }
        return try compare(
            JSONSerialization.jsonObject(with: Data(old.utf8)), JSONSerialization.jsonObject(with: Data(new.utf8)), ""
        )
    }

    @Test func savingDoesNotBringBackAProjectThatIsGone() async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store)

        try await store.moveToTrash(id, now: now)
        await #expect(throws: ProjectStore.StoreError.missing) {
            try await store.save(id, content: sampleContent, info: sampleInfo)
        }
        await #expect(throws: ProjectStore.StoreError.missing) { try await store.load(id) }
        #expect(!exists(id.uuidString))

        try await store.delete(id)
        await #expect(throws: ProjectStore.StoreError.missing) { try await store.save(id, info: sampleInfo) }
        #expect(try await store.entries(now: now) == [])
    }

    @Test func onlyOneCopyOfTheAppCanUseTheProjects() throws {
        var first: ProjectStore? = try ProjectStore(folder: folder)
        #expect(throws: ProjectStore.StoreError.inUse) { try ProjectStore(folder: folder) }
        _ = first
        first = nil
        #expect(throws: Never.self) { try ProjectStore(folder: folder) }
    }

    // MARK: Files that can't be read

    @Test func damagedAndNewerProjectsAreListedAndLeftAlone() async throws {
        let store = try ProjectStore(folder: folder)
        let good = try await add(to: store), damaged = try await add(to: store), newer = try await add(to: store)
        let newerFile = #"{"formatVersion": 2, "value": {"title": "?"}}"#
        try replace("\(damaged)/project.json", with: "")
        try replace("\(damaged)/content.json", with: "{\"formatVersion\": 1, \"value\": {\"docu")
        try replace("\(newer)/project.json", with: newerFile)
        try replace("\(newer)/content.json", with: newerFile)

        let entries = Dictionary(uniqueKeysWithValues: try await store.entries(now: now).map { ($0.id, $0) })
        #expect(entries.count == 3)
        #expect(entries[good]?.problem == nil && entries[good]?.info != nil)
        #expect(entries[damaged]?.problem == .damaged && entries[damaged]?.info == nil)
        #expect(entries[newer]?.problem == .newerVersion && entries[newer]?.info == nil)

        await #expect(throws: ProjectStore.StoreError.damaged) { try await store.load(damaged) }
        #expect(try contents(of: "\(damaged)/project.json") == "")

        await #expect(throws: ProjectStore.StoreError.newerVersion) { try await store.load(newer) }
        await #expect(throws: ProjectStore.StoreError.newerVersion) {
            try await store.save(newer, content: sampleContent, info: sampleInfo)
        }
        await #expect(throws: ProjectStore.StoreError.newerVersion) { try await store.save(newer, info: sampleInfo) }
        #expect(try contents(of: "\(newer)/content.json") == newerFile)
        #expect(try contents(of: "\(newer)/project.json") == newerFile)

        // What the list shows about a project doesn't include that its content is damaged.
        try replace("\(good)/content.json", with: "damaged")
        #expect(try await store.entries(now: now).first { $0.id == good }?.problem == nil)
        await #expect(throws: ProjectStore.StoreError.damaged) { try await store.load(good) }
        #expect(try contents(of: "\(good)/content.json") == "damaged")

        // They can still be thrown away, and put back.
        for id in [damaged, newer] {
            try await store.moveToTrash(id, now: now)
            try await store.putBack(id)
            #expect(exists("\(id)/content.json"))
        }
    }

    /// A newer version that has only renamed the project leaves the content in the older format.
    @Test(arguments: ["project.json", "content.json"])
    func savingChangesNothingIfOneFileIsNewer(newer: String) async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store)
        try replace("\(id)/\(newer)", with: #"{"formatVersion": 2, "value": {"title": "?"}}"#)
        let files = ["\(id)/project.json", "\(id)/content.json"]
        let before = try files.map { try contents(of: $0) }

        var content = sampleContent
        content.pastedScript = "Something else"
        await #expect(throws: ProjectStore.StoreError.newerVersion) {
            try await store.save(id, content: content, info: sampleInfo)
        }
        #expect(try files.map { try contents(of: $0) } == before)
    }

    @Test(arguments: [true, false])
    func damagedInfoIsWorkedOutAgain(missing: Bool) async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store, name: "Interview")
        if missing {
            try FileManager.default.removeItem(at: file("\(id)/project.json"))
        } else {
            try replace("\(id)/project.json", with: "damaged")
        }

        let info = try #require(try await store.entries(now: now).first?.info)
        #expect(info.customName == nil && info.tagIDs == [] && info.media == nil)
        #expect(info.lineCount == 5 && info.reviewLineCount == 3)
        #expect(abs(info.modified.timeIntervalSinceNow) < 60)
        #expect(try await store.load(id).content == sampleContent)
        #expect(try await store.load(id).info == info)

        // Maybe another version can still read it, so it is there until the project is saved, and also after that.
        #expect(exists("\(id)/project.json") != missing)
        try await store.save(id, info: info)
        #expect(try await store.entries(now: now).first?.info == info)
        #expect(try keptAside("project", in: id.uuidString) == (missing ? [] : ["damaged"]))
    }

    @Test func aFileThatCannotBeReadNowIsNotCalledDamaged() async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store)
        let before = try await store.entries(now: now)
        let path = file("\(id)/project.json").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        let problem = try #require(try await store.entries(now: now).first?.problem)
        guard case .unreadable = problem else {
            Issue.record("Listed as \(problem)")
            return
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        #expect(try await store.entries(now: now) == before)
    }

    @Test func anOpenProjectCanBeSavedOverADamagedFile() async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store)
        try replace("\(id)/content.json", with: "damaged")
        try await store.save(id, content: sampleContent, info: sampleInfo)
        #expect(try await store.load(id).content == sampleContent)
        #expect(try keptAside("content", in: id.uuidString) == ["damaged"])
    }

    @Test func otherFilesInTheFolderAreIgnored() async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store)
        try FileManager.default.createDirectory(at: file("Notes"), withIntermediateDirectories: true)
        try replace(".DS_Store", with: "")
        try replace("Trash/.DS_Store", with: "")
        #expect(try await store.entries(now: now).map(\.id) == [id])
        #expect(try await store.purge(now: now + 30 * day) == [])
        #expect(exists("Notes"))
    }

    // MARK: Trash

    @Test func deletesAfterSevenDaysInTheTrash() async throws {
        let store = try ProjectStore(folder: folder)
        let old = try await add(to: store), recent = try await add(to: store), kept = try await add(to: store)
        try await store.moveToTrash(old, now: now)
        try await store.moveToTrash(recent, now: now + day)

        let trashed = try await store.entries(now: now + day).filter { $0.trashed != nil }
        #expect(Dictionary(uniqueKeysWithValues: trashed.map { ($0.id, $0.trashed) }) == [old: now, recent: now + day])
        #expect(trashed.allSatisfy { $0.info != nil })

        #expect(try await store.purge(now: now + 7 * day - 1) == [])
        #expect(try await store.purge(now: now + 7 * day) == [old])
        #expect(!exists("Trash/\(old)"))
        #expect(try await Set(store.entries(now: now + 7 * day).map(\.id)) == [recent, kept])
    }

    @Test func puttingBackStartsTheSevenDaysOver() async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store)
        try await store.moveToTrash(id, now: now)
        try await store.putBack(id)
        #expect(try await store.entries(now: now + 30 * day).map(\.trashed) == [nil])
        #expect(try await store.load(id).content == sampleContent)
        #expect(!exists("\(id)/trashed.json"))

        try await store.moveToTrash(id, now: now + 30 * day)
        #expect(try await store.purge(now: now + 31 * day) == [])
        #expect(try await store.purge(now: now + 37 * day) == [id])
    }

    /// Each case is a time at which the project can't have been thrown away.
    @Test(arguments: ["ahead", "behind", "damaged", "missing"])
    func aWrongClockDoesNotDeleteTooEarly(_ clock: String) async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store, modified: now)
        try await store.moveToTrash(id, now: clock == "ahead" ? now + 365 * day : clock == "behind" ? now - 365 * day : now)
        if clock == "damaged" { try replace("Trash/\(id)/trashed.json", with: "?") }
        if clock == "missing" { try FileManager.default.removeItem(at: file("Trash/\(id)/trashed.json")) }

        let noticed = now + 30 * day
        #expect(try await store.purge(now: noticed) == [])
        #expect(try await store.entries(now: noticed + day).map(\.trashed) == [noticed])
        #expect(try await store.purge(now: noticed + 7 * day - 1) == [])
        #expect(try await store.purge(now: noticed + 7 * day) == [id])
    }

    @Test func aProjectEditedAndThrownAwayWhileTheClockWasBehindIsKept() async throws {
        let store = try ProjectStore(folder: folder)
        let wrong = now - 365 * day
        let id = try await add(to: store, modified: wrong)
        try await store.moveToTrash(id, now: wrong + 60)
        #expect(try await store.purge(now: now) == [])
        #expect(try await store.purge(now: now + 7 * day) == [id])
    }

    @Test func aProjectEditedWhileTheClockWasAheadIsStillDeleted() async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store, modified: now + 365 * day)
        try await store.moveToTrash(id, now: now)
        #expect(try await store.purge(now: now + 6 * day) == [])
        #expect(try await store.purge(now: now + 7 * day) == [id])
    }

    @Test func deletingLeavesEverythingElseAlone() async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store), other = try await add(to: store)
        let video = root.appendingPathComponent("Movies/Video.mp4")
        try FileManager.default.createDirectory(at: video.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("video".utf8).write(to: video)
        try FileManager.default.createSymbolicLink(at: file("\(id)/Movies"), withDestinationURL: video.deletingLastPathComponent())

        await #expect(throws: ProjectStore.StoreError.missing) { try await store.delete(id) }
        #expect(exists("\(id)/content.json"), "Only what is in the Trash can be deleted")

        try await store.moveToTrash(id, now: now)
        try await store.delete(id)
        #expect(!exists("Trash/\(id)"))
        #expect(try Data(contentsOf: video) == Data("video".utf8))
        #expect(try await store.load(other).content == sampleContent)
    }

    // MARK: Tags

    @Test func taggingAProjectInTheList() async throws {
        let store = try ProjectStore(folder: folder)
        let id = try await add(to: store)
        let before = try await store.load(id)
        try await store.setTag("mine", isOn: true, of: id)
        try await store.setTag("mine", isOn: true, of: id)
        try await store.setTag("aligning", isOn: false, of: id)
        let after = try await store.load(id)
        #expect(after.info.tagIDs == ["translating", "mine"])
        // It keeps its place in the list, and everything else.
        #expect(after.info.modified == before.info.modified && after.info.media == before.info.media)
        #expect(after.content == before.content)

        try await store.moveToTrash(id, now: now)
        await #expect(throws: ProjectStore.StoreError.missing) { try await store.setTag("mine", isOn: false, of: id) }
    }

    @Test func tagsAreTheBuiltInOnesUntilTheyAreChanged() async throws {
        let store = try ProjectStore(folder: folder)
        #expect(try await store.tags() == ProjectTag.builtIn)
        let tags = [ProjectTag(name: "Urgent", color: .red)]
        try await store.save(tags)
        #expect(try await store.tags() == tags)
        try await store.save([])
        #expect(try await store.tags() == [])
    }

    @Test func damagedTagsAreKeptAside() async throws {
        let store = try ProjectStore(folder: folder)
        try replace("tags.json", with: "damaged")
        #expect(try await store.tags() == ProjectTag.builtIn)
        try await store.save([])
        #expect(try await store.tags() == [])
        #expect(try keptAside("tags") == ["damaged"])
    }

    @Test func tagsOfANewerVersionAreNotReplaced() async throws {
        let store = try ProjectStore(folder: folder)
        let newer = #"{"formatVersion": 2, "value": {}}"#
        try replace("tags.json", with: newer)
        await #expect(throws: ProjectStore.StoreError.newerVersion) { try await store.tags() }
        await #expect(throws: ProjectStore.StoreError.newerVersion) { try await store.save(ProjectTag.builtIn) }
        #expect(try contents(of: "tags.json") == newer)
    }
}

@Suite struct ProjectTagTests {
    @Test func exportingAddsTheTagOnlyWhileItExists() {
        var info = ProjectInfo(created: now)
        info.tagIDs = ["readyToExport"]
        info.addExportedTag(from: ProjectTag.builtIn)
        info.addExportedTag(from: ProjectTag.builtIn)
        #expect(info.tagIDs == ["readyToExport", "exported"])

        info.tagIDs = []
        info.addExportedTag(from: ProjectTag.builtIn.filter { $0.id != "exported" })
        #expect(info.tagIDs == [])
    }

    @Test func deletedBuiltInTagsCanBeRestored() {
        let mine = ProjectTag(name: "Urgent", color: .red)
        let renamed = ProjectTag(id: "aligning", name: "Timing", color: .gray)
        var tags = [mine, renamed]
        #expect(!tags.hasAllBuiltIn)
        tags.restoreBuiltIn()
        #expect(tags.hasAllBuiltIn)
        #expect(tags.map(\.id) == [mine.id, "aligning", "reviewing", "translating", "readyToExport", "exported"])
        #expect(tags[1] == renamed)
    }
}

@Suite struct ProjectQueryTests {
    private func entry(_ name: String?, video: String? = nil, tags: [String] = [], modified: Date = now, size: Int64 = 0) -> ProjectEntry {
        var info = ProjectInfo(created: modified)
        info.customName = name
        info.tagIDs = tags
        info.media = video.map {
            ProjectMedia(bookmark: nil, file: MediaFile(name: $0, folder: "/", size: 1, modified: now))
        }
        var entry = ProjectEntry(id: UUID(), info: info)
        entry.usage = DiskUsage(total: size)
        return entry
    }

    private func names(_ query: ProjectQuery, _ entries: [ProjectEntry]) -> [String] {
        let name = { (entry: ProjectEntry) in entry.info?.name(untitled: "Untitled") ?? "Damaged" }
        return query.results(in: entries, name: name).map(name)
    }

    @Test func aProjectIsCalledWhatItsVideoIsCalled() {
        #expect(names(ProjectQuery(), [entry(nil)]) == ["Untitled"])
        #expect(names(ProjectQuery(), [entry(nil, video: "Episode 3.final.mp4")]) == ["Episode 3.final"])
        #expect(names(ProjectQuery(), [entry("Interview", video: "Episode 3.mp4")]) == ["Interview"])
    }

    @Test func findsByNameVideoAndTag() {
        let entries = [
            entry("Interview", video: "Épisode 3.mp4", tags: ["exported"]),
            entry("Lecture", tags: ["aligning", "exported"]),
            entry(nil),
        ]
        var query = ProjectQuery()
        query.search = " episode "
        #expect(names(query, entries) == ["Interview"])
        query.search = "untitled"
        #expect(names(query, entries) == ["Untitled"])
        query.search = ""
        query.tagID = "aligning"
        #expect(names(query, entries) == ["Lecture"])
        query.search = "interview"
        #expect(names(query, entries) == [])
    }

    @Test func sorts() {
        let entries = [
            entry("Part 10", modified: now, size: 5),
            entry("Part 2", modified: now + 2, size: 5),
            entry("Part 1", modified: now + 1, size: 9),
            ProjectEntry(id: UUID()),
        ]
        var query = ProjectQuery()
        #expect(names(query, entries) == ["Part 2", "Part 1", "Part 10", "Damaged"])
        query.order = .name
        #expect(names(query, entries) == ["Damaged", "Part 1", "Part 2", "Part 10"])
        query.order = .size
        #expect(names(query, entries) == ["Part 1", "Part 2", "Part 10", "Damaged"])
    }
}

@Suite struct ProjectMediaTests {
    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ProjectMediaTests-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    @Test func recognisesAFileThatWasMovedAndRenamed() throws {
        try withFolder { folder in
            let url = folder.appendingPathComponent("Video 1.mp4")
            #expect(MediaFile(at: url) == nil)
            #expect(MediaFile(at: folder) == nil)

            try Data(count: 1000).write(to: url)
            let file = try #require(MediaFile(at: url))
            #expect(file.name == "Video 1.mp4" && file.nameWithoutExtension == "Video 1" && file.size == 1000)
            #expect(URL(fileURLWithPath: file.folder).lastPathComponent == folder.lastPathComponent)

            let moved = folder.appendingPathComponent("Interview.mp4")
            try FileManager.default.moveItem(at: url, to: moved)
            #expect(try #require(MediaFile(at: moved)).hasSameContent(as: file))

            // Replaced by another recording of the same length, and by a longer one.
            try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: moved.path)
            #expect(try !#require(MediaFile(at: moved)).hasSameContent(as: file))
            try Data(count: 1001).write(to: moved)
            #expect(try !#require(MediaFile(at: moved)).hasSameContent(as: file))
        }
    }

    @Test func knowsAFileInTheTrash() {
        #expect(MediaFile.isInTrash(URL(fileURLWithPath: "/Users/someone/.Trash/Video.mp4")))
        #expect(MediaFile.isInTrash(URL(fileURLWithPath: "/Volumes/Disk/.Trashes/501/Folder/Video.mp4")))
        #expect(!MediaFile.isInTrash(URL(fileURLWithPath: "/Users/someone/Movies/Trash/Video.mp4")))
    }

    @Test func countsSpaceThatIsSharedWithAnotherFile() throws {
        try withFolder { folder in
            let project = folder.appendingPathComponent("Project/Media", isDirectory: true)
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            let size: Int64 = 1_000_000
            let own = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            try own.write(to: project.appendingPathComponent("own.bin"))
            let usage = DiskUsage(of: folder)
            #expect(usage.total >= size && usage.shared == 0 && usage.own == usage.total)

            guard try folder.resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning == true else { return }
            let video = folder.appendingPathComponent("video.mp4")
            try own.write(to: video)
            try FileManager.default.copyItem(at: video, to: project.appendingPathComponent("copy.mp4"))
            let shared = DiskUsage(of: project)
            #expect(shared.total >= 2 * size)
            #expect(shared.shared >= size && shared.own >= size)

            // Without the original, the copy is the only one that uses the space.
            try FileManager.default.removeItem(at: video)
            #expect(DiskUsage(of: project).shared == 0)
        }
    }
}

@Suite struct TimeTextTests {
    @Test func readsTimes() {
        #expect(TimeText.parse("83.45") == 83.45)
        #expect(TimeText.parse(" 1:23,45 ") == 83.45)
        #expect(TimeText.parse("1:01:02.5") == 3662.5)
        for text in ["", ":", "1:2:3:4", "-1", "1:-2", "one", "inf", "nan", "1e99", "99999999999999999999", "0:07.100:09.00"] {
            #expect(TimeText.parse(text) == nil, "\(text)")
        }
    }

    @Test func writesTimes() {
        #expect(TimeText.string(83.456) == "1:23.46")
        #expect(TimeText.string(3662.5) == "1:01:02.50")
        #expect(TimeText.string(-1) == "0:00.00")
        #expect(TimeText.duration(59.6) == "1:00")
        #expect(TimeText.duration(3662) == "1:01:02")
    }
}

// MARK: - Files as version 1 writes them

private let projectFile1 = """
{"formatVersion": 1, "value": {
    "created": 797408000, "modified": 800000000, "customName": "Interview", "tagIDs": ["aligning", "translating"],
    "media": {
        "bookmark": "AQID", "duration": 100, "hasVideo": false,
        "file": {"name": "Video.mp4", "folder": "/Movies/", "size": 1234, "modified": 799913600}
    },
    "position": 12.5, "lineCount": 5, "reviewLineCount": 3
}}
"""

private let contentFile1 = #"""
{"formatVersion": 1, "value": {
    "languageID": "ja", "source": "lyrics", "pastedScript": "第一行\n第二行", "autoWrap": true, "maxLineWidth": 20,
    "trackName": "Track", "artistName": "Artist", "lyricsText": "One",
    "lyrics": {
        "id": 7, "trackName": "Track", "artistName": "Artist", "albumName": "Album", "duration": 180.5,
        "instrumental": true, "plainLyrics": "One\nTwo", "syncedLyrics": "[00:01.00]One"
    },
    "document": {"lines": [
        {"id": "00000000-0000-0000-0000-000000000001", "start": 1.23, "end": 4.5, "text": "第一行", "secondaryText": "The first line", "confidence": "good"},
        {"id": "00000000-0000-0000-0000-000000000002", "start": 5, "end": 6, "text": "第二行", "secondaryText": "", "confidence": "partial"},
        {"id": "00000000-0000-0000-0000-000000000003", "start": 6, "end": 6, "text": "第三行", "secondaryText": "", "confidence": "interpolated"},
        {"id": "00000000-0000-0000-0000-000000000004", "start": 7, "end": 8, "text": "第四行", "secondaryText": "", "confidence": "manual"},
        {"id": "00000000-0000-0000-0000-000000000005", "start": 8, "end": 9, "text": "第五行", "secondaryText": "", "confidence": "transcribed"}
    ]},
    "report": {
        "totalLines": 5, "goodLines": 1, "partialLines": 1, "interpolatedLines": 1,
        "warnings": [
            {"mostLinesUnmatched": {"doubtful": 4, "total": 5}},
            {"someLinesUncertain": {"doubtful": 2, "total": 5}},
            {"endsEarly": {"percent": 9}},
            {"lyricsLengthMismatch": {"seconds": 80, "likelyDifferentVersion": true}}
        ]
    },
    "unscriptedRanges": [[10.5, 12], [20, 30]],
    "style": {
        "fontName": "Helvetica Neue", "fontWeight": 5, "fontFace": "HelveticaNeue-Light", "fontScale": 0.07,
        "textColor": {"red": 1, "green": 0.5, "blue": 0.25, "alpha": 1},
        "outlineColor": {"red": 0, "green": 0, "blue": 0.5, "alpha": 1},
        "outlineScale": 0.1, "shadow": "soft", "verticalPosition": 0.9
    },
    "showsSecondary": true,
    "secondaryStyle": {
        "placement": "above",
        "custom": {
            "fontName": "PingFang TC", "fontWeight": 9, "fontScale": 0.03,
            "textColor": {"red": 1, "green": 1, "blue": 1, "alpha": 1},
            "outlineColor": {"red": 0, "green": 0, "blue": 0, "alpha": 1},
            "outlineScale": 0, "shadow": "strong", "verticalPosition": 0.08
        }
    },
    "translationTargetID": "en", "translationBackground": "An interview"
}}
"""#

private let tagsFile1 = """
{"formatVersion": 1, "value": [
    {"id": "aligning", "color": "blue"}, {"id": "reviewing", "color": "orange"}, {"id": "translating", "color": "purple"},
    {"id": "readyToExport", "color": "yellow"}, {"id": "exported", "color": "green"},
    {"id": "1", "name": "Urgent", "color": "red"}, {"id": "2", "name": "Later", "color": "gray"}
]}
"""
