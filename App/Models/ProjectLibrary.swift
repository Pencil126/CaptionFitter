import CaptionFitterCore
import Foundation
import Observation

/// The projects on this Mac. Everything the app reads or writes about them goes through here.
@MainActor
@Observable
final class ProjectLibrary {
    /// What has to be written after something was changed in a project.
    struct Change: Sendable {
        /// Tells the saves of one project apart.
        let number = UUID()
        /// The project's.
        var id: UUID
        /// nil if only the info has changed.
        var content: ProjectContent?
        var info: ProjectInfo
        /// Whether the project may have to be created first.
        var isNew: Bool
    }

    /// Also those in the Trash.
    private(set) var entries: [ProjectEntry] = []
    /// When the list was read, which decides how many days are left for those in the Trash.
    private(set) var lastRefresh = Date.now
    /// False until the list has been read for the first time.
    private(set) var isLoaded = false
    /// Why the projects can't be used; nil when they can.
    private(set) var obstacle: String?

    /// In the order in which they are shown.
    private(set) var tags = ProjectTag.builtIn
    /// False if the saved tags can't be read. Then the built-in ones are shown, and nothing replaces the others.
    private(set) var canEditTags = true
    /// Why the tags can't be edited or weren't saved.
    private(set) var tagProblem: String?
    /// Whether the tags on disk are older, because they couldn't be saved.
    @ObservationIgnored private var hasUnsavedTags = false

    @ObservationIgnored private var store: ProjectStore?
    /// What the list can't tell by itself, because it doesn't read the subtitles.
    @ObservationIgnored private var problemsWhenOpened: [UUID: ProjectStore.StoreError] = [:]
    /// Counts the changes, to notice when a list that was just read is already out of date.
    @ObservationIgnored private var changeCount = 0
    @ObservationIgnored private var thumbnailTasks: [UUID: Task<Void, Never>] = [:]

    init() {
        connect()
    }

    /// Takes hold of the projects, which only one copy of the app can do at a time.
    func connect() {
        do {
            if store == nil {
                store = try ProjectStore(folder: ProjectStore.defaultFolder())
                readTags()
            }
            refresh()
        } catch {
            obstacle = CoreMessages.message(for: error)
        }
    }

    /// Reads the list again, and deletes what has been in the Trash long enough.
    func refresh() {
        guard let store else { return }
        saveTags()
        Task {
            // If that fails, the list says how many days are left, and it is tried again the next time.
            if let deleted = try? await store.purge(now: .now) { forget(deleted) }
            do {
                var found: [ProjectEntry]
                var count: Int
                repeat {
                    count = changeCount
                    found = try await store.entries(now: .now)
                } while count != changeCount
                for index in found.indices where found[index].problem == nil {
                    found[index].problem = problemsWhenOpened[found[index].id]
                }
                entries = found
                lastRefresh = .now
                isLoaded = true
                obstacle = nil
            } catch {
                obstacle = CoreMessages.message(for: error)
            }
        }
    }

    /// The project last edited of those made with this file. One in the Trash only counts if there is no other.
    func project(madeWith file: MediaFile, except id: UUID?) -> ProjectEntry? {
        let found = entries.filter { $0.id != id && $0.info?.media?.file.hasSameContent(as: file) == true }
        let kept = found.filter { $0.trashed == nil }
        return (kept.isEmpty ? found : kept)
            .max { ($0.info?.modified ?? .distantPast) < ($1.info?.modified ?? .distantPast) }
    }

    /// Opening a project takes a few milliseconds, so this just waits for the disk. A project
    /// in the Trash is put back first.
    func load(_ id: UUID) throws -> (content: ProjectContent, info: ProjectInfo) {
        var problem: ProjectStore.StoreError?
        defer {
            problemsWhenOpened[id] = problem
            if let index = entries.firstIndex(where: { $0.id == id }) { entries[index].problem = problem }
        }
        let isInTrash = entries.contains { $0.id == id && $0.trashed != nil }
        do {
            if isInTrash { changeCount += 1 }
            return try connected().sync {
                if isInTrash {
                    // The list may be a moment behind. If the project isn't there either, loading it says so.
                    do { try $0.putBack(id) } catch ProjectStore.StoreError.missing {}
                }
                return try $0.load(id)
            }
        } catch {
            problem = error as? ProjectStore.StoreError ?? .unreadable(error.localizedDescription)
            // It may have been put back all the same.
            if isInTrash { refresh() }
            throw error
        }
    }

    func save(_ change: Change) async throws {
        let store = try connected()
        record(change)
        try await store.save(change.id, content: change.content, info: change.info, isNew: change.isNew)
    }

    /// Like `save`, but finished when it returns. This is for when the project is being left.
    func saveNow(_ change: Change) throws {
        let store = try connected()
        record(change)
        try store.sync { try $0.save(change.id, content: change.content, info: change.info, isNew: change.isNew) }
    }

    // MARK: - Copies of videos

    /// The copy of a project's video; nil if there is none.
    func copy(of media: ProjectMedia?, in id: UUID) -> URL? {
        guard let copyID = media?.copyID else { return nil }
        return store?.sync { $0.copy(copyID, of: id) }
    }

    /// Prepares a copy for a project that is on disk.
    func newCopy(of file: URL, for id: UUID) throws -> MediaCopy {
        try connected().sync { try $0.newCopy(of: file, for: id) }
    }

