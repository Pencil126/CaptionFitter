import AVFoundation
import CoreImage
import CoreText
import VideoToolbox
#if os(macOS)
import AppKit
/// The platform's own font class, which Core Text reads from attributed strings.
public typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#else
import UIKit
public typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#endif

public struct RGBAColor: Equatable, Codable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let white = RGBAColor(red: 1, green: 1, blue: 1)
    public static let black = RGBAColor(red: 0, green: 0, blue: 0)

    public var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

/// Appearance of subtitles, shared by the on-screen preview and the burned-in export.
/// Sizes are fractions of the video height so the look is the same at any resolution.
public struct SubtitleStyle: Equatable, Codable, Sendable {
    public enum Shadow: String, Codable, CaseIterable, Sendable {
        case none, soft, strong

        public init(from decoder: Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .none
        }
    }

    public var fontName: String
    /// How heavy the letters are, on AppKit's 0–15 scale (5 is regular, 9 is bold).
    /// The family's closest weight is used.
    public var fontWeight: Int
    /// PostScript name of the exact face chosen. Used while it belongs to `fontName`;
    /// after switching family, `fontWeight` picks the nearest face instead.
    public var fontFace: String?
    /// Font size as a fraction of the video height.
    public var fontScale: Double
    public var textColor: RGBAColor
    public var outlineColor: RGBAColor
    /// Outline thickness as a fraction of the font size (0 disables the outline).
    public var outlineScale: Double
    public var shadow: Shadow
    /// Where the subtitle sits between the bottom (0) and the top (1) of the picture.
    /// The text stays inside the frame at either end.
    public var verticalPosition: Double

    public init(fontName: String = "PingFang TC", fontWeight: Int = 9, fontFace: String? = nil,
                fontScale: Double = 0.05, textColor: RGBAColor = .white,
                outlineColor: RGBAColor = .black, outlineScale: Double = 0, shadow: Shadow = .none,
                verticalPosition: Double = 0.08) {
        self.fontName = fontName
        self.fontWeight = fontWeight
        self.fontFace = fontFace
        self.fontScale = fontScale
        self.textColor = textColor
        self.outlineColor = outlineColor
        self.outlineScale = outlineScale
        self.shadow = shadow
        self.verticalPosition = verticalPosition
    }

    private enum CodingKeys: String, CodingKey {
        case fontName, fontWeight, fontFace, fontScale, textColor, outlineColor, outlineScale, shadow, verticalPosition
        // Written by earlier versions: an edge and a distance from it.
        case position, marginScale
    }

    public init(from decoder: Decoder) throws {
        let defaults = SubtitleStyle()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        fontName = try values.decodeIfPresent(String.self, forKey: .fontName) ?? defaults.fontName
        fontWeight = try values.decodeIfPresent(Int.self, forKey: .fontWeight) ?? defaults.fontWeight
        fontFace = try values.decodeIfPresent(String.self, forKey: .fontFace)
        fontScale = try values.decodeIfPresent(Double.self, forKey: .fontScale) ?? defaults.fontScale
        textColor = try values.decodeIfPresent(RGBAColor.self, forKey: .textColor) ?? defaults.textColor
        outlineColor = try values.decodeIfPresent(RGBAColor.self, forKey: .outlineColor) ?? defaults.outlineColor
        outlineScale = try values.decodeIfPresent(Double.self, forKey: .outlineScale) ?? defaults.outlineScale
        shadow = try values.decodeIfPresent(Shadow.self, forKey: .shadow) ?? defaults.shadow
        if let position = try values.decodeIfPresent(Double.self, forKey: .verticalPosition) {
            verticalPosition = min(max(position, 0), 1)
        } else if let margin = try values.decodeIfPresent(Double.self, forKey: .marginScale) {
            let top = try values.decodeIfPresent(String.self, forKey: .position) == "top"
            verticalPosition = min(max(top ? 1 - margin : margin, 0), 1)
        } else {
            verticalPosition = defaults.verticalPosition
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(fontName, forKey: .fontName)
        try values.encode(fontWeight, forKey: .fontWeight)
        try values.encodeIfPresent(fontFace, forKey: .fontFace)
        try values.encode(fontScale, forKey: .fontScale)
        try values.encode(textColor, forKey: .textColor)
        try values.encode(outlineColor, forKey: .outlineColor)
        try values.encode(outlineScale, forKey: .outlineScale)
        try values.encode(shadow, forKey: .shadow)
        try values.encode(verticalPosition, forKey: .verticalPosition)
    }

    /// Blur, drop and opacity of the shadow, the first two as fractions of the font size.
    var shadowMetrics: (blur: Double, offset: Double, alpha: Double)? {
        switch shadow {
        case .none: return nil
        case .soft: return (0.12, 0.04, 0.65)
        case .strong: return (0.05, 0.08, 0.9)
        }
    }

    /// `fontName` may be a family name ("PingFang TC") or a PostScript name.
    public func font(videoHeight: CGFloat) -> PlatformFont {
        let size = max(8, videoHeight * fontScale)
        if let face = FontFaces.resolve(family: fontName, weight: fontWeight, face: fontFace),
           let font = PlatformFont(name: face.postScriptName, size: size) {
            return font
        }
        return PlatformFont(name: fontName, size: size) ?? .boldSystemFont(ofSize: size)
    }

    private static func attributeColor(_ color: RGBAColor, fallback: PlatformColor) -> PlatformColor {
        #if os(macOS)
        return NSColor(cgColor: color.cgColor) ?? fallback
        #else
        return UIColor(cgColor: color.cgColor)
        #endif
    }

    /// The styled text for one drawing pass. The outline pass strokes the glyph edges and is
    /// drawn underneath the fill pass, so the outline grows outwards and never thins the glyphs.
    func attributedString(_ text: String, videoHeight: CGFloat, outlinePass: Bool) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font(videoHeight: videoHeight),
            .paragraphStyle: paragraph,
            .foregroundColor: Self.attributeColor(textColor, fallback: .white),
        ]
        if outlinePass {
            attributes[.strokeColor] = Self.attributeColor(outlineColor, fallback: .black)
            // A positive width strokes only. It is a percentage of the font size and the stroke is
            // centred on the glyph edge, so double it to get the requested thickness outside.
            attributes[.strokeWidth] = outlineScale * 200
        }
        return NSAttributedString(string: text, attributes: attributes)
    }
}

