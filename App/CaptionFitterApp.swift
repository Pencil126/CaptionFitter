import SwiftUI

@main
struct CaptionFitterApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var modelManager = ModelManager()
    @State private var updater = Updater()

    var body: some Scene {
        let model = delegate.model

        Window("CaptionFitter", id: AppDelegate.windowID) {
            ContentView()
                .environment(model)
                .environment(modelManager)
                .frame(minWidth: 980, minHeight: 620)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Project") { model.newProject() }
                    .keyboardShortcut("n")
                    .disabled(!model.canOpen)
                Button("Open Video or Audio…") { model.chooseMedia() }
                    .keyboardShortcut("o")
                    .disabled(!model.canOpen)
            }
            CommandGroup(after: .saveItem) {
                Button("Save") { model.saveNow() }
                    .keyboardShortcut("s")
                    .disabled(model.projectID == nil)
                Button("Export…") { model.showExport = true }
                    .keyboardShortcut("e")
                    .disabled(!model.canExport || model.showTags)
            }
        }

        Settings {
            SettingsView()
                .environment(modelManager)
                .environment(updater)
        }
    }
}
