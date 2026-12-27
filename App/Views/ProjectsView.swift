import CaptionFitterCore
import SwiftUI

/// The list of projects, which is what the app shows first.
struct ProjectsView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: ProjectEntry.ID?

    var body: some View {
        Group {
            if let obstacle = model.library.obstacle {
                ContentUnavailableView {
                    Label("Your Projects Can't Be Opened", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(obstacle)
                } actions: {
                    Button("Try Again") { model.library.connect() }
                }
            } else if !model.library.isLoaded {
                Color.clear
            } else if projects.isEmpty {
                ContentUnavailableView {
                    Label("No Projects Yet", systemImage: "film.stack")
                } description: {
                    Text("Drag a video or audio file into the window. Your work is saved as a project, so you can continue at any time.")
                } actions: {
                    Button("Open Video or Audio…") { model.chooseMedia() }
                }
            } else {
                list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Projects")
        .toolbar {
            Button {
                model.newProject()
            } label: {
                Label("New Project", systemImage: "plus")
            }
            .disabled(!model.canOpen)
            .help("Start a project without a video or audio file (⌘N)")
        }
    }

    private var projects: [ProjectEntry] {
        ProjectQuery().results(in: model.library.entries.filter { $0.trashed == nil }) { CoreMessages.name(of: $0.info) }
    }

    private var list: some View {
        List(projects, selection: $selection) { ProjectRow(project: $0) }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .contextMenu(forSelectionType: ProjectEntry.ID.self) { ids in
                if let id = ids.first {
                    Button("Open") { model.openProject(id) }
                }
            } primaryAction: { ids in
                if let id = ids.first { model.openProject(id) }
            }
    }
}

private struct ProjectRow: View {
    let project: ProjectEntry

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(CoreMessages.name(of: project.info))
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Group {
                    if let problem = project.problem {
                        Label(CoreMessages.message(for: problem), systemImage: "exclamationmark.triangle.fill")
                            .symbolRenderingMode(.multicolor)
                    } else {
                        details
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer()
            if let info = project.info {
                Text(verbatim: Self.dates.string(from: info.modified))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .padding(.vertical, 6)
    }

    private var icon: String {
        guard let media = project.info?.media else { return "doc.text" }
        return media.hasVideo ? "film" : "waveform"
    }

    /// Length and number of lines, each only if there is one.
    @ViewBuilder private var details: some View {
        HStack(spacing: 6) {
            let lines = project.info?.lineCount ?? 0, review = project.info?.reviewLineCount ?? 0
            if let duration = project.info?.media?.duration {
                Text(verbatim: TimeText.duration(duration))
                Text(verbatim: "·")
            }
            if lines == 0 {
                Text("No subtitles yet")
            } else if review == 0 {
                Text("\(lines) lines")
            } else {
                Text("\(lines) lines, \(review) to review")
            }
        }
    }

    /// Says "Today" and "Yesterday" for the latest ones.
    private static let dates: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
}
