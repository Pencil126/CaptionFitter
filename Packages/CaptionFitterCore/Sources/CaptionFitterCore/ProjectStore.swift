import Foundation

/// Keeps the projects on disk. Nothing else reads or writes these files:
///
///     .lock                 held while the app is running
///     tags.json
///     <id>/project.json     what the list shows
///     <id>/content.json     the transcript, the subtitles and the settings
///     <id>/thumbnail.jpg    a frame of the video; missing if there is none
///     <id>/Media/<id>/…     the copy of the video, if the project keeps one
///     Trash/<id>/…          the same, and trashed.json with the time it was moved there
///
/// Everything is done on a queue of its own, in the order of the calls: the user never waits
/// for the disk, and an earlier save can't replace a later one.
public actor ProjectStore {
    public enum StoreError: LocalizedError, Equatable {
        /// Another copy of the app is using the projects.
        case inUse
        /// The project was deleted, or it is in the Trash.
        case missing
        case damaged
        /// Saved by a version of the app that writes files this one can't read.
        case newerVersion
        /// The system doesn't let the app read it, which may be different the next time.
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case .inUse: return "Another copy of CaptionFitter is using the projects."
            case .missing: return "The project is no longer there."
            case .damaged: return "The file is damaged."
            case .newerVersion: return "The file was saved by a newer version of CaptionFitter."
            case .unreadable(let reason): return "The file can't be read: \(reason)"
            }
        }
    }

    /// Raise this when an older version would lose something by saving over the files. It
    /// then leaves them alone.
    static let formatVersion = 1

    /// How long projects stay in the Trash before they are deleted.
    public static let trashLifetime: TimeInterval = 7 * 24 * 60 * 60

    private enum FileName {
        static let info = "project.json"
        static let content = "content.json"
        static let thumbnail = "thumbnail.jpg"
        static let trashed = "trashed.json"
        static let tags = "tags.json"
        static let media = "Media"
    }

    private let folder: URL
    private let trash: URL
    private let lock: Int32
    private let queue = DispatchSerialQueue(label: "ProjectStore")

    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// `~/Library/Application Support/CaptionFitter/Projects` (inside the container when sandboxed).
    public static func defaultFolder() -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("CaptionFitter/Projects", isDirectory: true)
    }

    /// Fails with `inUse` while another copy of the app has the same folder open, because
    /// each would undo what the other saves.
    public init(folder: URL) throws {
        self.folder = folder
        trash = folder.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        lock = open(folder.appendingPathComponent(".lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        // The system releases the lock when the app is gone, even after a crash. Some network
        // disks have no locks; that alone is no reason to refuse.
        if flock(lock, LOCK_EX | LOCK_NB) != 0, errno == EWOULDBLOCK { throw StoreError.inUse }
    }

    deinit { close(lock) }

    /// Waits for everything that was asked for before, and then for `work`. This is for when
    /// the app is about to quit.
    public nonisolated func sync<T: Sendable>(_ work: (isolated ProjectStore) throws -> T) rethrows -> T {
        try queue.sync { try assumeIsolated(work) }
    }

    // MARK: - Projects

    /// All projects, also those in the Trash and those that can't be opened.
    public func entries(now: Date) throws -> [ProjectEntry] {
        try ids(in: folder).map { entry($0, in: folder) } + ids(in: trash).map { id in
            var entry = entry(id, in: trash)
            entry.trashed = trashDate(of: id, now: now)
            return entry
        }
    }

    /// Also removes copies of the video that are left over from when the app quit unexpectedly.
    public func load(_ id: UUID) throws -> (content: ProjectContent, info: ProjectInfo) {
        let project = try existing(id, in: folder)
        let content = try read(ProjectContent.self, from: project.appendingPathComponent(FileName.content))
        let info = try info(in: project)
        // If the info is damaged, it isn't known which copy is the right one, so all of them stay.
        if let saved = try? read(ProjectInfo.self, from: project.appendingPathComponent(FileName.info)) {
            // If this fails, the copy is found again the next time.
            if saved.media?.copyID != info.media?.copyID { try? save(id, info: info) }
            removeCopies(of: id, except: info.media?.copyID)
        }
        return (content, info)
    }

    /// - Parameters:
    ///   - content: nil if only the info has changed.
    ///   - isNew: creates the project, unless an earlier save has already done that. Without
    ///     this, a save that comes late can't bring back a project that is gone.
    public func save(_ id: UUID, content: ProjectContent? = nil, info: ProjectInfo, isNew: Bool = false) throws {
        let project = url(of: id, in: folder)
        let isThere = FileManager.default.fileExists(atPath: project.path)
        guard isThere || isNew && content != nil else { throw StoreError.missing }
        if !isThere {
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        }
        do {
            let infoFile = project.appendingPathComponent(FileName.info)
            // The content goes first: the info can be worked out from it, but not the other way round.
            if let content {
                // If the info is the only file of a newer version, writing it would fail too
                // late: the content would have been replaced by then.
                do { _ = try read(ProjectInfo.self, from: infoFile) } catch StoreError.damaged {}
                try write(content, to: project.appendingPathComponent(FileName.content))
            }
            try write(info, to: infoFile)
        } catch {
            if !isThere { try? FileManager.default.removeItem(at: project) }
            throw error
        }
    }

    /// Gives a project another name without opening it.
    /// - Parameter name: if it is blank, the project is called what its video is called.
    public func rename(_ id: UUID, to name: String) throws {
        var info = try info(in: existing(id, in: folder))
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        info.customName = name.isEmpty ? nil : name
        try save(id, info: info)
    }

    /// Adds a tag to a project that isn't open, or removes it.
    public func setTag(_ tag: ProjectTag.ID, isOn: Bool, of id: UUID) throws {
        var info = try info(in: existing(id, in: folder))
        info.setTag(tag, isOn: isOn)
        try save(id, info: info)
    }

    /// The picture for the list, also of a project in the Trash; nil if there is none.
    public func thumbnail(of id: UUID) -> Data? {
        [folder, trash].lazy.compactMap { try? Data(contentsOf: self.url(of: id, in: $0).appendingPathComponent(FileName.thumbnail)) }.first
    }

    /// - Parameter picture: a JPEG file; nil if the project has no picture any more.
    public func setThumbnail(_ picture: Data?, of id: UUID) throws {
        let file = try existing(id, in: folder).appendingPathComponent(FileName.thumbnail)
        if let picture {
            try picture.write(to: file, options: .atomic)
        } else if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    // MARK: - Copies of videos

    /// The file of a copy; nil if it isn't there.
    public func copy(_ copyID: UUID, of id: UUID) -> URL? {
        file(ofCopy: copyID, in: url(of: id, in: folder))
    }

    /// Prepares a copy of the video for a project that is on disk. It belongs to the project
    /// once that has been saved with its id, and only then may an earlier copy be removed.
    public func newCopy(of source: URL, for id: UUID) throws -> MediaCopy {
        let media = try existing(id, in: folder).appendingPathComponent(FileName.media, isDirectory: true)
        let copyID = UUID()
        let copy = MediaCopy(
            id: copyID, source: source,
            unfinished: media.appendingPathComponent("\(copyID.uuidString).incomplete", isDirectory: true),
            finished: media.appendingPathComponent(copyID.uuidString, isDirectory: true)
        )
        try FileManager.default.createDirectory(at: copy.unfinished, withIntermediateDirectories: true)
        return copy
    }

    /// Doesn't fail: what is left is removed the next time the project is opened.
    public func removeCopies(of id: UUID, except copyID: UUID?) {
        let media = url(of: id, in: folder).appendingPathComponent(FileName.media, isDirectory: true)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: media.path)) ?? [] where name != copyID?.uuidString {
            try? FileManager.default.removeItem(at: media.appendingPathComponent(name))
        }
        // Only works if it is empty.
        rmdir(media.path)
    }

    /// The complete copies in a project, the newest first.
    private func copies(in project: URL) -> [(id: UUID, file: MediaFile)] {
        let media = project.appendingPathComponent(FileName.media, isDirectory: true)
        let found = ((try? ids(in: media)) ?? []).compactMap { id -> (id: UUID, file: MediaFile, made: Date)? in
            guard let url = file(ofCopy: id, in: project), var file = MediaFile(at: url) else { return nil }
            // Where the original was, it doesn't tell.
            file.folder = ""
            let made = try? media.appendingPathComponent(id.uuidString).resourceValues(forKeys: [.creationDateKey]).creationDate
            return (id, file, made ?? .distantPast)
        }
        return found.sorted { $0.made > $1.made }.map { ($0.id, $0.file) }
    }

    private func file(ofCopy copyID: UUID, in project: URL) -> URL? {
        let copy = project.appendingPathComponent(FileName.media, isDirectory: true).appendingPathComponent(copyID.uuidString, isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: copy, includingPropertiesForKeys: nil)) ?? []
        // It is called what the original was called then, but that may have changed since. The
        // Finder leaves small files of its own in folders someone has looked at.
        return files.filter { $0.lastPathComponent != ".DS_Store" && !$0.lastPathComponent.hasPrefix("._") }
            .compactMap { url in MediaFile(at: url).map { (url, $0.size) } }
            .max { $0.1 < $1.1 }?.0
    }

    // MARK: - Trash

    /// Projects are moved as a whole, so this also works for those that can't be read.
    public func moveToTrash(_ id: UUID, now: Date) throws {
        let project = try existing(id, in: folder)
        setTrashDate(now, in: project)
        try FileManager.default.moveItem(at: project, to: url(of: id, in: trash))
    }

    public func putBack(_ id: UUID) throws {
        let project = url(of: id, in: folder)
        try FileManager.default.moveItem(at: existing(id, in: trash), to: project)
        try? FileManager.default.removeItem(at: project.appendingPathComponent(FileName.trashed))
    }

    /// Deletes a project that is in the Trash.
    public func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: existing(id, in: trash))
    }

    /// Deletes what has been in the Trash long enough, and returns which projects that were.
    public func purge(now: Date) throws -> [UUID] {
        try ids(in: trash).filter { id in
            now.timeIntervalSince(trashDate(of: id, now: now)) >= Self.trashLifetime && (try? delete(id)) != nil
        }
    }

    /// When a project was moved to the Trash. If it can't have been then, because the clock was
    /// wrong, the time starts over. A clock that runs ahead right now goes unnoticed.
    private func trashDate(of id: UUID, now: Date) -> Date {
        let project = url(of: id, in: trash)
        let info = try? info(in: project)
        // What happened before. A date that is still to come is wrong, and says nothing.
        let earlier = [info?.created, info?.modified].compactMap(\.self).filter { $0 <= now }
        if let date = try? read(Date.self, from: project.appendingPathComponent(FileName.trashed)),
           date <= now, earlier.allSatisfy({ $0 <= date }) {
            return date
        }
        setTrashDate(now, in: project)
        return now
    }

    /// Doesn't fail: someone whose disk is full must still be able to throw something away.
    private func setTrashDate(_ date: Date, in project: URL) {
        let file = project.appendingPathComponent(FileName.trashed)
        try? FileManager.default.removeItem(at: file)
        try? write(date, to: file)
    }

    // MARK: - Tags

    /// The user's tags, or the built-in ones if there are none saved.
    public func tags() throws -> [ProjectTag] {
        do {
            return try read([ProjectTag].self, from: folder.appendingPathComponent(FileName.tags))
        } catch StoreError.damaged {
            return ProjectTag.builtIn
        }
    }

    public func save(_ tags: [ProjectTag]) throws {
        try write(tags, to: folder.appendingPathComponent(FileName.tags))
    }

    // MARK: - Files

    private func ids(in place: URL) throws -> [UUID] {
        try FileManager.default.contentsOfDirectory(atPath: place.path).compactMap(UUID.init(uuidString:))
    }

    private func url(of id: UUID, in place: URL) -> URL {
        place.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func existing(_ id: UUID, in place: URL) throws -> URL {
        let project = url(of: id, in: place)
        guard FileManager.default.fileExists(atPath: project.path) else { throw StoreError.missing }
        return project
    }

    private func entry(_ id: UUID, in place: URL) -> ProjectEntry {
        let project = url(of: id, in: place)
        var entry = ProjectEntry(id: id)
        do {
            entry.info = try info(in: project)
        } catch {
            entry.problem = error as? StoreError ?? .unreadable(error.localizedDescription)
        }
        entry.usage = DiskUsage(of: project)
        entry.hasCopy = !copies(in: project).isEmpty
        let thumbnail = project.appendingPathComponent(FileName.thumbnail)
        entry.thumbnailDate = try? thumbnail.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return entry
    }

    /// If only the info is damaged, it is worked out again from the content. That loses the
    /// name, the tags and the video unless there is a copy of it, but not the work. Nothing is
    /// written: until the project is saved again, a version that can read the file has everything.
    private func info(in project: URL) throws -> ProjectInfo {
        do {
            var info = try read(ProjectInfo.self, from: project.appendingPathComponent(FileName.info))
            if let media = info.media, media.copyID == nil {
                // The app may have quit, or the disk may have been full, before the copy was
                // noted down. It is better kept than lost, whatever went wrong.
                info.media?.copyID = copies(in: project).first { $0.file.hasSameContent(as: media.file) }?.id
            }
            return info
        } catch StoreError.damaged {
            let contentFile = project.appendingPathComponent(FileName.content)
            let content = try read(ProjectContent.self, from: contentFile)
            let saved = try contentFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            var info = ProjectInfo(created: saved ?? .distantPast)
            info.updateCounts(from: content.document)
            if let copy = copies(in: project).first {
                info.media = ProjectMedia(bookmark: nil, file: copy.file)
                info.media?.copyID = copy.id
            }
            return info
        }
    }

    /// Fails with `damaged` also if the file isn't there.
    private func read<Value: Decodable>(_ type: Value.Type, from file: URL) throws -> Value {
        do {
            return try JSONDecoder().decode(SavedFile<Value>.self, from: Data(contentsOf: file)).value
        } catch is DecodingError {
            throw StoreError.damaged
        } catch CocoaError.fileReadNoSuchFile {
            throw StoreError.damaged
        }
    }

    /// Replaces the file as a whole, so that it is never half written. A file that this
    /// version can't read is never lost: one of a newer version stays, and this fails.
    private func write<Value: Codable>(_ value: Value, to file: URL) throws {
        do {
            _ = try read(Value.self, from: file)
        } catch StoreError.damaged {
            // Keeps a damaged one under another name. Usually there just is none yet.
            let name = "\(file.deletingPathExtension().lastPathComponent)-damaged-\(UUID().uuidString).json"
            try? FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent().appendingPathComponent(name))
        }
        try JSONEncoder().encode(SavedFile(value: value)).write(to: file, options: .atomic)
    }
}

/// What every file contains: a value, and the version of the format, which is checked first.
private struct SavedFile<Value> {
    var value: Value

    enum CodingKeys: CodingKey {
        case formatVersion, value
    }
}

extension SavedFile: Encodable where Value: Encodable {
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(ProjectStore.formatVersion, forKey: .formatVersion)
        try values.encode(value, forKey: .value)
    }
}

extension SavedFile: Decodable where Value: Decodable {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard try values.decode(Int.self, forKey: .formatVersion) <= ProjectStore.formatVersion else {
            throw ProjectStore.StoreError.newerVersion
        }
        value = try values.decode(Value.self, forKey: .value)
    }
}
