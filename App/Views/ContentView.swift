import CaptionFitterCore
import SwiftUI

/// The main window: the list of projects, or the one that is open.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var model = model

        Group {
            if let id = model.projectID {
                // Each project gets views of its own, so that nothing typed or scrolled carries over.
                EditorView().id(id)
            } else {
                ProjectsView()
            }
        }
        .sheet(isPresented: $model.showTags) {
            TagEditor()
                .environment(model)
        }
        .onDrop(of: [.fileURL], isTargeted: nil, perform: open)
        .confirmationDialog(questionTitle, isPresented: Binding(
            get: { model.question != nil },
            set: { if !$0 { model.question = nil } }
        ), titleVisibility: .visible, presenting: model.question) { question in
            answers(to: question)
        } message: { question in
            Text(verbatim: details(of: question))
        }
        .alert("Something Went Wrong", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert("No Speech Model Downloaded", isPresented: $model.needsModel) {
            Button("Manage Models") {
                SettingsTab.models.select()
                openSettings()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Aligning subtitles needs a speech model. Download one in Settings first.")
        }
    }

    // MARK: - Opening files

    private func open(_ providers: [NSItemProvider]) -> Bool {
        let (files, arrivals) = AsyncStream.makeStream(of: MediaAccess.self)
        let group = DispatchGroup()
        let id = model.projectID
        // The app may only read a dropped file for as long as the system remembers the drop, so
        // all of them are asked for now, and each is taken hold of as soon as it arrives.
        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { arrivals.yield(MediaAccess(chosen: url)) }
                group.leave()
            }
        }
        group.notify(queue: .main) { arrivals.finish() }
        Task {
            var opened: [MediaAccess] = []
            for await file in files { opened.append(file) }
            model.open(opened, chosenIn: id)
        }
        return true
    }

    private var questionTitle: LocalizedStringKey {
        guard let question = model.question, let file = question.files.first else { return "" }
        if question.files.count > 1 { return "Create a project for each of the \(question.files.count) files?" }
        let name = file.media.file.name
        return question.existing == nil
            ? LocalizedStringKey("What do you want to do with “\(name)”?")
            : "There is already a project with “\(name)”."
    }

    private func details(of question: OpenQuestion) -> String {
        let details = if question.files.count > 1 {
            String(localized: "The project that is open now will be saved and closed.")
        } else if question.existing?.trashed != nil {
            String(localized: "That project is in the Trash. If you open it, it is put back.")
        } else if model.projectID == nil {
            String(localized: "Open that project to continue where you left off.")
        } else if model.media == nil {
            String(localized: "The project that is open now has no video or audio file yet.")
        } else {
            String(localized: "If you replace the file of this project, its transcript and its subtitles stay.")
        }
        guard !question.unusable.isEmpty else { return details }
        return [details, AppModel.message(forUnusable: question.unusable)].joined(separator: "\n\n")
    }

    @ViewBuilder private func answers(to question: OpenQuestion) -> some View {
        if question.files.count > 1 {
            Button("Create \(question.files.count) Projects") { model.newProjects(with: question.files) }
        } else if let file = question.files.first {
            if let existing = question.existing {
                Button("Open “\(CoreMessages.name(of: existing.info))”") { model.openProject(existing.id, with: file) }
            }
            Button("New Project") { model.newProject(with: file) }
            if model.projectID != nil {
                Button(model.media == nil ? LocalizedStringKey("Use in This Project") : "Replace the File") {
                    model.replaceMedia(with: file)
                }
            }
        }
        Button("Cancel", role: .cancel) {}
    }
}
