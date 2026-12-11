import AVFoundation
import CoreMedia

/// How a video's picture is encoded, read from its first video track, so the export can
/// write the same kind of picture back out.
public struct VideoFormat: Equatable, Sendable {
    public enum ProRes: String, CaseIterable, Sendable {
        case proxy, lt, standard, hq, p4444, p4444XQ

        public var name: String {
            switch self {
            case .proxy: return "ProRes 422 Proxy"
            case .lt: return "ProRes 422 LT"
            case .standard: return "ProRes 422"
            case .hq: return "ProRes 422 HQ"
            case .p4444: return "ProRes 4444"
            case .p4444XQ: return "ProRes 4444 XQ"
            }
        }

        var hasAlphaAndFullChroma: Bool { self == .p4444 || self == .p4444XQ }
    }

    public enum Codec: Equatable, Sendable {
        case h264, hevc
        case proRes(ProRes)
        /// Any codec that can be read but not written, by its four-character code.
        case other(String)

        public var name: String {
            switch self {
            case .h264: return "H.264"
            case .hevc: return "HEVC"
            case .proRes(let variant): return variant.name
            case .other(let code):
                switch code {
                case "av01": return "AV1"
                case "vp09": return "VP9"
                case "vp08": return "VP8"
                case "mp4v": return "MPEG-4"
                case "mp1v", "mp2v", "hdv1", "hdv2", "hdv3", "hdv5", "hdv6", "hdv7", "hdv8", "hdv9", "hdva",
                     "xdv1", "xdv2", "xdv3", "xdv4", "xdv5", "xdv6", "xdv7", "xdv8", "xdv9", "xdva", "xdvb", "xdvc", "xdvd", "xdve", "xdvf",
                     "xd5a", "xd5b", "xd5c", "xd5d", "xd5e", "xd5f", "xd59":
                    return "MPEG-2"
                case "jpeg", "mjpa", "mjpb", "dmb1": return "Motion JPEG"
                case "dvc ", "dvcp", "dvpp", "dv5n", "dv5p", "dvh2", "dvh3", "dvh5", "dvh6", "dvhp", "dvhq": return "DV"
                case "aprn", "aprh": return "ProRes RAW"
                default: return code.trimmingCharacters(in: .whitespaces).uppercased()
                }
            }
        }
    }

    public enum DynamicRange: String, Equatable, Sendable {
        case sdr, hlg, pq, dolbyVision

        public var isHDR: Bool { self != .sdr }

        public var name: String {
            switch self {
            case .sdr: return "SDR"
            case .hlg: return "HLG"
            case .pq: return "HDR10"
            case .dolbyVision: return "Dolby Vision"
            }
        }
    }

    public enum Container: String, Sendable {
        case mov, mp4

        public var fileExtension: String { rawValue }
    }

    /// The three color tags of a picture, as Core Video names them (the same strings
    /// AVFoundation's `AVVideoColorPrimaries_…` constants hold).
    public struct Color: Equatable, Sendable {
        public var primaries: String
        public var transferFunction: String
        public var yCbCrMatrix: String

        public init(primaries: String, transferFunction: String, yCbCrMatrix: String) {
            self.primaries = primaries
            self.transferFunction = transferFunction
            self.yCbCrMatrix = yCbCrMatrix
        }

        public static let rec709 = Color(
            primaries: kCVImageBufferColorPrimaries_ITU_R_709_2 as String,
            transferFunction: kCVImageBufferTransferFunction_ITU_R_709_2 as String,
            yCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String
        )
    }

    public var codec: Codec
    public var bitDepth: Int
    public var dynamicRange: DynamicRange
    /// nil when the file doesn't say; such video is treated as Rec. 709.
    public var color: Color?
    /// HDR10 static metadata, kept as the raw bytes the file holds.
    public var masteringDisplayColorVolume: Data?
    public var contentLightLevelInfo: Data?
    /// Average bits per second of the picture, or 0 when unknown.
    public var dataRate: Double
    public var container: Container
    /// The format of each audio track, in track order.
    public var audioFormats: [AudioFormatID]

    public init(
        codec: Codec, bitDepth: Int = 8, dynamicRange: DynamicRange = .sdr, color: Color? = nil,
        masteringDisplayColorVolume: Data? = nil, contentLightLevelInfo: Data? = nil,
        dataRate: Double = 0, container: Container = .mp4, audioFormats: [AudioFormatID] = [kAudioFormatMPEG4AAC]
    ) {
        self.codec = codec
        self.bitDepth = bitDepth
        self.dynamicRange = dynamicRange
        self.color = color
        self.masteringDisplayColorVolume = masteringDisplayColorVolume
        self.contentLightLevelInfo = contentLightLevelInfo
        self.dataRate = dataRate
        self.container = container
        self.audioFormats = audioFormats
    }

