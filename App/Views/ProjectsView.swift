import CaptionFitterCore
import SwiftUI

/// The list of projects, which is what the app shows first.
struct ProjectsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("projectOrder") private var order = ProjectQuery.Order.modified
    @State private var selection: Set<ProjectEntry.ID> = []
    @State private var newName = ""

    var body: some View {
        @Bindable var model = model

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
            } else if model.library.entries.isEmpty, !model.showsTrash {
                noProjects
            } else {
                VStack(spacing: 0) {
                    filterBar
                    Divider()
                    list
                        .frame(maxHeight: .infinity)
                    Divider()
                    usageBar
                }
                .searchable(text: $model.projectSearch, placement: .toolbar, prompt: "Search Projects")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(model.showsTrash ? LocalizedStringKey("Trash") : "Projects")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Sort By", selection: $order) {
                        Text("Last Edited").tag(ProjectQuery.Order.modified)
                        Text("Name").tag(ProjectQuery.Order.name)
                        Text("Size").tag(ProjectQuery.Order.size)
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Sort By", systemImage: "arrow.up.arrow.down")
                }
                .help("Choose the order of the projects")

                Button {
                    model.editTags()
                } label: {
                    Label("Edit Tags", systemImage: "tag")
                }
                .disabled(!model.canOpen)
                .help("Add, rename or delete tags")

                Button {
                    model.newProject()
                } label: {
                    Label("New Project", systemImage: "plus")
                }
                .disabled(!model.canOpen)
                .help("Start a project without a video or audio file (⌘N)")
            }
        }
        .onChange(of: model.showsTrash) { selection = [] }
        .alert("Rename Project", isPresented: isAsking { if case .rename = $0 { true } else { false } }, presenting: model.listQuestion) { question in
            if case .rename(let entry) = question {
                TextField("Name", text: $newName)
                Button("Rename") {
                    AppModel.leaveField(in: AppDelegate.window?.attachedSheet)
                    let name = newName
                    if name != CoreMessages.name(of: entry.info) { model.changeList { try await $0.rename(entry.id, to: name) } }
                }
                Button("Cancel", role: .cancel) {}
            }
        } message: { _ in
            Text("If you leave this empty, the project is called what its video or audio file is called.")
        }
        .confirmationDialog(
            questionTitle, isPresented: isAsking { if case .rename = $0 { false } else { true } },
            titleVisibility: .visible, presenting: model.listQuestion
        ) { question in
            answers(to: question)
        } message: { question in
            switch question {
            case .rename: EmptyView()
            case .open: Text("To open it, it has to be put back.")
            case .moveToTrash(let entries, _) where entries.count == 1:
                Text("The original can't be found, so the copy in this project may be the only one. After 7 days in the Trash, it's deleted.")
            case .moveToTrash(_, let count):
                Text("The originals of \(count) projects can't be found, so the copies in the projects may be the only ones. After 7 days in the Trash, they're deleted.")
            case .delete(_, onlyCopies: 0), .emptyTrash(_, onlyCopies: 0):
                Text("You can't undo this. The original videos aren't deleted.")
            case .delete(let entries, _) where entries.count == 1, .emptyTrash(let entries, _) where entries.count == 1:
                Text("You can't undo this. The original can't be found, so the copy in this project may be the only one.")
            case .delete(_, let count), .emptyTrash(_, let count):
                Text("You can't undo this. The originals of \(count) projects can't be found, so the copies in the projects may be the only ones.")
            }
        }
    }

    // MARK: - The list

    private var noProjects: some View {
        ContentUnavailableView {
            Label("No Projects Yet", systemImage: "film.stack")
        } description: {
            Text("Drag a video or audio file into the window. Your work is saved as a project, so you can continue at any time.")
        } actions: {
            Button("Open Video or Audio…") { model.chooseMedia() }
        }
    }

    /// All projects of the place that is shown.
    private var entries: [ProjectEntry] {
        model.library.entries.filter { ($0.trashed != nil) == model.showsTrash }
    }

    private var results: [ProjectEntry] {
        var query = ProjectQuery()
        query.search = model.projectSearch
        query.order = order
        if !model.showsTrash { query.tagID = model.tagFilter }
        return query.results(in: entries) { CoreMessages.name(of: $0.info) }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            let projects = model.library.entries.filter { $0.trashed == nil }
            PlaceButton(title: Text("All"), count: projects.count, isOn: !model.showsTrash && model.tagFilter == nil) {
                model.showsTrash = false
                model.tagFilter = nil
            }
            if !model.showsTrash {
                tagBar(projects)
            }
            Spacer(minLength: 0)
            if model.showsTrash {
                Text("Projects are deleted after 7 days in the Trash.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button("Empty Trash") { model.askToDelete(entries, isAll: true) }
                    .disabled(entries.isEmpty)
            }
            PlaceButton(title: Text("Trash"), systemImage: "trash", isOn: model.showsTrash) {
                model.showsTrash = true
                model.tagFilter = nil
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func tagBar(_ projects: [ProjectEntry]) -> some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(model.library.tags) { tag in
                        let count = projects.count { $0.info?.tagIDs.contains(tag.id) == true }
                        let isOn = model.tagFilter == tag.id
                        PlaceButton(title: Text(verbatim: CoreMessages.name(of: tag)), color: tag.color.color, count: count == 0 ? nil : count, isOn: isOn) {
                            model.tagFilter = isOn ? nil : tag.id
                        }
                    }
                }
            }
            // The tag the projects were chosen by must be seen, also after one of them was open.
            .onAppear { if let tag = model.tagFilter { scroll.scrollTo(tag) } }
        }
    }

    /// How much space all projects take up. Data that is shared with other files isn't counted,
    /// because deleting the project wouldn't free it.
    private var usageBar: some View {
        let entries = model.library.entries
        let kept = entries.count { $0.trashed == nil }
        let used = entries.reduce(0) { $0 + $1.usage.own }.formatted(.byteCount(style: .file))
        let trash = entries.reduce(0) { $0 + ($1.trashed == nil ? 0 : $1.usage.own) }
        let shared = entries.reduce(0) { $0 + $1.usage.shared }
        return HStack(spacing: 6) {
            Text(trash == 0
                ? LocalizedStringKey("\(kept) projects, \(used) used")
                : "\(kept) projects, \(used) used, of which \(trash.formatted(.byteCount(style: .file))) in the Trash")
            if shared > 0 {
                Text(verbatim: "·")
                Text("\(shared.formatted(.byteCount(style: .file))) shared with other files")
                    .help("Copies can share their data with the original or with each other. Deleting a project only frees that space when nothing else uses it.")
            }
        }
        .font(.callout)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.vertical, 6)
    }

    @ViewBuilder private var list: some View {
        let results = results
        if !results.isEmpty {
            List(results, selection: $selection) { ProjectRow(project: $0) }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .contextMenu(forSelectionType: ProjectEntry.ID.self) { ids in
                    actions(for: results.filter { ids.contains($0.id) })
                } primaryAction: { ids in
                    open(ids)
                }
                .onKeyPress(.return) {
                    open(selection)
                    return .handled
                }
                .onDeleteCommand {
                    if !model.showsTrash { model.moveToTrash(selected(in: results)) }
                }
        } else if !entries.isEmpty, model.projectSearch.allSatisfy(\.isWhitespace) {
            ContentUnavailableView("No Projects with This Tag", systemImage: "tag")
        } else if !entries.isEmpty {
            ContentUnavailableView.search(text: model.projectSearch)
        } else if model.showsTrash {
            ContentUnavailableView("The Trash Is Empty", systemImage: "trash")
        } else {
            noProjects
        }
    }

    /// What was selected before may no longer be shown, and must not be changed unseen.
    private func selected(in results: [ProjectEntry]) -> [ProjectEntry] {
        results.filter { selection.contains($0.id) }
    }

    @ViewBuilder private func actions(for entries: [ProjectEntry]) -> some View {
        if model.showsTrash, !entries.isEmpty {
            Button("Put Back") { model.changeList { try await $0.putBack(entries.map(\.id)) } }
            Divider()
            Button("Delete Immediately") { model.askToDelete(entries) }
        } else if !entries.isEmpty {
            if entries.count == 1, let entry = entries.first {
                Button("Open") { model.open(entry) }
                Button("Rename") {
                    newName = CoreMessages.name(of: entry.info)
                    model.listQuestion = .rename(entry)
                }
                .disabled(entry.info == nil)
            }
            Menu("Tags") {
                TagMenu(projects: entries.compactMap(\.info)) { tag, isOn in
                    let ids = entries.filter { $0.info != nil }.map(\.id)
                    model.changeList { try await $0.setTag(tag, isOn: isOn, of: ids) }
                }
            }
            Divider()
            Button("Move to Trash") { model.moveToTrash(entries) }
        }
    }

    private func open(_ ids: Set<ProjectEntry.ID>) {
        let entries = results.filter { ids.contains($0.id) }
        if entries.count == 1, let entry = entries.first { model.open(entry) }
    }

    // MARK: - Questions

    private func isAsking(_ isShown: @escaping (ListQuestion) -> Bool) -> Binding<Bool> {
        Binding(
            get: { model.listQuestion.map(isShown) ?? false },
            set: { if !$0 { model.listQuestion = nil } }
        )
    }

    private var questionTitle: LocalizedStringKey {
        switch model.listQuestion {
        case .open(let entry): return "“\(CoreMessages.name(of: entry.info))” is in the Trash. Do you want to put it back?"
        case .moveToTrash(let entries, _) where entries.count == 1: return "Move “\(CoreMessages.name(of: entries[0].info))” to the Trash?"
        case .moveToTrash(let entries, _): return "Move \(entries.count) projects to the Trash?"
        case .delete(let entries, _) where entries.count == 1: return "Delete “\(CoreMessages.name(of: entries[0].info))” immediately?"
        case .delete(let entries, _): return "Delete \(entries.count) projects immediately?"
        case .emptyTrash(let entries, _): return "Delete all \(entries.count) projects in the Trash?"
        case .rename, nil: return ""
        }
    }

    @ViewBuilder private func answers(to question: ListQuestion) -> some View {
        switch question {
        case .rename:
            EmptyView()
        case .open(let entry):
            Button("Put Back and Open") { model.openProject(entry.id) }
        case .moveToTrash(let entries, _):
            Button("Move to Trash") { model.changeList { try await $0.moveToTrash(entries.map(\.id)) } }
        case .delete(let entries, _):
            Button("Delete", role: .destructive) { model.changeList { try await $0.delete(entries.map(\.id)) } }
        case .emptyTrash(let entries, _):
            Button("Empty Trash", role: .destructive) { model.changeList { try await $0.delete(entries.map(\.id)) } }
        }
        Button("Cancel", role: .cancel) {}
    }
}

