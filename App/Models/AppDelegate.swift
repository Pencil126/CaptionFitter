import AppKit

/// Holds what has to be within reach when the app quits.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let windowID = "main"
    /// The main window. Unlike `NSApp.mainWindow`, also known while another app is in front.
    static var window: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue == windowID } }

    let model = AppModel(library: ProjectLibrary())
    /// Whether the user has agreed to quit before the work is done.
    private var isQuitting = false

    /// Projects can be in the Trash for long enough while the app is open, but not used.
    func applicationDidBecomeActive(_ notification: Notification) {
        model.library.refresh()
    }

    /// Also called when the window is closed, and when an update is about to be installed.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // If the app doesn't quit after all, the window that was closed has to come back.
        let window = Self.window
        if model.isWorking, !isQuitting {
            window?.makeKeyAndOrderFront(nil)
            if shouldStopWork() { quitWithoutWork(sender) }
            return .terminateCancel
        }
        isQuitting = false
        if model.finishEditing(), model.finishTags() { return .terminateNow }
        window?.makeKeyAndOrderFront(nil)
        return .terminateCancel
    }

    private func shouldStopWork() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Quit before the work is done?")
        alert.informativeText = String(localized: "“\(model.workTitle)” hasn't finished, and you'll have to start it again. Everything else is saved.")
        alert.addButton(withTitle: String(localized: "Keep Working"))
        alert.addButton(withTitle: String(localized: "Quit")).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// Gives the work the time to clean up after itself, for example to remove half a video.
    private func quitWithoutWork(_ sender: NSApplication) {
        isQuitting = true
        model.cancelWork()
        Task {
            // Loading a speech model can't be interrupted, and leaves nothing behind.
            let deadline = ContinuousClock.now + .seconds(5)
            while model.isWorking, .now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
            sender.terminate(nil)
        }
    }
}