/// Appearance of the secondary subtitle. It is stacked with the main one, and the main
/// style's `verticalPosition` places the pair, so they never overlap.
public struct SecondarySubtitleStyle: Equatable, Codable, Sendable {
    /// Which side of the main subtitle it goes on.
    public enum Placement: String, Codable, CaseIterable, Sendable {
        case below, above

        public init(from decoder: Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .below
        }
    }

    public var placement: Placement
    /// nil follows the main subtitle's look, at a smaller size.
    public var custom: SubtitleStyle?

    /// Size next to the main subtitle while it follows the main style.
    static let relativeSize = 0.7

    public init(placement: Placement = .below, custom: SubtitleStyle? = nil) {
        self.placement = placement
        self.custom = custom
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        placement = try values.decodeIfPresent(Placement.self, forKey: .placement) ?? .below
        custom = try values.decodeIfPresent(SubtitleStyle.self, forKey: .custom)
    }

    /// The style the text is drawn in.
    public func textStyle(main: SubtitleStyle) -> SubtitleStyle {
        if let custom { return custom }
        var style = main
        style.fontScale *= Self.relativeSize
        return style
    }
}

/// The weights a font family comes in.
public enum FontFaces {
    public struct Face: Equatable, Identifiable, Sendable {
        public var postScriptName: String
        /// The face's own name for its style, e.g. "Semibold".
        public var styleName: String
        /// AppKit's 0–15 scale (5 is regular, 9 is bold), on every platform.
        public var weight: Int
        public var id: String { postScriptName }
    }

    /// The upright faces of a family, lightest first. Italic and condensed variants are
    /// left out unless the family has nothing else.
    public static func faces(ofFamily family: String) -> [Face] {
        cache.faces(family)
    }

    /// The face to draw with: `face` if the family has it, otherwise the closest weight.
    public static func resolve(family: String, weight: Int, face: String?) -> Face? {
        let faces = faces(ofFamily: family)
        if let face, let exact = faces.first(where: { $0.postScriptName == face }) { return exact }
        // Ties go to the heavier face, which reads better over video.
        return faces.min { (abs($0.weight - weight), -$0.weight) < (abs($1.weight - weight), -$1.weight) }
    }

    private static let cache = Cache()

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var known: [String: [Face]] = [:]

        func faces(_ family: String) -> [Face] {
            lock.lock()
            defer { lock.unlock() }
            if let faces = known[family] { return faces }
            let faces = Self.load(family)
            known[family] = faces
            return faces
        }