    /// Container chosen by the source's file name: QuickTime files stay QuickTime, anything
    /// else becomes MP4.
    public static func container(for url: URL) -> Container {
        ["mov", "qt"].contains(url.pathExtension.lowercased()) ? .mov : .mp4
    }

    static func load(from asset: AVURLAsset, track: AVAssetTrack) async -> VideoFormat? {
        guard let description = try? await track.load(.formatDescriptions).first else { return nil }
        let dataRate = (try? await track.load(.estimatedDataRate)).map(Double.init) ?? 0
        var audioFormats: [AudioFormatID] = []
        for audio in (try? await asset.loadTracks(withMediaType: .audio)) ?? [] {
            if let format = try? await audio.load(.formatDescriptions).first {
                audioFormats.append(CMFormatDescriptionGetMediaSubType(format))
            }
        }
        var format = VideoFormat(description: description, container: container(for: asset.url), audioFormats: audioFormats)
        format.dataRate = dataRate
        return format
    }

    init(description: CMFormatDescription, container: Container, audioFormats: [AudioFormatID]) {
        let subType = CMFormatDescriptionGetMediaSubType(description)
        let code = Self.fourCharacterString(subType)
        let extensions = CMFormatDescriptionGetExtensions(description) as? [String: Any] ?? [:]
        let atoms = extensions[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String] as? [String: Any] ?? [:]

        switch code {
        case "avc1", "avc3": codec = .h264
        case "hvc1", "hev1", "dvh1", "dvhe": codec = .hevc
        case "apco": codec = .proRes(.proxy)
        case "apcs": codec = .proRes(.lt)
        case "apcn": codec = .proRes(.standard)
        case "apch": codec = .proRes(.hq)
        case "ap4h": codec = .proRes(.p4444)
        case "ap4x": codec = .proRes(.p4444XQ)
        default: codec = .other(code)
        }

        let primaries = extensions[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String
        let transfer = extensions[kCMFormatDescriptionExtension_TransferFunction as String] as? String
        let matrix = extensions[kCMFormatDescriptionExtension_YCbCrMatrix as String] as? String
        if primaries != nil || transfer != nil || matrix != nil {
            color = Color(
                primaries: primaries ?? Color.rec709.primaries,
                transferFunction: transfer ?? Color.rec709.transferFunction,
                yCbCrMatrix: matrix ?? Color.rec709.yCbCrMatrix
            )
        } else {
            color = nil
        }

        // iPhone Dolby Vision is HEVC with a Dolby Vision configuration box next to the usual one.
        let hasDolbyVisionBox = atoms.keys.contains { ["dvcC", "dvvC", "dvwC"].contains($0) }
        if code == "dvh1" || code == "dvhe" || hasDolbyVisionBox {
            dynamicRange = .dolbyVision
        } else if transfer == kCVImageBufferTransferFunction_ITU_R_2100_HLG as String {
            dynamicRange = .hlg
        } else if transfer == kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String {
            dynamicRange = .pq
        } else {
            dynamicRange = .sdr
        }

        var depth: Int?
        if case .proRes(let variant) = codec {
            // The variant fixes the depth; files from other tools sometimes state it wrongly.
            depth = variant.hasAlphaAndFullChroma ? 12 : 10
        }
        if depth == nil { depth = (extensions[kCMFormatDescriptionExtension_BitsPerComponent as String] as? NSNumber)?.intValue }
        if depth == nil, let hvcC = atoms["hvcC"] as? Data, hvcC.count > 17 {
            depth = Int(hvcC[hvcC.startIndex + 17] & 0x07) + 8
        }
        if depth == nil, let avcC = atoms["avcC"] as? Data, avcC.count > 1 {
            // High 10 and above; plain High and below are always 8-bit.
            depth = [110, 122, 244].contains(avcC[avcC.startIndex + 1]) ? 10 : 8
        }
        bitDepth = max(depth ?? 8, dynamicRange.isHDR ? 10 : 8)

        masteringDisplayColorVolume = extensions[kCMFormatDescriptionExtension_MasteringDisplayColorVolume as String] as? Data
        contentLightLevelInfo = extensions[kCMFormatDescriptionExtension_ContentLightLevelInfo as String] as? Data
        dataRate = 0
        self.container = container
        self.audioFormats = audioFormats
    }

    static func fourCharacterString(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        return String(bytes: bytes, encoding: .macOSRoman) ?? String(code)
    }
}

/// What the export writes for a given source and export options: the source's own format
/// wherever the system can write it, so re-encoding loses as little as possible.
public struct VideoEncodingPlan: Equatable, Sendable {
    public enum Codec: Equatable, Sendable {
        case h264, hevc
        case proRes(VideoFormat.ProRes)

