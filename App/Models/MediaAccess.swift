import AVFoundation
import CaptionFitterCore
import os
import UniformTypeIdentifiers

/// Permission to read a video or audio file, for as long as this object exists.
///
/// The sandbox only lets the app read what the user has chosen, and only until it quits. A
/// bookmark brings the permission back the next time, and finds the file after it was moved.
final class MediaAccess: Sendable {
    static let contentTypes: [UTType] = [.movie, .audio]

    let url: URL
    private let bookmark: Data?
    private let isScoped: Bool

    /// A file the user has just chosen or dropped. The bookmark has to be made while the
    /// system still remembers that.
    init(chosen url: URL) {
        self.url = url
        bookmark = Self.bookmark(for: url)
        isScoped = false
    }

    /// The copy a project keeps. The app may always read it.
    init(copy url: URL) {
        self.url = url
        bookmark = nil
        isScoped = false
    }

    /// The file a project was made with; nil if it can't be found. A file in the Trash counts
    /// as lost, because soon it will be. This can take a while if the file is on a network disk.
    /// - Parameter mounting: whether to connect to such a disk if necessary.
    init?(reopening media: ProjectMedia, mounting: Bool = true) {
        var isStale = false
        guard let bookmark = media.bookmark, let url = try? URL(
            resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, mounting ? [] : .withoutMounting],
            relativeTo: nil, bookmarkDataIsStale: &isStale
        ), !MediaFile.isInTrash(url) else { return nil }
        self.url = url
        isScoped = url.startAccessingSecurityScopedResource()
        self.bookmark = isStale ? Self.bookmark(for: url) ?? bookmark : bookmark
    }

    deinit {
        if isScoped { url.stopAccessingSecurityScopedResource() }
    }

    /// What a project keeps about the file; nil if it isn't there or can't be played.
    func media() async -> ProjectMedia? {
        guard let file = MediaFile(at: url),
              let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
              Self.contentTypes.contains(where: type.conforms)
        else { return nil }
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds else { return nil }
        let videoTracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
        return ProjectMedia(
            bookmark: bookmark, file: file, duration: duration.isFinite ? duration : nil, hasVideo: !videoTracks.isEmpty
        )
    }

    /// Whether the file belongs to a project. Such a copy can't stand in for the original,
    /// because it is deleted together with the project.
    var isInProject: Bool {
        var relationship = FileManager.URLRelationship.other
        try? FileManager.default.getRelationship(&relationship, ofDirectoryAt: ProjectStore.defaultFolder(), toItemAt: url)
        return relationship == .contains
    }

    /// Looks for the original of a file that a project has a copy of, and returns where it is
    /// now; nil if it isn't there or was changed. A disk that doesn't answer isn't waited for.
    static func original(of media: ProjectMedia) async -> (bookmark: Data?, file: MediaFile)? {
        await withCheckedContinuation { continuation in
            let waiting = OSAllocatedUnfairLock(initialState: Optional(continuation))
            @Sendable func answer(_ original: (bookmark: Data?, file: MediaFile)?) {
                let continuation = waiting.withLock { waiting in
                    defer { waiting = nil }
                    return waiting
                }
                continuation?.resume(returning: original)
            }
            // Not in a task: those share a few threads, and one that is stuck would be missed elsewhere.
            DispatchQueue.global(qos: .userInitiated).async {
                guard let access = MediaAccess(reopening: media, mounting: false), !access.isInProject,
                      let file = MediaFile(at: access.url), file.hasSameContent(as: media.file)
                else { return answer(nil) }
                answer((access.bookmark, file))
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { answer(nil) }
        }
    }

    private static func bookmark(for url: URL) -> Data? {
        try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    }
}

/// A file that is ready to be used, and what a project keeps about it.
struct OpenedMedia: Sendable {
    let access: MediaAccess
    var media: ProjectMedia
}

extension OpenedMedia {
    init?(_ access: MediaAccess?) async {
        guard let access, let media = await access.media() else { return nil }
        self.access = access
        self.media = media
    }
}