        private static func load(_ family: String) -> [Face] {
            // Saved styles hold AppKit's weights, so on the Mac they keep coming from AppKit.
            #if os(macOS)
            return FontFaces.uprightFaces(FontFaces.appKitMembers(ofFamily: family))
            #else
            return FontFaces.uprightFaces(FontFaces.coreTextMembers(ofFamily: family))
            #endif
        }
    }

    /// One face of a family, with what is needed to choose among them.
    struct Member {
        var face: Face
        var isItalic: Bool
        /// Narrow, condensed, compressed or expanded.
        var isSqueezed: Bool
        /// Core Text's finer weight (-1…1), which tells apart faces AppKit ranks the same.
        var fineWeight: Double
    }

    static func uprightFaces(_ members: [Member]) -> [Face] {
        var chosen = members.filter { !$0.isItalic && !$0.isSqueezed }
        if chosen.isEmpty { chosen = members.filter { !$0.isItalic } }
        if chosen.isEmpty { chosen = members }
        return chosen
            .sorted { ($0.face.weight, $0.fineWeight) < ($1.face.weight, $1.fineWeight) }
            .map { $0.face }
    }

    #if os(macOS)
    static func appKitMembers(ofFamily family: String) -> [Member] {
        let italic = Int(NSFontTraitMask.italicFontMask.rawValue)
        let squeezed = Int(NSFontTraitMask.narrowFontMask.rawValue | NSFontTraitMask.expandedFontMask.rawValue
            | NSFontTraitMask.condensedFontMask.rawValue | NSFontTraitMask.compressedFontMask.rawValue)
        return (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []).compactMap { entry in
            guard entry.count >= 4, let name = entry[0] as? String, let style = entry[1] as? String,
                  let weight = entry[2] as? Int, let traits = entry[3] as? Int else { return nil }
            let descriptor = NSFontDescriptor(name: name, size: 12)
            let fine = ((descriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any])?[.weight] as? Double) ?? 0
            return Member(
                face: Face(postScriptName: name, styleName: style, weight: weight),
                isItalic: traits & italic != 0, isSqueezed: traits & squeezed != 0, fineWeight: fine
            )
        }
    }
    #endif

    /// The same listing without AppKit's font manager, which only the Mac has.
    static func coreTextMembers(ofFamily family: String) -> [Member] {
        let query = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        let matches = (CTFontDescriptorCreateMatchingFontDescriptors(query, nil) as? [CTFontDescriptor]) ?? []
        return matches.compactMap { descriptor in
            guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String else { return nil }
            let style = (CTFontDescriptorCopyAttribute(descriptor, kCTFontStyleNameAttribute) as? String) ?? ""
            let traits = (CTFontDescriptorCopyAttribute(descriptor, kCTFontTraitsAttribute) as? [CFString: Any]) ?? [:]
            let fine = (traits[kCTFontWeightTrait] as? Double) ?? 0
            let symbolic = CTFontSymbolicTraits(rawValue: (traits[kCTFontSymbolicTrait] as? UInt32) ?? 0)
            return Member(
                face: Face(postScriptName: name, styleName: style, weight: appKitWeight(coreTextWeight: fine)),
                isItalic: symbolic.contains(.traitItalic),
                isSqueezed: !symbolic.isDisjoint(with: [.traitCondensed, .traitExpanded]),
                fineWeight: fine
            )
        }
    }

    /// AppKit's 0–15 weight for a Core Text weight (-1…1). AppKit also reads the style name,
    /// so for a few fonts this is a step away from what AppKit itself reports.
    static func appKitWeight(coreTextWeight weight: Double) -> Int {
        switch weight {
        case ..<(-0.7): return 2
        case ..<(-0.3): return 3
        case ..<(-0.1): return 4
        case ..<0.1: return 5
        case ..<0.27: return 6
        case ..<0.37: return 8
        case ..<0.48: return 9
        case ..<0.58: return 10
        case ..<0.66: return 11
        case ..<0.78: return 12
        default: return 14
        }
    }
}

/// Draws one subtitle to an image. The preview and the burned-in export both use this,
/// so what is shown while editing is what ends up in the video.
public enum SubtitleRenderer {
    public struct Rendered {
        public var image: CGImage
        /// Where the image goes in a video frame whose origin is at the bottom-left, in points.
        public var frame: CGRect
    }

