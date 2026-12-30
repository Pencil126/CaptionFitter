import CaptionFitterCore
import SwiftUI

extension ProjectTag.Color {
    var color: Color {
        switch self {
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .purple: .purple
        case .gray: .gray
        }
    }

    var name: LocalizedStringKey {
        switch self {
        case .red: "Red"
        case .orange: "Orange"
        case .yellow: "Yellow"
        case .green: "Green"
        case .blue: "Blue"
        case .purple: "Purple"
        case .gray: "Gray"
        }
    }

    /// For menus, which show other pictures in the color of the text.
    var menuImage: Image {
        Image(nsImage: Self.menuImages[self] ?? NSImage())
    }

    private static let menuImages = Dictionary(uniqueKeysWithValues: allCases.map { color in
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { frame in
            NSColor(color.color).setFill()
            NSBezierPath(ovalIn: frame.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        image.isTemplate = false
        return (color, image)
    })
}

struct TagDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}

/// The tags of a project in the list. If there are many, only the first ones, so that there is room for its name.
struct TagList: View {
    let tags: [ProjectTag]

    private static let limit = 3

    var body: some View {
        if !tags.isEmpty {
            HStack(spacing: 5) {
                ForEach(tags.prefix(Self.limit)) { tag in
                    HStack(spacing: 4) {
                        TagDot(color: tag.color.color)
                        Text(verbatim: CoreMessages.name(of: tag))
                            .lineLimit(1)
                            .frame(maxWidth: 120)
                            .fixedSize()
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(tag.color.color.opacity(0.15), in: .capsule)
                }
                if tags.count > Self.limit {
                    Text(verbatim: "+\(tags.count - Self.limit)")
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .font(.caption)
            .help(Text(verbatim: tags.map(CoreMessages.name).formatted(.list(type: .and))))
        }
    }
}

/// Lets the user choose the tags of one or more projects.
struct TagMenu: View {
    @Environment(AppModel.self) private var model
    let projects: [ProjectInfo]
    let setTag: (ProjectTag.ID, Bool) -> Void

    var body: some View {
        ForEach(model.library.tags) { tag in
            // If only some of them have the tag, choosing it adds it to the others.
            Toggle(isOn: Binding(
                get: { !projects.isEmpty && projects.allSatisfy { $0.tagIDs.contains(tag.id) } },
                set: { setTag(tag.id, $0) }
            )) {
                Label {
                    Text(verbatim: CoreMessages.name(of: tag))
                } icon: {
                    tag.color.menuImage
                }
            }
            .disabled(projects.isEmpty)
        }
        Divider()
        Button("Edit Tags") { model.editTags() }
    }
}

/// Adds, renames and deletes tags. Every change is saved at once.
struct TagEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// What is in the fields, which may be nothing for a moment.
    @State private var names: [ProjectTag.ID: String] = [:]
    @State private var pendingDelete: ProjectTag?
    @State private var addedTag: ProjectTag.ID?
    @FocusState private var focusedTag: ProjectTag.ID?

    private var library: ProjectLibrary { model.library }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tags")
                .font(.headline)
            if let problem = library.tagProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollViewReader { scroll in
                List(library.tags) { row($0) }
                    .listStyle(.bordered)
                    .overlay {
                        if library.tags.isEmpty { Text("No tags").foregroundStyle(.secondary) }
                    }
                    .onChange(of: addedTag) {
                        guard let addedTag else { return }
                        scroll.scrollTo(addedTag)
                        // The list only makes the rows that can be seen, and only those can get the focus.
                        Task { focusedTag = addedTag }
                    }
            }
            if let exported = library.tags.first(where: { $0.id == ProjectTag.BuiltIn.exported.rawValue }) {
                Text("“\(CoreMessages.name(of: exported))” is added by itself when an export is finished.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Add Tag") { addTag() }
                    .disabled(!library.canEditTags)
                Button("Restore Default Tags") {
                    var tags = library.tags
                    tags.restoreBuiltIn()
                    library.save(tags)
                }
                .disabled(!library.canEditTags || library.tags.hasAllBuiltIn)
                .help("Bring back the default tags that were deleted")
                Spacer()
                Button("Done") {
                    AppModel.leaveField(in: AppDelegate.window?.attachedSheet)
                    library.saveTags()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440, height: 420)
        .confirmationDialog(
            "Delete the tag “\(pendingDelete.map(CoreMessages.name) ?? "")”?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible, presenting: pendingDelete
        ) { tag in
            Button("Delete", role: .destructive) { delete(tag) }
            Button("Cancel", role: .cancel) {}
        } message: { tag in
            Text("\(projectCount(of: tag)) projects have this tag. The projects stay.")
        }
    }

    private func row(_ tag: ProjectTag) -> some View {
        HStack(spacing: 10) {
            Picker("Color", selection: Binding(get: { tag.color }, set: { change(tag, color: $0) })) {
                ForEach(ProjectTag.Color.allCases) { color in
                    Label { Text(color.name) } icon: { color.menuImage }.tag(color)
                }
            }
            .labelsHidden()
            // The same for every color, so that the names line up.
            .frame(width: 112, alignment: .leading)
            TextField("Name", text: Binding(
                get: { names[tag.id] ?? CoreMessages.name(of: tag) },
                set: { names[tag.id] = $0; rename(tag, to: $0) }
            ), prompt: Text(verbatim: CoreMessages.defaultName(of: tag)))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .focused($focusedTag, equals: tag.id)
            Button {
                if projectCount(of: tag) > 0 { pendingDelete = tag } else { delete(tag) }
            } label: {
                Label("Delete", systemImage: "trash")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
        .disabled(!library.canEditTags)
    }

    /// Also counts those in the Trash, which can come back.
    private func projectCount(of tag: ProjectTag) -> Int {
        library.entries.count { $0.info?.tagIDs.contains(tag.id) == true }
    }

    private func change(_ tag: ProjectTag, name: String?? = nil, color: ProjectTag.Color? = nil) {
        var tags = library.tags
        guard let index = tags.firstIndex(where: { $0.id == tag.id }) else { return }
        if let name { tags[index].name = name }
        if let color { tags[index].color = color }
        library.save(tags)
    }

    /// Without a name of its own, a tag is called what it was called in the beginning. The
    /// default tags then follow the app's language again.
    private func rename(_ tag: ProjectTag, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        change(tag, name: .some(name.isEmpty || name == CoreMessages.defaultName(of: tag) ? nil : name))
    }

    private func addTag() {
        let used = Set(library.tags.map(\.color))
        let tag = ProjectTag(color: ProjectTag.Color.allCases.first { !used.contains($0) } ?? .gray)
        library.save(library.tags + [tag])
        addedTag = tag.id
    }

    private func delete(_ tag: ProjectTag) {
        library.save(library.tags.filter { $0.id != tag.id })
        names[tag.id] = nil
        if model.tagFilter == tag.id { model.tagFilter = nil }
    }
}
