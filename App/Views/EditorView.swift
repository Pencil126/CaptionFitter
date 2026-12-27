import CaptionFitterCore
import SwiftUI

/// Edits the open project: setup on the left, the player and the subtitles on the right.
struct EditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showStyle = false

    var body: some View {
        @Bindable var model = model

        VStack(spacing: 0) {
            if let reason = model.saveError {
                saveProblem(reason)
                Divider()
            }
            HSplitView {
                SetupPanel()
                    .frame(minWidth: 320, idealWidth: 360, maxWidth: 460)

                VSplitView {
                    PlayerPanel()
                        .frame(minHeight: 220, idealHeight: 380)
                    SubtitleEditor()
                        .frame(minHeight: 200)
                }
                .frame(minWidth: 520)
            }
        }
        .navigationTitle(model.projectName)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    model.closeProject()
                } label: {
                    Label("Projects", systemImage: "chevron.left")
                        .labelStyle(.titleAndIcon)
                }
                .disabled(model.isWorking)
                .help("Go back to the list. Your work is saved.")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    TagMenu(projects: [model.info]) { model.setTag($0, isOn: $1) }
                } label: {
                    Label("Tags", systemImage: "tag")
                }
                .help("Choose tags for this project")

                Button {
                    showStyle.toggle()
                } label: {
                    Label("Subtitle Style", systemImage: "textformat.size")
                }
                .popover(isPresented: $showStyle, arrowEdge: .bottom) {
                    StylePanel()
                }
                .help("Adjust how subtitles look in the preview and the exported video")

                Button {
                    model.showExport = true
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .disabled(!model.canExport)
                .help("Export an SRT subtitle file, a video with subtitles, or both (⌘E)")
            }
        }
        .sheet(isPresented: $model.showExport) {
            ExportSheet()
                .environment(model)
        }
        .sheet(isPresented: $model.showTranslation) {
            TranslationSheet(undoManager: undoManager)
                .environment(model)
        }
        .background {
            PlaybackKeys { key in
                guard model.mediaURL != nil else { return false }
                switch key {
                case .skipBack: model.skip(forward: false)
                case .skipForward: model.skip(forward: true)
                case .frameBack: model.stepFrame(forward: false)
                case .frameForward: model.stepFrame(forward: true)
                }
                return true
            }
        }
        // Menu commands and leaving the project need it, and can't get it themselves.
        .onChange(of: undoManager, initial: true) { model.undoManager = undoManager }
    }

    private func saveProblem(_ reason: String) -> some View {
        HStack(spacing: 10) {
            Label("The project couldn't be saved: \(reason)", systemImage: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Try Again") { model.saveNow() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