    /// - Parameters:
    ///   - secondaryStyle: nil leaves the secondary subtitle out. Otherwise a line without
    ///     secondary text still gets the empty row, so the main subtitle doesn't jump up and
    ///     down between lines that have one and lines that don't.
    ///   - scale: pixels per point (1 for export, the screen's backing scale for preview).
    public static func render(
        text: String, style: SubtitleStyle,
        secondaryText: String = "", secondaryStyle: SecondarySubtitleStyle? = nil,
        videoSize: CGSize, scale: CGFloat = 1
    ) -> Rendered? {
        guard videoSize.width > 1, videoSize.height > 1 else { return nil }
        // From top to bottom.
        var blocks = [Block(text, style: style, videoSize: videoSize)]
        if let secondaryStyle {
            let textStyle = secondaryStyle.textStyle(main: style)
            let secondary = Block(secondaryText, style: textStyle, videoSize: videoSize)
                ?? Block("A", style: textStyle, videoSize: videoSize, isDrawn: false)
            blocks.insert(secondary, at: secondaryStyle.placement == .below ? 1 : 0)
        }
        let stack = blocks.compactMap { $0 }
        guard stack.contains(where: \.isDrawn) else { return nil }

        let pad = stack.map(\.pad).max() ?? 0
        let width = (stack.map(\.size.width).max() ?? 0) + pad * 2
        let height = stack.map(\.size.height).reduce(0, +) + pad * 2
        guard let context = CGContext(
            data: nil, width: Int(ceil(width * scale)), height: Int(ceil(height * scale)),
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setLineJoin(.round)

        var top = height - pad
        for block in stack {
            top -= block.size.height
            if block.isDrawn { block.draw(in: context, at: CGPoint(x: (width - block.size.width) / 2, y: top), scale: scale) }
        }

        guard let image = context.makeImage() else { return nil }
        let y = max(0, videoSize.height - height) * min(max(style.verticalPosition, 0), 1)
        return Rendered(image: image, frame: CGRect(x: (videoSize.width - width) / 2, y: y, width: width, height: height))
    }

    /// One subtitle, measured and ready to draw.
    private struct Block {
        let text: String
        let style: SubtitleStyle
        let videoHeight: CGFloat
        let fontSize: CGFloat
        /// Size of the text itself.
        let size: CGSize
        /// Room needed around the text for the outline and the shadow.
        let pad: CGFloat
        /// False for a block that only keeps its place.
        let isDrawn: Bool
        private let fill: CTFramesetter

        /// nil when there is no text.
        init?(_ text: String, style: SubtitleStyle, videoSize: CGSize, isDrawn: Bool = true) {
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            self.text = text
            self.style = style
            self.isDrawn = isDrawn
            videoHeight = videoSize.height
            fill = CTFramesetterCreateWithAttributedString(style.attributedString(text, videoHeight: videoHeight, outlinePass: false))
            let textSize = CTFramesetterSuggestFrameSizeWithConstraints(
                fill, CFRange(location: 0, length: 0), nil,
                CGSize(width: videoSize.width * 0.9, height: .greatestFiniteMagnitude), nil
            )
            size = CGSize(width: ceil(textSize.width), height: ceil(textSize.height))
            fontSize = max(8, videoHeight * style.fontScale)
            pad = ceil(fontSize * (style.outlineScale + (style.shadowMetrics.map { $0.blur + $0.offset } ?? 0))) + 2
        }

        func draw(in context: CGContext, at origin: CGPoint, scale: CGFloat) {
            context.saveGState()
            defer { context.restoreGState() }
            let path = CGPath(rect: CGRect(origin: origin, size: size), transform: nil)
            let shadow = style.shadowMetrics
            if let shadow {
                // One shadow for outline and fill together. Shadow sizes are in pixels, not points.
                context.setShadow(
                    offset: CGSize(width: 0, height: -fontSize * shadow.offset * scale),
                    blur: fontSize * shadow.blur * scale,
                    color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: shadow.alpha)
                )
                context.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            if style.outlineScale > 0 {
                let outline = CTFramesetterCreateWithAttributedString(style.attributedString(text, videoHeight: videoHeight, outlinePass: true))
                CTFrameDraw(CTFramesetterCreateFrame(outline, CFRange(location: 0, length: 0), path, nil), context)
            }
            CTFrameDraw(CTFramesetterCreateFrame(fill, CFRange(location: 0, length: 0), path, nil), context)
            if shadow != nil { context.endTransparencyLayer() }
        }
    }
}

/// Picture size, frame rate and encoding of a video.
public struct VideoInfo: Equatable, Sendable {
    /// As displayed, with any rotation applied.
    public var size: CGSize
    public var frameRate: Double
    /// nil when the encoding couldn't be read.
    public var format: VideoFormat?

