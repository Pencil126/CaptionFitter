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

    private(set) var entries: [ProjectEntry] = []
    /// False until the list has been read for the first time.
    private(set) var isLoaded = false
    /// Why the projects can't be used; nil when they can.
    private(set) var obstacle: String?

    @ObservationIgnored private var store: ProjectStore?
    /// What the list can't tell by itself, because it doesn't read the subtitles.
    @ObservationIgnored private var problemsWhenOpened: [UUID: ProjectStore.StoreError] = [:]
    /// Counts the changes, to notice when a list that was just read is already out of date.
    @ObservationIgnored private var changeCount = 0

    init() {
        connect()
    }

    /// Takes hold of the projects, which only one copy of the app can do at a time.
    func connect() {
        do {
            if store == nil { store = try ProjectStore(folder: ProjectStore.defaultFolder()) }
            refresh()
        } catch {
            obstacle = CoreMessages.message(for: error)
        }
    }

    /// Reads the list again.
    func refresh() {
        guard let store else { return }
        Task {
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
                isLoaded = true
                obstacle = nil
            } catch {
                obstacle = CoreMessages.message(for: error)
            }
        }
    }

    /// The project last edited of those made with this file.
    func project(madeWith file: MediaFile, except id: UUID?) -> ProjectEntry? {
        entries
            .filter { $0.id != id && $0.trashed == nil && $0.info?.media?.file.hasSameContent(as: file) == true }
            .max { ($0.info?.modified ?? .distantPast) < ($1.info?.modified ?? .distantPast) }
    }

    /// Opening a project takes a few milliseconds, so this just waits for the disk.
    func load(_ id: UUID) throws -> (content: ProjectContent, info: ProjectInfo) {
        var problem: ProjectStore.StoreError?
        defer {
            problemsWhenOpened[id] = problem
            if let index = entries.firstIndex(where: { $0.id == id }) { entries[index].problem = problem }
        }
        do {
            return try connected().sync { try $0.load(id) }
        } catch {
            problem = error as? ProjectStore.StoreError ?? .unreadable(error.localizedDescription)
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
