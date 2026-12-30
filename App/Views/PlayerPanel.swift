import AVFoundation
import CaptionFitterCore
import SwiftUI

/// Video preview with the current subtitle drawn on top, plus transport controls.
struct PlayerPanel: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppModel.skipSecondsKey) private var skipSeconds = 5

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                // Also shows through as the letterbox around the video.
                Color.brandNavy
                if model.mediaURL == nil {
                    emptyState
                } else {
                    if !model.hasVideo {
                        Image(systemName: "waveform")
                            .font(.system(size: 56))
                            .foregroundStyle(.white.opacity(0.3))
                    }
                    PlayerSurface(player: model.player, subtitle: PreviewSubtitle(
                        text: model.currentLine?.text ?? "", style: model.style,
                        secondaryText: model.currentLine?.secondaryText ?? "",
                        // Without any secondary subtitles, a video is exported without room for them.
                        secondaryStyle: model.showsSecondary && model.document.hasSecondaryText ? model.secondaryStyle : nil
                    ))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { model.togglePlayback() }

            transport
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
        }
    }

    /// Shown while there is nothing to play. The colours are fixed rather than semantic because
    /// the preview stays navy in both light and dark mode.
    @ViewBuilder private var emptyState: some View {
        if model.isMediaMissing {
            message(
                "Missing File", systemImage: "questionmark.folder",
                details: "The file was moved or deleted, or its disk isn't connected. You can still edit the subtitles and export an SRT file."
            )
        } else if model.media == nil {
            message(
                "No Video or Audio Selected", systemImage: "waveform",
                details: "Drag a file into the window, or press ⌘O to open one"
            )
        }
    }

    private func message(_ title: LocalizedStringKey, systemImage: String, details: LocalizedStringKey) -> some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(Color.brandAmber)
            Text(title)
                .font(.title3.weight(.medium))
                .foregroundStyle(.white)
            Text(details)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.6))
        }
        .multilineTextAlignment(.center)
        .padding()
    }

    private var transport: some View {
        HStack(spacing: 10) {
            Button {
                model.skip(forward: false)
            } label: {
                skipLabel("gobackward")
            }
            .help("Back \(skipSeconds) seconds (⇧←)")

            Button {
                model.togglePlayback()
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 18)
            }
            .keyboardShortcut(.space, modifiers: [])
            .help("Play/Pause (Space)")

            Button {
                model.skip(forward: true)
            } label: {
                skipLabel("goforward")
            }
            .help("Forward \(skipSeconds) seconds (⇧→)")

            Slider(
                value: Binding(get: { model.currentTime }, set: { model.seek(to: $0) }),
                in: 0...max(model.mediaDuration, 0.1)
            )
            .brandTint()

            Text(verbatim: "\(TimeText.string(model.currentTime)) / \(TimeText.string(model.mediaDuration))")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .disabled(model.mediaURL == nil)
    }
}

extension PlayerPanel {
    /// The system has numbered skip icons for a few amounts only; others get the number beside a plain icon.
    @ViewBuilder fileprivate func skipLabel(_ symbol: String) -> some View {
        if [5, 10, 15].contains(skipSeconds) {
            Image(systemName: "\(symbol).\(skipSeconds)")
        } else {
            HStack(spacing: 1) {
                Image(systemName: symbol)
                Text(verbatim: "\(skipSeconds)").font(.caption2).monospacedDigit()
            }
        }
    }
}

/// The subtitle to draw over the video.
struct PreviewSubtitle {
    var text = ""
    var style = SubtitleStyle()
    var secondaryText = ""
    /// nil while secondary subtitles are hidden.
    var secondaryStyle: SecondarySubtitleStyle?
}

/// Hosts the player layer and the subtitle image, drawn by the same renderer as the export.
private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer
    let subtitle: PreviewSubtitle

    func makeNSView(context: Context) -> PlayerSurfaceView {
        let view = PlayerSurfaceView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ view: PlayerSurfaceView, context: Context) {
        view.update(subtitle)
    }
}

final class PlayerSurfaceView: NSView {
    let playerLayer = AVPlayerLayer()
    private let subtitleHost = CALayer()
    private var subtitle = PreviewSubtitle()
    private var renderedKey = ""
    private var videoRectObservation: NSKeyValueObservation?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
        layer?.addSublayer(subtitleHost)
        // The size of the picture is only known some time after a file was opened.
        videoRectObservation = playerLayer.observe(\.videoRect) { [weak self] _, _ in
            DispatchQueue.main.async { self?.render() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Let clicks fall through to SwiftUI so tapping the video toggles playback.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
        render()
    }

    func update(_ subtitle: PreviewSubtitle) {
        self.subtitle = subtitle
        render()
    }

    private func render() {
        // Draw inside the displayed video frame; audio-only media uses the whole view.
        var frame = playerLayer.videoRect
        if frame.isEmpty || frame.width.isNaN || frame.isInfinite { frame = bounds }
        let key = "\(subtitle)|\(frame)"
        guard key != renderedKey else { return }
        renderedKey = key

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        subtitleHost.frame = frame
        subtitleHost.sublayers?.forEach { $0.removeFromSuperlayer() }
        let scale = window?.backingScaleFactor ?? 2
        if let rendered = SubtitleRenderer.render(
            text: subtitle.text, style: subtitle.style,
            secondaryText: subtitle.secondaryText, secondaryStyle: subtitle.secondaryStyle,
            videoSize: frame.size, scale: scale
        ) {
            let line = CALayer()
            line.contents = rendered.image
            line.contentsScale = scale
            line.frame = rendered.frame
            subtitleHost.addSublayer(line)
        }
        CATransaction.commit()
    }
}

/// Appearance controls shared by the preview and the burned-in export.
struct StylePanel: View {
    private enum Track { case main, secondary }