    public init(size: CGSize, frameRate: Double, format: VideoFormat? = nil) {
        self.size = size
        self.frameRate = frameRate
        self.format = format
    }

    /// The "p" number: 1080 for both 1920×1080 and an upright 1080×1920.
    public var shortSide: Double { min(size.width, size.height) }

    public static func load(from url: URL) async -> VideoInfo? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (natural, transform, rate) = try? await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        else { return nil }
        let size = natural.applying(transform)
        return VideoInfo(
            size: CGSize(width: abs(size.width), height: abs(size.height)),
            frameRate: Double(rate),
            format: await VideoFormat.load(from: asset, track: track)
        )
    }
}

/// Picture quality of an exported video. Neither setting ever goes above the source.
public struct VideoExportOptions: Equatable, Sendable {
    public enum Resolution: Int, CaseIterable, Identifiable, Sendable {
        case original = 0, p480 = 480, p720 = 720, p1080 = 1080
        public var id: Int { rawValue }
    }

    public enum FrameRate: Int, CaseIterable, Identifiable, Sendable {
        case original = 0, fps30 = 30, fps60 = 60
        public var id: Int { rawValue }
    }

    public enum DynamicRange: String, CaseIterable, Identifiable, Sendable {
        /// Keep HDR video HDR.
        case original
        /// Tone-map HDR video to SDR, for players and sites that show HDR badly.
        case sdr
        public var id: String { rawValue }
    }

    public var resolution: Resolution
    public var frameRate: FrameRate
    public var dynamicRange: DynamicRange

    public init(resolution: Resolution = .original, frameRate: FrameRate = .original, dynamicRange: DynamicRange = .original) {
        self.resolution = resolution
        self.frameRate = frameRate
        self.dynamicRange = dynamicRange
    }

    /// Whether this resolution would shrink the video (enlarging is never done).
    public static func applies(_ resolution: Resolution, to info: VideoInfo) -> Bool {
        resolution == .original || Double(resolution.rawValue) < info.shortSide - 0.5
    }

    /// Whether this frame rate would lower the video's (frames are never invented).
    public static func applies(_ frameRate: FrameRate, to info: VideoInfo) -> Bool {
        frameRate == .original || Double(frameRate.rawValue) < info.frameRate - 0.5
    }

    /// Whether converting to SDR means anything: only HDR video can be converted.
    public static func applies(_ dynamicRange: DynamicRange, to info: VideoInfo) -> Bool {
        dynamicRange == .original || info.format?.dynamicRange.isHDR == true
    }

    /// The exported picture size: the short side becomes the chosen resolution, the shape is
    /// kept, and both sides are even as video encoders require.
    public func renderSize(for info: VideoInfo) -> CGSize {
        guard resolution != .original, Self.applies(resolution, to: info) else { return info.size }
        let scale = Double(resolution.rawValue) / info.shortSide
        func even(_ value: Double) -> Double { max(2, (value * scale / 2).rounded() * 2) }
        return CGSize(width: even(info.size.width), height: even(info.size.height))
    }

    /// The exported frame rate, or nil to keep the source's.
    public func framesPerSecond(for info: VideoInfo) -> Int? {
        frameRate != .original && Self.applies(frameRate, to: info) ? frameRate.rawValue : nil
    }
}

/// Renders subtitles permanently into a copy of the video.
public enum SubtitleBurner {
    public enum BurnError: LocalizedError {
        case noVideoTrack
        case cannotExport
        case exportFailed(String)

