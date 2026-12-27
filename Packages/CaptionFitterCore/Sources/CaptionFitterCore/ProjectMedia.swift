import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// The video or audio file of a project: how to open it again, and how to recognise it.
public struct ProjectMedia: Equatable, Codable, Sendable {
    /// Gives the sandboxed app access to the file, also after it was moved or renamed.
    public var bookmark: Data?
    public var file: MediaFile
    /// Length in seconds; nil until it is known.
    public var duration: Double?
    public var hasVideo: Bool

    public init(bookmark: Data?, file: MediaFile, duration: Double? = nil, hasVideo: Bool = true) {
        self.bookmark = bookmark
        self.file = file
        self.duration = duration
        self.hasVideo = hasVideo
    }
}

/// What tells a file from others without reading all of it.
public struct MediaFile: Equatable, Codable, Sendable {
    public var name: String
    /// Path of the folder it was in, to suggest it when exporting and to help find a lost file.
    public var folder: String
    public var size: Int64
    public var modified: Date

    public init(name: String, folder: String, size: Int64, modified: Date) {
        self.name = name
        self.folder = folder
        self.size = size
        self.modified = modified
    }

    /// nil if there is no such file.
    public init?(at url: URL) {
        // A URL remembers what it was asked before.
        var url = url
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true, let size = values.fileSize, let modified = values.contentModificationDate
        else { return nil }
        self.init(
            name: url.lastPathComponent, folder: url.deletingLastPathComponent().path(percentEncoded: false),
            size: Int64(size), modified: modified
        )
    }

    public var nameWithoutExtension: String { (name as NSString).deletingPathExtension }

    /// Whether both are the same recording, wherever they are and whatever they are called.
    public func hasSameContent(as other: MediaFile) -> Bool {
        // Some disks store times only to two seconds, so a copy can differ by that much.
        size == other.size && abs(modified.timeIntervalSince(other.modified)) <= 2
    }

    /// Whether `url` is in a Trash. A file in there can still be opened, but not for long.
    public static func isInTrash(_ url: URL) -> Bool {
        !Set(url.pathComponents).isDisjoint(with: [".Trash", ".Trashes"])
    }
}

/// A small picture of a video, to recognise it in the list.
public enum Thumbnail {
    /// A JPEG file; nil if the file has no picture.
    public static func make(from url: URL) async -> Data? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 320, height: 320)
        // Videos often begin with a black picture.
        let time = duration.isFinite ? min(duration / 10, 10) : 0
        guard let image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image else { return nil }

        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}

/// How much space files take up.
public struct DiskUsage: Equatable, Sendable {
    public var total: Int64
    /// The part that is used by other files as well. A copy made on the same disk shares its
    /// data with the original, so deleting only one of them frees nothing.
    public var shared: Int64

    /// The part that nothing else uses.
    public var own: Int64 { total - shared }

    public init(total: Int64 = 0, shared: Int64 = 0) {
        self.total = total
        self.shared = shared
    }

    /// The files in `folder` and everything below it.
    init(of folder: URL) {
        self.init()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .mayShareFileContentKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return }
        for case let file as URL in files {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            let size = Int64(values.totalFileAllocatedSize ?? 0)
            total += size
            // Data that is only kept by a backup snapshot doesn't count as unshared either, so
            // files that can't share anything aren't asked.
            if values.mayShareFileContent == true, let own = Self.unsharedSize(of: file) {
                shared += max(0, size - own)
            }
        }
    }

    /// Bytes that no other file uses; nil if the disk can't tell.
    private static func unsharedSize(of file: URL) -> Int64? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        // The answer is its own length in 4 bytes, directly followed by the size.
        let headerSize = MemoryLayout<UInt32>.size
        let replySize = headerSize + MemoryLayout<off_t>.size
        return withUnsafeTemporaryAllocation(byteCount: replySize, alignment: MemoryLayout<off_t>.alignment) { reply in
            let result = file.withUnsafeFileSystemRepresentation { path in
                path.map { getattrlist($0, &request, reply.baseAddress!, replySize, UInt32(FSOPT_ATTR_CMN_EXTENDED)) }
            }
            guard result == 0 else { return nil }
            return reply.loadUnaligned(fromByteOffset: headerSize, as: off_t.self)
        }
    }
}