        public var name: String {
            switch self {
            case .h264: return "H.264"
            case .hevc: return "HEVC"
            case .proRes(let variant): return variant.name
            }
        }
    }

    public enum AudioHandling: Equatable, Sendable {
        /// Copied as it is, without decoding.
        case copy
        /// Re-encoded to AAC, for audio the output container can't hold.
        case aac
    }

    public var codec: Codec
    public var bitDepth: Int
    public var dynamicRange: VideoFormat.DynamicRange
    public var color: VideoFormat.Color
    /// Average bits per second, or nil for ProRes, whose data rate is fixed by its variant.
    public var bitRate: Double?
    public var container: VideoFormat.Container
    /// The source's codec can't be written, so another one is used.
    public var fellBack: Bool
    public var audio: [AudioHandling]
    public var masteringDisplayColorVolume: Data?
    public var contentLightLevelInfo: Data?

    /// Re-encoding loses a little each time, so the copy gets slightly more bits than the source.
    static let generationMargin = 1.15
    /// Upper limit in bits per pixel per frame, for sources whose data rate means nothing for
    /// H.264 or HEVC (ProRes RAW, Motion JPEG): beyond this, more bits add no visible quality.
    static let maxBitsPerPixel = 0.5

    public init(format: VideoFormat, info: VideoInfo, options: VideoExportOptions) {
        let toSDR = options.dynamicRange == .sdr && format.dynamicRange.isHDR
        let highDepth = format.bitDepth > 8 || format.dynamicRange.isHDR

        switch format.codec {
        case .proRes(let variant):
            codec = .proRes(variant)
            fellBack = false
        case .hevc:
            codec = .hevc
            fellBack = false
        case .h264:
            // The system's H.264 encoder is 8-bit only; HEVC keeps the extra depth.
            codec = highDepth && !toSDR ? .hevc : .h264
            fellBack = codec == .hevc
        case .other:
            codec = highDepth ? .hevc : .h264
            fellBack = true
        }

        switch codec {
        case .proRes(let variant): bitDepth = variant.hasAlphaAndFullChroma ? 12 : 10
        case .h264: bitDepth = 8
        case .hevc: bitDepth = highDepth && !toSDR ? 10 : 8
        }

        if toSDR {
            dynamicRange = .sdr
            color = .rec709
        } else {
            dynamicRange = format.dynamicRange
            color = format.color ?? .rec709
        }
        if dynamicRange == .pq {
            masteringDisplayColorVolume = format.masteringDisplayColorVolume
            contentLightLevelInfo = format.contentLightLevelInfo
        }

        if case .proRes = format.codec {
            container = .mov
        } else {
            container = format.container
        }
        let container = container
        audio = format.audioFormats.map { Self.mp4Holds($0) || container == .mov ? .copy : .aac }

        if case .proRes = codec {
            bitRate = nil
        } else {
            let output = options.renderSize(for: info)
            let outputFPS = options.framesPerSecond(for: info).map(Double.init) ?? max(info.frameRate, 1)
            let outputPixelRate = Double(output.width * output.height) * outputFPS
            let sourcePixelRate = Double(info.size.width * info.size.height) * max(info.frameRate, 1)
            let rate: Double
            if format.dataRate > 0, sourcePixelRate > 0 {
                rate = format.dataRate * (outputPixelRate / sourcePixelRate)
                    * Self.generationMargin * Self.efficiency(from: format.codec, to: codec)
            } else {
                rate = outputPixelRate * (codec == .hevc ? 0.07 : 0.1)
            }
            bitRate = min(rate, outputPixelRate * Self.maxBitsPerPixel).rounded()
        }
    }

    /// How many more bits the output codec needs than the source's for the same picture.
    static func efficiency(from source: VideoFormat.Codec, to output: Codec) -> Double {
        guard case .other(let code) = source else { return 1 }
        switch code {
        case "av01", "vp09": return output == .h264 ? 2 : 1.3
        // Older codecs need more bits than H.264 or HEVC, so their rate is already enough.
        case "mp4v", "mp1v", "mp2v", "jpeg", "mjpa", "mjpb", "dmb1": return 1
        default:
            if code.hasPrefix("hdv") || code.hasPrefix("xd") || code.hasPrefix("dv") { return 1 }
            return 1.3
        }
    }

    /// Audio formats an MP4 file can carry as they are.
    static func mp4Holds(_ format: AudioFormatID) -> Bool {
        [
            kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatMPEG4AAC_LD,
            kAudioFormatMPEG4AAC_ELD, kAudioFormatAppleLossless, kAudioFormatAC3, kAudioFormatEnhancedAC3,
            kAudioFormatMPEGLayer3, kAudioFormatOpus, kAudioFormatFLAC,
        ].contains(format)
    }
}