        public var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "This file has no video track, so subtitles can't be burned in."
            case .cannotExport: return "Can't create the video export session."
            case .exportFailed(let reason): return "Video export failed: \(reason)"
            }
        }
    }

    /// What the export writes for this video and these options, or nil when the video's
    /// encoding couldn't be read.
    public static func plan(for info: VideoInfo, options: VideoExportOptions) -> VideoEncodingPlan? {
        info.format.map { VideoEncodingPlan(format: $0, info: info, options: options) }
    }

    /// - Parameter secondaryStyle: nil leaves the lines' secondary subtitles out.
    public static func burn(
        lines: [SubtitleLine],
        style: SubtitleStyle,
        secondaryStyle: SecondarySubtitleStyle? = nil,
        source: URL,
        destination: URL,
        options: VideoExportOptions = VideoExportOptions(),
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let asset = AVURLAsset(url: source)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard !videoTracks.isEmpty, let info = await VideoInfo.load(from: source) else { throw BurnError.noVideoTrack }
        guard let plan = plan(for: info, options: options) else { throw BurnError.cannotExport }
        let duration = try await asset.load(.duration).seconds
        let renderSize = options.renderSize(for: info)
        let frame = CGRect(origin: .zero, size: renderSize)

        // AVAssetWriter refuses to overwrite, and the save dialog has already confirmed replacing.
        try? FileManager.default.removeItem(at: destination)
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: destination, fileType: plan.container == .mov ? .mov : .mp4)
        } catch {
            throw BurnError.exportFailed(error.localizedDescription)
        }
        guard let (videoSettings, color) = videoSettings(for: plan, size: renderSize, writer: writer) else {
            throw BurnError.cannotExport
        }

        // Composite the subtitle for each frame's time. Only the line on screen is rendered
        // (and cached), so memory stays flat however long the video is.
        let overlay = OverlayProvider(lines: lines, style: style, secondaryStyle: secondaryStyle, duration: duration)
        let composition = try await AVMutableVideoComposition.videoComposition(with: asset) { request in
            var image = request.sourceImage
            // Fit the picture to the output size first, so the subtitle is drawn at full sharpness.
            let extent = image.extent
            if abs(extent.width - renderSize.width) > 0.5 || abs(extent.height - renderSize.height) > 0.5 {
                image = image
                    .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
                    .applyingFilter("CILanczosScaleTransform", parameters: [
                        kCIInputScaleKey: renderSize.height / extent.height,
                        kCIInputAspectRatioKey: (renderSize.width / extent.width) / (renderSize.height / extent.height),
                    ])
            }
            if let subtitle = overlay.image(at: request.compositionTime.seconds, videoSize: renderSize) {
                image = subtitle.composited(over: image)
            }
            request.finish(with: image.cropped(to: frame), context: nil)
        }
        composition.renderSize = renderSize
        if let rate = options.framesPerSecond(for: info) {
            composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(rate))
            // Otherwise frames keep the source track's timing and the setting above is ignored.
            composition.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
        }
        // The composition works in the output's color space; asking for Rec. 709 from an HDR
        // source is what makes AVFoundation tone-map it to SDR.
        composition.colorPrimaries = color.primaries
        composition.colorTransferFunction = color.transferFunction
        composition.colorYCbCrMatrix = color.yCbCrMatrix
        if plan.dynamicRange == .dolbyVision {
            // The source's Dolby Vision metadata no longer fits the changed frames, so new metadata is made from them.
            composition.perFrameHDRDisplayMetadataPolicy = .generate
        }

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw BurnError.exportFailed(error.localizedDescription)
        }
        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: videoTracks,
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat(for: plan)]
        )
        videoOutput.videoComposition = composition
        videoOutput.alwaysCopiesSampleData = false
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = false
        guard reader.canAdd(videoOutput), writer.canAdd(videoInput) else { throw BurnError.cannotExport }
        reader.add(videoOutput)
        writer.add(videoInput)

        let session = WritingSession(reader: reader, writer: writer)
        var pumps = [Pump(output: videoOutput, input: videoInput, session: session, reportsProgress: true)]
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        for (index, track) in audioTracks.enumerated() {
            let handling = index < plan.audio.count ? plan.audio[index] : .aac
            if let pump = await audioPump(for: track, handling: handling, session: session) {
                pumps.append(pump)
            }
        }
        writer.metadata = (try? await asset.load(.metadata)) ?? []
        // Not optimized for network use: that rewrites the file through a temporary copy beside
        // it, which is left behind and which the sandbox doesn't allow.

        func discard() {
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: destination)
        }
        guard reader.startReading() else {
            discard()
            throw BurnError.exportFailed(reader.error?.localizedDescription ?? "")
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            discard()
            throw BurnError.exportFailed(writer.error?.localizedDescription ?? "")
        }
        writer.startSession(atSourceTime: .zero)

        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                for pump in pumps {
                    group.addTask { await pump.run(duration: duration, progress: progress) }
                }
            }
        } onCancel: {
            session.stop()
        }

        if session.isStopped { reader.cancelReading() }
        if Task.isCancelled {
            discard()
            throw CancellationError()
        }
        if reader.status == .failed || writer.status == .failed {
            let reason = (writer.error ?? reader.error)?.localizedDescription ?? ""
            discard()
            throw BurnError.exportFailed(reason)
        }
        await writer.finishWriting()
        guard writer.status == .completed else {
            let reason = writer.error?.localizedDescription ?? ""
            try? FileManager.default.removeItem(at: destination)
            throw BurnError.exportFailed(reason)
        }
        progress(1)
    }

    /// Writer settings for the plan, and the color they write. Each fallback drops something
    /// the writer may not take on this Mac, ending at Rec. 709, which every encoder accepts.
    static func videoSettings(for plan: VideoEncodingPlan, size: CGSize, writer: AVAssetWriter) -> ([String: Any], VideoFormat.Color)? {
        let codec: AVVideoCodecType
        var compression: [String: Any] = [:]
        switch plan.codec {
        case .h264:
            codec = .h264
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        case .hevc:
            codec = .hevc
            compression[AVVideoProfileLevelKey] = (plan.bitDepth > 8 ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel) as String
        case .proRes(let variant):
            let codes: [VideoFormat.ProRes: String] = [
                .proxy: "apco", .lt: "apcs", .standard: "apcn", .hq: "apch", .p4444: "ap4h", .p4444XQ: "ap4x",
            ]
            codec = AVVideoCodecType(rawValue: codes[variant] ?? "apcn")
        }
        if let rate = plan.bitRate { compression[AVVideoAverageBitRateKey] = Int(rate) }
        if plan.codec == .hevc, plan.dynamicRange == .hlg || plan.dynamicRange == .pq {
            // Left to itself the encoder adds Dolby Vision metadata to HDR it writes; the output
            // carries only the HDR the source has, so it's added for Dolby Vision sources alone.
            compression[kVTCompressionPropertyKey_HDRMetadataInsertionMode as String] = kVTHDRMetadataInsertionMode_None as String
        }
        var full = compression
        if let data = plan.masteringDisplayColorVolume { full[kVTCompressionPropertyKey_MasteringDisplayColorVolume as String] = data }
        if let data = plan.contentLightLevelInfo { full[kVTCompressionPropertyKey_ContentLightLevelInfo as String] = data }
        if plan.dynamicRange == .dolbyVision { full[kVTCompressionPropertyKey_PreserveDynamicHDRMetadata as String] = true }

        for color in [plan.color, .rec709] {
            for properties in [full, compression, [:]] {
                var settings: [String: Any] = [
                    AVVideoCodecKey: codec,
                    AVVideoWidthKey: Int(size.width),
                    AVVideoHeightKey: Int(size.height),
                    AVVideoColorPropertiesKey: [
                        AVVideoColorPrimariesKey: color.primaries,
                        AVVideoTransferFunctionKey: color.transferFunction,
                        AVVideoYCbCrMatrixKey: color.yCbCrMatrix,
                    ],
                ]
                if !properties.isEmpty { settings[AVVideoCompressionPropertiesKey] = properties }
                if writer.canApply(outputSettings: settings, forMediaType: .video) { return (settings, color) }
            }
        }
        return nil
    }

    /// Frames are handed to the encoder at the plan's bit depth, so 10-bit and HDR video
    /// never pass through 8 bits.
    static func pixelFormat(for plan: VideoEncodingPlan) -> OSType {
        switch plan.codec {
        case .proRes(let variant):
            return variant.hasAlphaAndFullChroma ? kCVPixelFormatType_4444AYpCbCr16 : kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
        case .h264, .hevc:
            return plan.bitDepth > 8 ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
    }

    /// Copies the audio track as it is, or re-encodes it to AAC when copying isn't possible.
    private static func audioPump(for track: AVAssetTrack, handling: VideoEncodingPlan.AudioHandling, session: WritingSession) async -> Pump? {
        let reader = session.reader, writer = session.writer
        let hint = try? await track.load(.formatDescriptions).first
        if handling == .copy, let hint {
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: hint)
            if reader.canAdd(output), writer.canAdd(input) {
                reader.add(output)
                writer.add(input)
                return Pump(output: output, input: input, session: session, reportsProgress: false)
            }
        }

        let description = hint.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        let sourceChannels = max(1, Int(description?.mChannelsPerFrame ?? 2))
        let sampleRate = min(max(description?.mSampleRate ?? 48_000, 8_000), 48_000)
        var layoutData: Data?
        if let hint {
            var size = 0
            if let layout = CMAudioFormatDescriptionGetChannelLayout(hint, sizeOut: &size), size > 0 {
                layoutData = Data(bytes: layout, count: size)
            }
        }
        // Surround sound keeps its channels when the encoder takes its layout; otherwise it becomes stereo.
        var candidates: [(channels: Int, settings: [String: Any])] = []
        if sourceChannels > 2, let layoutData {
            candidates.append((sourceChannels, [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: sourceChannels, AVSampleRateKey: sampleRate,
                AVEncoderBitRateKey: min(64_000 * sourceChannels, 512_000), AVChannelLayoutKey: layoutData,
            ]))
        }
        let channels = min(sourceChannels, 2)
        candidates.append((channels, [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: channels, AVSampleRateKey: sampleRate,
            AVEncoderBitRateKey: channels == 1 ? 128_000 : 256_000,
        ]))
        guard let chosen = candidates.first(where: { writer.canApply(outputSettings: $0.settings, forMediaType: .audio) }) else { return nil }

        var decode: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM]
        if chosen.channels < sourceChannels { decode[AVNumberOfChannelsKey] = chosen.channels }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: decode)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: chosen.settings)
        guard reader.canAdd(output), writer.canAdd(input) else { return nil }
        reader.add(output)
        writer.add(input)
        return Pump(output: output, input: input, session: session, reportsProgress: false)
    }
}

