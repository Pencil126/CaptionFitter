import CaptionFitterCore
import SwiftUI

/// Chooses what to export and, for video, at what quality.
struct ExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("exportContent") private var contentRaw = ExportContent.srt.rawValue
    @AppStorage("exportResolution") private var resolutionRaw = VideoExportOptions.Resolution.original.rawValue
    @AppStorage("exportFrameRate") private var frameRateRaw = VideoExportOptions.FrameRate.original.rawValue
    @AppStorage("exportDynamicRange") private var dynamicRangeRaw = VideoExportOptions.DynamicRange.original.rawValue
    /// nil until chosen: what the preview shows.
    @State private var chosenTracks: SubtitleTracks?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Export").font(.title3.bold())
                .padding([.horizontal, .top], 20)

            Form {
                Picker("Content", selection: content) {
                    Text("SRT subtitle file").tag(ExportContent.srt)
                    Text("Video with subtitles").tag(ExportContent.video)
                    Text("Both").tag(ExportContent.both)
                }
                .pickerStyle(.radioGroup)
                .brandTint()
                .disabled(!model.hasVideo)

                if model.document.hasSecondaryText {
                    Picker("Subtitles", selection: Binding(get: { tracks }, set: { chosenTracks = $0 })) {
                        Text("Main and secondary").tag(SubtitleTracks.both)
                        Text("Main only").tag(SubtitleTracks.main)
                        Text("Secondary only").tag(SubtitleTracks.secondary)
                    }
                    .help("Lines without a secondary subtitle are left out when only secondary subtitles are exported")
                }

                if let info = model.videoInfo, model.hasVideo {
                    Section {
                        if let format = info.format {
                            LabeledContent("Format") {
                                Text(verbatim: Self.describe(format))
                                    .textSelection(.enabled)
                            }
                        }
                        Picker("Resolution", selection: resolution(info)) {
                            Text("Original (\(Int(info.size.width))×\(Int(info.size.height)))").tag(VideoExportOptions.Resolution.original)
                            ForEach([VideoExportOptions.Resolution.p1080, .p720, .p480].filter { VideoExportOptions.applies($0, to: info) }) {
                                Text(verbatim: "\($0.rawValue)p").tag($0)
                            }
                        }
                        Picker("Frame Rate", selection: frameRate(info)) {
                            Text("Original (\(Self.rate(info.frameRate)) fps)").tag(VideoExportOptions.FrameRate.original)
                            ForEach([VideoExportOptions.FrameRate.fps60, .fps30].filter { VideoExportOptions.applies($0, to: info) }) {
                                Text("\($0.rawValue) fps").tag($0)
                            }
                        }
                        if let format = info.format, format.dynamicRange.isHDR {
                            Picker("Dynamic Range", selection: dynamicRange(info)) {
                                Text("Original (\(format.dynamicRange.name))").tag(VideoExportOptions.DynamicRange.original)
                                Text(verbatim: "SDR").tag(VideoExportOptions.DynamicRange.sdr)
                            }
                            .help("SDR looks right on every screen and site, but loses the extra brightness of HDR.")
                        }
                    } header: {
                        Text("Video")
                    } footer: {
                        if let format = info.format, let plan = SubtitleBurner.plan(for: info, options: options), plan.fellBack {
                            Text("The original format (\(Self.sourceName(format))) can't be written, so the video will be exported as \(Self.outputName(plan)).")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(content.wrappedValue == .srt)
                } else if !model.hasVideo {
                    Text(onlySRTReason)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    let chosen = content.wrappedValue
                    let tracks = tracks
                    let options = options
                    dismiss()
                    // Let the sheet close before the save dialog opens.
                    DispatchQueue.main.async { model.export(chosen, tracks: tracks, options: options) }
                } label: {
                    BrandButtonLabel("Export…")
                }
                .keyboardShortcut(.defaultAction)
                .brandTint()
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 440)
    }

    /// Why there is no choice; only shown for files without a picture.
    private var onlySRTReason: LocalizedStringKey {
        if model.media?.hasVideo == false { return "This file has no picture, so only an SRT subtitle file can be exported." }
        if model.isLocatingMedia { return "Looking for the file…" }
        return "Without its video, only an SRT subtitle file can be exported."
    }

    private var content: Binding<ExportContent> {
        Binding(
            get: { model.hasVideo ? ExportContent(rawValue: contentRaw) ?? .srt : .srt },
            set: { contentRaw = $0.rawValue }
        )
    }

    private var tracks: SubtitleTracks {
        guard model.document.hasSecondaryText else { return .main }
        return chosenTracks ?? (model.showsSecondary ? .both : .main)
    }

    /// The remembered choice, falling back to "original" when it does not apply to this video.
    private func resolution(_ info: VideoInfo) -> Binding<VideoExportOptions.Resolution> {
        Binding(
            get: {
                let saved = VideoExportOptions.Resolution(rawValue: resolutionRaw) ?? .original
                return VideoExportOptions.applies(saved, to: info) ? saved : .original
            },
            set: { resolutionRaw = $0.rawValue }
        )
    }

    private func frameRate(_ info: VideoInfo) -> Binding<VideoExportOptions.FrameRate> {
        Binding(
            get: {
                let saved = VideoExportOptions.FrameRate(rawValue: frameRateRaw) ?? .original
                return VideoExportOptions.applies(saved, to: info) ? saved : .original
            },
            set: { frameRateRaw = $0.rawValue }
        )
    }

    private func dynamicRange(_ info: VideoInfo) -> Binding<VideoExportOptions.DynamicRange> {
        Binding(
            get: {
                let saved = VideoExportOptions.DynamicRange(rawValue: dynamicRangeRaw) ?? .original
                return VideoExportOptions.applies(saved, to: info) ? saved : .original
            },
            set: { dynamicRangeRaw = $0.rawValue }
        )
    }

    private var options: VideoExportOptions {
        guard let info = model.videoInfo else { return VideoExportOptions() }
        return VideoExportOptions(
            resolution: resolution(info).wrappedValue,
            frameRate: frameRate(info).wrappedValue,
            dynamicRange: dynamicRange(info).wrappedValue
        )
    }

    /// Codec, bit depth, dynamic range and data rate, e.g. "HEVC · 10-bit · HLG · 18.2 Mbps".
    /// Names and numbers only, so nothing here needs translating.
    private static func describe(_ format: VideoFormat) -> String {
        var parts = [format.codec.name, "\(format.bitDepth)-bit", format.dynamicRange.name]
        if format.dataRate > 0 { parts.append(String(format: "%.1f Mbps", format.dataRate / 1_000_000)) }
        return parts.joined(separator: " · ")
    }

    /// 10-bit H.264 is the one case where the codec itself can be written but the depth can't.
    private static func sourceName(_ format: VideoFormat) -> String {
        format.codec == .h264 ? "\(format.codec.name) \(format.bitDepth)-bit" : format.codec.name
    }

    private static func outputName(_ plan: VideoEncodingPlan) -> String {
        plan.codec == .hevc ? "\(plan.codec.name) \(plan.bitDepth)-bit" : plan.codec.name
    }

    private static func rate(_ value: Double) -> String {
        abs(value - value.rounded()) < 0.005 ? String(Int(value.rounded())) : String(format: "%.2f", value)
    }
}
