import AVFoundation
import CaptionFitterCore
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

    /// The file a project was made with; nil if it can't be found. A file in the Trash counts
    /// as lost, because soon it will be. This can take a while if the file is on a network disk.
    init?(reopening media: ProjectMedia) {
        var isStale = false
        guard let bookmark = media.bookmark, let url = try? URL(
            resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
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

    private static func bookmark(for url: URL) -> Data? {
        try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    }
}

/// A file that is ready to be used, and what a project keeps about it.
struct OpenedMedia: Sendable {
    let access: MediaAccess
    let media: ProjectMedia

    init?(_ access: MediaAccess?) async {
        guard let access, let media = await access.media() else { return nil }
        self.access = access
        self.media = media
    }
}