/// The reader and writer of one export, shared with the cancellation handler and the
/// queues that move samples between them.
private final class WritingSession: @unchecked Sendable {
    let reader: AVAssetReader
    let writer: AVAssetWriter
    private let lock = NSLock()
    private var stopped = false

    init(reader: AVAssetReader, writer: AVAssetWriter) {
        self.reader = reader
        self.writer = writer
    }

    var isStopped: Bool { lock.withLock { stopped } }

    /// Ends each track before its next sample. Cancelling the reader right away isn't safe:
    /// a track that is just reading a sample may then wait for it forever.
    func stop() {
        lock.withLock { stopped = true }
    }
}

/// Moves one track's samples from the reader to the writer whenever the writer is ready.
private final class Pump: @unchecked Sendable {
    let output: AVAssetReaderOutput
    let input: AVAssetWriterInput
    let session: WritingSession
    let reportsProgress: Bool
    private let queue = DispatchQueue(label: "CaptionFitter.export.track")
    /// Only touched on `queue`.
    private var finished = false

    init(output: AVAssetReaderOutput, input: AVAssetWriterInput, session: WritingSession, reportsProgress: Bool) {
        self.output = output
        self.input = input
        self.session = session
        self.reportsProgress = reportsProgress
    }

    func run(duration: Double, progress: @escaping @Sendable (Double) -> Void) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) { [self] in
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    guard session.writer.status == .writing, !session.isStopped, let sample = output.copyNextSampleBuffer() else {
                        // Ends normally, or after cancellation or a failure; the caller tells which.
                        if session.writer.status == .writing { input.markAsFinished() }
                        finished = true
                        continuation.resume()
                        return
                    }
                    if reportsProgress, duration > 0 {
                        progress(min(max(CMSampleBufferGetPresentationTimeStamp(sample).seconds / duration, 0), 1))
                    }
                    if !input.append(sample) {
                        // The writer failed; stop the other tracks too instead of leaving them waiting.
                        session.stop()
                        finished = true
                        continuation.resume()
                        return
                    }
                }
            }
        }
    }
}