    @Environment(AppModel.self) private var model
    @State private var showFonts = false
    @State private var chosenTrack = Track.main

    var body: some View {
        @Bindable var model = model
        let faces = FontFaces.faces(ofFamily: style.wrappedValue.fontName)

        VStack(spacing: 16) {
            if model.showsSecondary {
                Picker("Subtitles", selection: $chosenTrack) {
                    Text("Main Subtitles").tag(Track.main)
                    Text("Secondary Subtitles").tag(Track.secondary)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .brandTint()
            }

            Form {
                LabeledContent("Font") {
                    Button {
                        showFonts.toggle()
                    } label: {
                        HStack {
                            Text(FontCatalog.displayName(for: style.wrappedValue.fontName))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .popover(isPresented: $showFonts, arrowEdge: .leading) {
                        FontPicker(selection: style.fontName)
                    }
                }
                // Only for fonts that come in more than one weight.
                if faces.count > 1 {
                    Picker("Weight", selection: face(among: faces)) {
                        ForEach(faces) { Text(FontCatalog.weightLabel($0.styleName)).tag($0.postScriptName) }
                    }
                }
                LabeledContent("Size") {
                    // Secondary subtitles start out smaller than the smallest main ones.
                    slider(style.fontScale, in: (track == .main ? 0.03 : 0.02)...0.12, value: percent(style.wrappedValue.fontScale, digits: 1))
                }
                .help("Text height as a share of the picture height")
                ColorPicker("Text Color", selection: color(\.textColor), supportsOpacity: false)
                ColorPicker("Outline Color", selection: color(\.outlineColor), supportsOpacity: false)
                LabeledContent("Outline Width") {
                    slider(style.outlineScale, in: 0...0.2, value: percent(style.wrappedValue.outlineScale, digits: 0))
                }
                .help("Outline width as a share of the text size; 0% means no outline")
                Picker("Shadow", selection: style.shadow) {
                    Text("None", comment: "No shadow").tag(SubtitleStyle.Shadow.none)
                    Text("Soft", comment: "Shadow").tag(SubtitleStyle.Shadow.soft)
                    Text("Strong", comment: "Shadow").tag(SubtitleStyle.Shadow.strong)
                }
                .pickerStyle(.segmented)
                .brandTint()
                switch track {
                case .main:
                    LabeledContent("Position") {
                        slider($model.style.verticalPosition, in: 0...1, value: percent(model.style.verticalPosition, digits: 0))
                    }
                    .help("Where subtitles sit in the picture: 0% is the bottom, 100% the top")
                    LabeledContent("") {
                        HStack(spacing: 6) {
                            Button("Bottom") { model.style.verticalPosition = SubtitleStyle().verticalPosition }
                            Button("Middle") { model.style.verticalPosition = 0.5 }
                            Button("Top") { model.style.verticalPosition = 1 - SubtitleStyle().verticalPosition }
                        }
                        .controlSize(.small)
                    }
                case .secondary:
                    Picker("Placement", selection: $model.secondaryStyle.placement) {
                        Text("Below Main").tag(SecondarySubtitleStyle.Placement.below)
                        Text("Above Main").tag(SecondarySubtitleStyle.Placement.above)
                    }
                    .pickerStyle(.segmented)
                    .brandTint()
                    .help("The position of the main subtitles moves both")
                }
                HStack {
                    Spacer()
                    Button("Restore Defaults") {
                        switch track {
                        case .main: model.style = SubtitleStyle()
                        case .secondary: model.secondaryStyle = SecondarySubtitleStyle()
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 360)
    }

    private var track: Track { model.showsSecondary ? chosenTrack : .main }

    /// The style being edited. Secondary subtitles follow the main ones until changed here.
    private var style: Binding<SubtitleStyle> {
        switch track {
        case .main:
            return Binding(get: { model.style }, set: { model.style = $0 })
        case .secondary:
            return Binding(
                get: { model.secondaryStyle.textStyle(main: model.style) },
                set: { model.secondaryStyle.custom = $0 }
            )
        }
    }

    /// The face in use, by PostScript name. Choosing one also records its weight, so the
    /// closest weight carries over when the font is changed.
    private func face(among faces: [FontFaces.Face]) -> Binding<String> {
        let style = style
        return Binding(
            get: {
                let style = style.wrappedValue
                return FontFaces.resolve(family: style.fontName, weight: style.fontWeight, face: style.fontFace)?.postScriptName ?? ""
            },
            set: { name in
                guard let face = faces.first(where: { $0.postScriptName == name }) else { return }
                style.wrappedValue.fontFace = face.postScriptName
                style.wrappedValue.fontWeight = face.weight
            }
        )
    }

    /// A slider with its current value shown beside it.
    private func slider(_ binding: Binding<Double>, in range: ClosedRange<Double>, value: String) -> some View {
        HStack(spacing: 8) {
            Slider(value: binding, in: range)
                .brandTint()
            Text(value)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 46, alignment: .trailing)
        }
    }

    private func percent(_ value: Double, digits: Int) -> String {
        String(format: "%.\(digits)f%%", value * 100)
    }

    private func color(_ keyPath: WritableKeyPath<SubtitleStyle, RGBAColor>) -> Binding<Color> {
        let style = style
        return Binding(
            get: {
                let value = style.wrappedValue[keyPath: keyPath]
                return Color(.sRGB, red: value.red, green: value.green, blue: value.blue, opacity: value.alpha)
            },
            set: { newValue in
                guard let converted = NSColor(newValue).usingColorSpace(.sRGB) else { return }
                style.wrappedValue[keyPath: keyPath] = RGBAColor(
                    red: converted.redComponent, green: converted.greenComponent, blue: converted.blueComponent
                )
            }
        )
    }
}
