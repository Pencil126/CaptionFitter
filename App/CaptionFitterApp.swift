import SwiftUI

@main
struct CaptionFitterApp: App {
    @State private var model = AppModel()
    @State private var modelManager = ModelManager()
    @State private var updater = Updater()

    var body: some Scene {
        Window("CaptionFitter", id: "main") {
            ContentView()
                .environment(model)
                .environment(modelManager)
                .frame(minWidth: 980, minHeight: 620)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            }
            CommandGroup(replacing: .newItem) {
                Button("Open Video or Audio…") { model.chooseMedia() }
                    .keyboardShortcut("o")
            }
            CommandGroup(after: .saveItem) {
                Button("Export…") { model.showExport = true }
                    .keyboardShortcut("e")
                    .disabled(model.document.lines.isEmpty || model.isWorking)
            }
        }

        Settings {
            SettingsView()
                .environment(modelManager)
                .environment(updater)
        }
    }
}