/// Finds and renders the subtitle for a given time; safe to call from the export queue.
private final class OverlayProvider: @unchecked Sendable {
    private let lines: [SubtitleLine]
    private let style: SubtitleStyle
    private let secondaryStyle: SecondarySubtitleStyle?
    private let lock = NSLock()
    private var cachedID: SubtitleLine.ID?
    private var cachedImage: CIImage?

    init(lines: [SubtitleLine], style: SubtitleStyle, secondaryStyle: SecondarySubtitleStyle?, duration: Double) {
        self.lines = lines.filter { $0.end > $0.start && $0.start < duration }.sorted { $0.start < $1.start }
        self.style = style
        self.secondaryStyle = secondaryStyle
    }

    func image(at time: Double, videoSize: CGSize) -> CIImage? {
        // Latest line that has started and not yet ended, matching the preview.
        guard let line = lines.last(where: { $0.start <= time && time < $0.end }) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if cachedID == line.id { return cachedImage }
        cachedID = line.id
        cachedImage = SubtitleRenderer.render(
            text: line.text, style: style,
            secondaryText: line.secondaryText, secondaryStyle: secondaryStyle, videoSize: videoSize
        ).map { rendered in
            CIImage(cgImage: rendered.image)
                .transformed(by: CGAffineTransform(
                    scaleX: rendered.frame.width / CGFloat(rendered.image.width),
                    y: rendered.frame.height / CGFloat(rendered.image.height)
                ))
                .transformed(by: CGAffineTransform(translationX: rendered.frame.minX, y: rendered.frame.minY))
        }
        return cachedImage
    }
}