    /// Removes the copies that a project doesn't use any more, once it has been saved without them.
    func removeCopies(of id: UUID, except copyID: UUID?) {
        changeCount += 1
        store?.sync { $0.removeCopies(of: id, except: copyID) }
        refresh()
    }

    /// How many of the projects have a copy of a video that can't be found any more. Nothing
    /// else may be left of those.
    nonisolated static func countOnlyCopies(in entries: [ProjectEntry]) async -> Int {
        await withTaskGroup(of: Bool.self) { group in
            for entry in entries where entry.hasCopy {
                group.addTask {
                    // If the project can't be read, nobody knows where the original is.
                    guard let media = entry.info?.media, media.copyID != nil else { return true }
                    return await MediaAccess.original(of: media) == nil
                }
            }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
    }

    // MARK: - Changes in the list

    func rename(_ id: UUID, to name: String) async throws {
        try await change([id]) { try await $0.rename($1, to: name) }
    }

    func moveToTrash(_ ids: [UUID]) async throws {
        try await change(ids) { try await $0.moveToTrash($1, now: .now) }
    }

    func putBack(_ ids: [UUID]) async throws {
        try await change(ids) { try await $0.putBack($1) }
    }

    /// Deletes projects that are in the Trash.
    func delete(_ ids: [UUID]) async throws {
        try await change(ids) { [weak self] store, id in
            try await store.delete(id)
            await self?.forget([id])
        }
    }

    func setTag(_ tag: ProjectTag.ID, isOn: Bool, of ids: [UUID]) async throws {
        try await change(ids) { try await $0.setTag(tag, isOn: isOn, of: $1) }
    }

    /// Does something to each of the projects. One that fails doesn't stop the others.
    private func change(_ ids: [UUID], _ work: (ProjectStore, UUID) async throws -> Void) async throws {
        let store = try connected()
        var firstError: Error?
        for id in ids {
            changeCount += 1
            do { try await work(store, id) } catch { firstError = firstError ?? error }
        }
        refresh()
        if let firstError { throw firstError }
    }

    /// Removes what is left elsewhere of projects that were deleted.
    private func forget(_ ids: [UUID]) {
        for id in ids { problemsWhenOpened[id] = nil }
        AlignmentLog.delete(of: ids)
    }

    // MARK: - Tags

    private func readTags() {
        do {
            guard let store else { return }
            tags = try store.sync { try $0.tags() }
        } catch {
            canEditTags = false
            tagProblem = if case ProjectStore.StoreError.newerVersion = error {
                String(localized: "The tags were saved by a newer version of CaptionFitter. Update the app to edit them.")
            } else {
                String(localized: "The tags can't be read: \(error.localizedDescription)")
            }
        }
    }

    /// Finished when it returns, so that quitting right after it loses nothing.
    func save(_ tags: [ProjectTag]) {
        guard canEditTags, tags != self.tags else { return }
        self.tags = tags
        hasUnsavedTags = true
        saveTags()
    }

    /// Saves the tags if that didn't work before. Returns whether they are on disk.
    @discardableResult
    func saveTags() -> Bool {
        guard hasUnsavedTags else { return true }
        do {
            try connected().sync { [tags] in try $0.save(tags) }
            hasUnsavedTags = false
            tagProblem = nil
            return true
        } catch {
            tagProblem = String(localized: "The tags couldn't be saved: \(error.localizedDescription)")
            return false
        }
    }

    /// The tags of a project, without those that were deleted.
    func tags(of info: ProjectInfo?) -> [ProjectTag] {
        guard let info else { return [] }
        return tags.filter { info.tagIDs.contains($0.id) }
    }

    // MARK: - Pictures

    func thumbnail(of id: UUID) async -> Data? {
        await store?.thumbnail(of: id)
    }

    /// Makes the picture for the list from the project's file, or removes it if that has none.
    /// - Parameter save: makes sure that the project is on disk.
    func updateThumbnail(of id: UUID, from file: OpenedMedia, save: @escaping () async -> Void = {}) {
        thumbnailTasks[id]?.cancel()
        // An old picture doesn't stay until the new one is ready: if that never happens, because
        // the app quits before, a missing one is made the next time the project is opened.
        if let index = entries.firstIndex(where: { $0.id == id }), entries[index].thumbnailDate != nil {
            changeCount += 1
            try? store?.sync { try $0.setThumbnail(nil, of: id) }
            entries[index].thumbnailDate = nil
        }
        thumbnailTasks[id] = Task {
            let picture = file.media.hasVideo ? await Thumbnail.make(from: file.access.url) : nil
            // The file can only be read for as long as this is there.
            withExtendedLifetime(file) {}
            await save()
            guard !Task.isCancelled else { return }
            thumbnailTasks[id] = nil
            changeCount += 1
            // The project may be gone by now, and the list works without pictures too.
            try? await store?.setThumbnail(picture, of: id)
            refresh()
        }
    }

    private func record(_ change: Change) {
        changeCount += 1
        if let index = entries.firstIndex(where: { $0.id == change.id }) {
            entries[index].info = change.info
        } else {
            entries.append(ProjectEntry(id: change.id, info: change.info))
        }
    }

    private func connected() throws -> ProjectStore {
        guard let store else { throw ProjectStore.StoreError.inUse }
        return store
    }
}
