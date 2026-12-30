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
    /// The copy the project keeps of the file; nil if it only knows where the file is. The
    /// rest always describes the original.
    public var copyID: UUID?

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
    /// Empty if that isn't known.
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

/// A copy of a video or audio file that is being made for a project.
///
/// This doesn't happen on the store's queue, because saving would have to wait for it. Until
/// the copy is complete, its folder has a name that nothing else uses.
public struct MediaCopy: Sendable {
    public enum CopyError: LocalizedError {
        /// The original isn't the same any more as when copying began.
        case originalChanged

        public var errorDescription: String? {
            "The file changed while it was being copied."
        }
    }

    public let id: UUID
    let source: URL
    let unfinished: URL
    let finished: URL

    private var target: URL { unfinished.appendingPathComponent(source.lastPathComponent) }

    /// Makes a copy that shares its data with the original, which takes no time and no space.
    /// Returns false if that isn't possible, usually because they are on different disks.
    public func clone() throws -> Bool {
        let original = MediaFile(at: source)
        let isCloned = source.withUnsafeFileSystemRepresentation { from in
            target.withUnsafeFileSystemRepresentation { to in
                guard let from, let to, clonefile(from, to, UInt32(CLONE_NOOWNERCOPY)) == 0 else { return false }
                var values = stat()
                guard lstat(to, &values) == 0 else { return false }
                // A file that is only in iCloud has nothing to share yet.
                guard values.st_flags & UInt32(SF_DATALESS) == 0 else { return false }
                // The copy of a locked file is locked too, and then it couldn't be deleted.
                let locks = UInt32(UF_IMMUTABLE | UF_APPEND)
                return values.st_flags & locks == 0 || lchflags(to, values.st_flags & ~locks) == 0
            }
        }
        guard isCloned else {
            try? FileManager.default.removeItem(at: target)
            return false
        }
        try finish(copying: original)
        return true
    }

    /// Copies all the data. If that fails or is cancelled, nothing is left of it.
    public func copyData(progress: @Sendable (Double) -> Void) async throws {
        do {
            guard let original = MediaFile(at: source) else { throw CocoaError(.fileReadNoSuchFile) }
            // Filling up the disk first would keep the user's work from being saved.
            let space = try unfinished.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage ?? 0
            if space > 0, space < original.size { throw CocoaError(.fileWriteOutOfSpace) }

            try Data().write(to: target, options: .withoutOverwriting)
            let input = try FileHandle(forReadingFrom: source)
            let output = try FileHandle(forWritingTo: target)
            var count: Int64 = 0
            while true {
                try Task.checkCancellation()
                let size = try autoreleasepool {
                    let data = try input.read(upToCount: 8 << 20) ?? Data()
                    try output.write(contentsOf: data)
                    return data.count
                }
                guard size > 0 else { break }
                count += Int64(size)
                progress(min(1, Double(count) / Double(max(1, original.size))))
                await Task.yield()
            }
            // The user may delete the original as soon as this is done.
            try output.synchronize()
            try output.close()
            // Together with the size, this is how the copy is recognised.
            try FileManager.default.setAttributes([.modificationDate: original.modified], ofItemAtPath: target.path)
            try finish(copying: original)
        } catch {
            discard()
            throw error
        }
    }

    public func discard() {
        try? FileManager.default.removeItem(at: unfinished)
    }

    private func finish(copying original: MediaFile?) throws {
        guard let original, let now = MediaFile(at: source), let copy = MediaFile(at: target),
              now.hasSameContent(as: original), copy.hasSameContent(as: original)
        else {
            discard()
            throw CopyError.originalChanged
        }
        do {
            try FileManager.default.moveItem(at: unfinished, to: finished)
        } catch {
            discard()
            throw error
        }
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