/// Chooses which projects the list shows.
private struct PlaceButton: View {
    let title: Text
    var systemImage: String?
    var color: Color?
    /// How many there are; nil if that isn't shown.
    var count: Int?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage { Image(systemName: systemImage) }
                if let color { TagDot(color: color) }
                title.lineLimit(1)
                if let count {
                    Text(verbatim: "\(count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(isOn ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct ProjectRow: View {
    @Environment(AppModel.self) private var model
    let project: ProjectEntry

    var body: some View {
        HStack(spacing: 12) {
            ProjectThumbnail(project: project)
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
            TagList(tags: model.library.tags(of: project.info))
            Group {
                if let days = project.daysLeft(now: model.library.lastRefresh) {
                    Text("\(days) days left")
                } else if let info = project.info {
                    Text(verbatim: Self.dates.string(from: info.modified))
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .padding(.vertical, 6)
    }

    /// Length, number of lines and size, each only if there is one.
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
            if project.usage.total > 0 {
                Text(verbatim: "·")
                size
            }
        }
    }

    private var size: Text {
        let size = project.usage.total.formatted(.byteCount(style: .file))
        guard let media = project.info?.media, media.copyID != nil else { return Text(verbatim: size) }
        return switch (media.hasVideo, project.usage.shared > 0) {
        case (true, true): Text("\(size) with a copy of the video, sharing space with other files")
        case (true, false): Text("\(size) with a copy of the video")
        case (false, true): Text("\(size) with a copy of the audio file, sharing space with other files")
        case (false, false): Text("\(size) with a copy of the audio file")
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

/// A frame of the project's video, or a symbol if there is none.
private struct ProjectThumbnail: View {
    @Environment(AppModel.self) private var model
    let project: ProjectEntry
    @State private var picture: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(.quaternary)
            if let picture {
                Image(nsImage: picture)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 72, height: 42)
        .clipShape(.rect(cornerRadius: 5))
        .accessibilityHidden(true)
        .task(id: project.thumbnailDate) {
            guard project.thumbnailDate != nil else { return picture = nil }
            picture = await model.library.thumbnail(of: project.id).flatMap(NSImage.init(data:))
        }
    }

    private var icon: String {
        guard let media = project.info?.media else { return "doc.text" }
        return media.hasVideo ? "film" : "waveform"
    }
}
