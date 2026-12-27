import AppKit
import AVFoundation
import CaptionFitterCore
import Observation
import UniformTypeIdentifiers

extension ScriptSource {
    var title: LocalizedStringResource {
        switch self {
        case .paste: return LocalizedStringResource("Paste", comment: "Transcript source: paste a transcript")
        case .transcribe: return LocalizedStringResource("Transcribe", comment: "Transcript source: transcribe the audio automatically")
        case .lyrics: return LocalizedStringResource("Lyrics", comment: "Transcript source: search for lyrics")
        }
    }
}

/// What the Export sheet can write.
enum ExportContent: String, CaseIterable, Identifiable {
    case srt, video, both

    var id: String { rawValue }
}

/// A passage of speech that is not in the script and has no subtitles yet.
struct UnscriptedRegion: Identifiable, Equatable {
    let id = UUID()
    var range: ClosedRange<Double>
}

/// Asks what to do with files the user has opened, when more than one answer makes sense.
struct OpenQuestion {
    var files: [OpenedMedia]
    /// Files that were opened together with them, but can't be used.
    var unusable: [MediaAccess] = []
    /// A project that was already made with the file.
    var existing: ProjectEntry?
}

/// Asks before the copy of a video is deleted that may be the only one left.
enum CopyQuestion {
    case remove
    /// Whether to replace it with another file.
    case replace(OpenedMedia)
}

/// Asks about projects in the list. `onlyCopies` is how many of them have a copy of a video
/// that can't be found any more.
enum ListQuestion {
    case rename(ProjectEntry)
    /// Whether to put back a project that is in the Trash, to open it.
    case open(ProjectEntry)
    /// Only asked if there are such copies, because projects can be put back.
    case moveToTrash([ProjectEntry], onlyCopies: Int)
    /// Whether to delete projects that are in the Trash.
    case delete([ProjectEntry], onlyCopies: Int)
    case emptyTrash([ProjectEntry], onlyCopies: Int)
}

/// State for the main window: the open project with its media, script and subtitles, and long-running work.
@MainActor
@Observable
final class AppModel {
    // MARK: Project

    let library: ProjectLibrary
    /// The project being edited; nil while the list of projects is shown.
    private(set) var projectID: UUID?
    private(set) var info = ProjectInfo(created: .distantPast)
    /// Whether the project was started just now, so that it may not be on disk yet.
    private var isNew = false
    /// What is on disk, or what a new project started with: until that changes, nothing is written.
    private var saved = (content: ProjectContent(), info: ProjectInfo(created: .distantPast))
    /// The save that was started last, until it succeeds. Before that, the disk may hold
    /// something other than `saved`.
    @ObservationIgnored private var unfinishedSave: (number: UUID, modifiedBefore: Date)?
    /// Why the last changes couldn't be saved; nil when they could.
    private(set) var saveError: String?
    var question: OpenQuestion?
    var copyQuestion: CopyQuestion?
    var listQuestion: ListQuestion?
    /// Whether the list shows the projects in the Trash instead of the others.
    var showsTrash = false
    /// What is typed in the search field of the list.
    var projectSearch = ""
    /// The tag that the projects in the list must have; nil if all are shown.
    var tagFilter: ProjectTag.ID?
    var showTags = false
    /// The field being edited, if it only takes over what is typed when the user leaves it.
    @ObservationIgnored private var unfinishedField: (id: UUID, finish: () -> Void)?
    /// The window's. Menu commands have no other way to get it.
    @ObservationIgnored weak var undoManager: UndoManager?

    // MARK: Media

    /// nil while the project has no file, or while it can't be found. If the project has a
    /// copy, it is that, so that a disk with the original can be removed.
    private var access: MediaAccess?
    private(set) var isLocatingMedia = false
    /// Whether only the copy is left. False until that is known.
    private(set) var isOriginalMissing = false
    /// Whether the original is being looked for, to decide what happens to the copy.
    private(set) var isCheckingCopy = false
    /// The file the subtitles were made for, if the project has another one now.
    private var subtitledFile: MediaFile?
    /// Picture size and frame rate; nil for audio-only media.
    private(set) var videoInfo: VideoInfo?
    let player = AVPlayer()
    private(set) var currentTime: Double = 0
    private(set) var isPlaying = false

    // MARK: Script

    var languageID = SpeechLanguage.default.id
    var source: ScriptSource = .paste
    var pastedScript = ""
    var autoWrap = false
    var maxLineWidth: Double = 16

    var trackName = ""
    var artistName = ""
    private(set) var searchResults: [LyricsSearchResult] = []
    private(set) var selectedResultID: Int?
    private(set) var isSearching = false
    private(set) var searchMessage: String?
    /// The cleaned text of the chosen search result; editable before aligning.
    var lyricsText = ""

    // MARK: Subtitles

    private(set) var document = SubtitleDocument()
    var selection: SubtitleLine.ID?
    private(set) var report: AlignmentReport?
    /// Speech found while aligning that the script does not cover.
    private(set) var unscriptedRegions: [UnscriptedRegion] = []
    /// The region being transcribed right now.
    private(set) var fillingRegionID: UnscriptedRegion.ID?
    var followPlayback = true
    var style = SubtitleStyle()
    /// Whether the list and the preview show the secondary subtitles.
    var showsSecondary = false
    var secondaryStyle = SecondarySubtitleStyle()

    // MARK: Translation

    var showTranslation = false
    /// The language the app is shown in, until another one is chosen.
    var translationTargetID: String {
        get { chosenTranslationTargetID ?? SpeechLanguage.translationTarget(forLocalization: Bundle.main.preferredLocalizations.first).id }
        set { chosenTranslationTargetID = newValue }
    }
    private var chosenTranslationTargetID: String?
    /// What the user says about the subtitles to get a better translation.
    var translationBackground = ""

    // MARK: Work

    private(set) var isWorking = false
    private(set) var workTitle = ""
    /// nil while the amount of work is unknown.
    private(set) var workProgress: Double?
    var errorMessage: String?
    var showExport = false
    /// Set when aligning was attempted without a downloaded model.
    var needsModel = false

    private var workTask: Task<Void, Never>?
    private var mediaTask: Task<Void, Never>?
    private var originalTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var recognizer: (modelID: String, engine: WhisperRecognizer)?
    private var alignmentCount = 0
    private var lastCoalesceKey: String?
    private var timeObserver: Any?
    private var rateObservation: NSKeyValueObservation?

    init(library: ProjectLibrary) {
        self.library = library

        FontCatalog.preload()

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 20), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                // Until a new file is ready, and after it was closed, the player reports other times.
                guard let self, self.player.currentItem?.status == .readyToPlay, time.seconds.isFinite else { return }
                self.currentTime = time.seconds
            }
        }
        rateObservation = player.observe(\.rate) { [weak self] player, _ in
            let playing = player.rate != 0
            Task { @MainActor in
                self?.isPlaying = playing
                if !playing { self?.rememberPosition() }
            }
        }
        Task { [weak self] in
            for await hasChanged in Observations({ [weak self] in self?.hasUnsavedChanges == true }) where hasChanged {
                // Waits for what else changes in the meantime, so that typing doesn't mean a save for every letter.
                try? await Task.sleep(for: .seconds(1))
                await self?.save()
            }
        }
    }

    var language: SpeechLanguage {
        SpeechLanguage.all.first { $0.id == languageID } ?? .default
    }

    var selectedLine: SubtitleLine? {
        selection.flatMap { id in document.lines.first { $0.id == id } }
    }

    /// Unscripted passages that still have no subtitles. A passage drops out once it has
    /// lines (and comes back if they are removed or undone).
    var openRegions: [UnscriptedRegion] {
        unscriptedRegions.filter { !document.hasLines(in: $0.range) }
    }

    /// The subtitle under the playhead.
    var currentLine: SubtitleLine? {
        document.line(at: currentTime)
    }

    // MARK: - Projects

    var projectName: String { CoreMessages.name(of: info) }

    /// Whether another project can be opened right now.
    var canOpen: Bool { library.obstacle == nil && !isWorking && !isAsking }

    /// Whether something in front of the window waits for an answer.
    private var isAsking: Bool { showExport || showTranslation || showTags || question != nil || copyQuestion != nil || listQuestion != nil }

    /// Starts a project, which is only kept if something is done in it.
    func newProject(with file: OpenedMedia? = nil) {
        guard closeProject() else { return }
        show(UUID(), content: newContent(), info: ProjectInfo(created: .now), isNew: true)
        if let file { replaceMedia(with: file) }
    }

    /// - Parameter file: the project's file, if the user has just chosen it.
    func openProject(_ id: UUID, with file: OpenedMedia? = nil) {
        guard closeProject() else { return }
        do {
            let project = try library.load(id)
            show(id, content: project.content, info: project.info, isNew: false)
            if let file, info.media?.copyID == nil { return use(file) }
            // The copy is used, but where the original is may be news.
            if let file { relink(to: file) }
            locateMedia()
        } catch {
            errorMessage = String(localized: "Can't open the project: \(CoreMessages.message(for: error))")
        }
    }

    /// Goes back to the list of projects. Returns whether that was possible.
    @discardableResult
    func closeProject() -> Bool {
        guard projectID != nil else { return true }
        guard !isWorking, finishEditing() else { return false }
        show(nil, content: ProjectContent(), info: ProjectInfo(created: .distantPast), isNew: false)
        library.refresh()
        return true
    }

    /// Opens a project from the list. One in the Trash would come out of it, so the user is asked first.
    func open(_ entry: ProjectEntry) {
        if entry.trashed == nil {
            openProject(entry.id)
        } else if let problem = entry.problem {
            errorMessage = String(localized: "Can't open the project: \(CoreMessages.message(for: problem))")
        } else {
            listQuestion = .open(entry)
        }
    }

    /// Does something to projects in the list, and says so if it doesn't work.
    func changeList(_ work: @escaping (ProjectLibrary) async throws -> Void) {
        Task {
            do { try await work(library) } catch { errorMessage = CoreMessages.message(for: error) }
        }
    }

    /// Moves projects to the Trash. Usually that needs no question, because they can be put back.
    func moveToTrash(_ entries: [ProjectEntry]) {
        guard !entries.isEmpty else { return }
        ask(about: entries) { count in
            if count > 0 { return .moveToTrash(entries, onlyCopies: count) }
            self.changeList { try await $0.moveToTrash(entries.map(\.id)) }
            return nil
        }
    }

    /// - Parameter isAll: whether the Trash is emptied.
    func askToDelete(_ entries: [ProjectEntry], isAll: Bool = false) {
        ask(about: entries) { isAll ? .emptyTrash(entries, onlyCopies: $0) : .delete(entries, onlyCopies: $0) }
    }

    /// Finds out first how many of the projects may have the only copy of their video.
    private func ask(about entries: [ProjectEntry], _ question: @escaping (_ onlyCopies: Int) -> ListQuestion?) {
        guard entries.contains(where: \.hasCopy) else { return listQuestion = question(0) }
        Task {
            let count = await ProjectLibrary.countOnlyCopies(in: entries)
            // The user may have gone on to something else.
            if projectID == nil, !isAsking { listQuestion = question(count) }
        }
    }

    /// Replaces everything that belongs to the project that was open.
    private func show(_ id: UUID?, content: ProjectContent, info: ProjectInfo, isNew: Bool) {
        // From here on, nothing they come up with is used.
        mediaTask?.cancel()
        originalTask?.cancel()
        searchTask?.cancel()
        // Undoing must not bring back the subtitles of another project.
        undoManager?.removeAllActions()
        lastCoalesceKey = nil
        unfinishedField = nil

        // Otherwise the player goes on by itself as soon as it is given another file.
        player.pause()
        player.replaceCurrentItem(with: nil)
        access = nil
        isLocatingMedia = false
        isOriginalMissing = false
        isCheckingCopy = false
        copyQuestion = nil
        subtitledFile = nil
        videoInfo = nil
        currentTime = 0
        selection = nil
        isSearching = false
        searchMessage = nil
        showExport = false
        showTranslation = false
        showsTrash = false
        projectSearch = ""
        // Projects that are opened one after the other are often chosen by a tag, but a new one has none.
        if isNew { tagFilter = nil }
        showTags = false
        errorMessage = nil
        saveError = nil
        unfinishedSave = nil

        self.content = content
        self.info = info
        self.isNew = isNew
        saved = (content, info)
        projectID = id
    }

    /// Everything that is saved of the project besides its `info`.
    private var content: ProjectContent {
        get {
            var content = ProjectContent()
            content.languageID = languageID
            content.source = source
            content.pastedScript = pastedScript
            content.autoWrap = autoWrap
            content.maxLineWidth = maxLineWidth
            content.trackName = trackName
            content.artistName = artistName
            content.lyrics = selectedResult
            content.lyricsText = lyricsText
            content.document = document
            content.report = report
            content.unscriptedRanges = unscriptedRegions.map(\.range)
            content.style = style
            content.showsSecondary = showsSecondary
            content.secondaryStyle = secondaryStyle
            content.translationTargetID = chosenTranslationTargetID
            content.translationBackground = translationBackground
            return content
        }
        set {
            languageID = newValue.languageID
            source = newValue.source
            pastedScript = newValue.pastedScript
            autoWrap = newValue.autoWrap
            maxLineWidth = newValue.maxLineWidth
            trackName = newValue.trackName
            artistName = newValue.artistName
            searchResults = newValue.lyrics.map { [$0] } ?? []
            selectedResultID = newValue.lyrics?.id
            lyricsText = newValue.lyricsText
            document = newValue.document
            report = newValue.report
            unscriptedRegions = newValue.unscriptedRanges.map { UnscriptedRegion(range: $0) }
            style = newValue.style
            showsSecondary = newValue.showsSecondary
            secondaryStyle = newValue.secondaryStyle
            chosenTranslationTargetID = newValue.translationTargetID
            translationBackground = newValue.translationBackground
        }
    }

    // MARK: - Saving

    private var hasUnsavedChanges: Bool {
        // Both are always read, because the autosave only notices changes of what was read here.
        let hasOtherInfo = info != saved.info
        let hasOtherContent = content != saved.content
        return projectID != nil && (hasOtherInfo || hasOtherContent)
    }

    private func save() async {
        guard let change = nextChange() else { return }
        do {
            try await library.save(change)
            finishSaving(change)
        } catch {
            finishSaving(change, error: error)
        }
    }

    /// Like `save`, but finished when it returns. Returns whether everything is on disk.
    @discardableResult
    func saveNow() -> Bool {
        finishTyping()
        guard let change = nextChange() else {
            saveError = nil
            return true
        }
        do {
            try library.saveNow(change)
            finishSaving(change)
            return true
        } catch {
            finishSaving(change, error: error)
            return false
        }
    }

    /// Announces a field that takes over what is typed only when the user leaves it, so that
    /// saving before that doesn't miss it.
    func startTyping(in field: UUID, finish: @escaping () -> Void) {
        unfinishedField = (field, finish)
    }

    /// Takes over what is typed in the field now, before something is done that depends on it.
    func finishTyping() {
        unfinishedField?.finish()
    }

    func stopTyping(in field: UUID) {
        // The next field may have been faster.
        if unfinishedField?.id == field { unfinishedField = nil }
    }

    /// Starts a save; nil if everything is on disk.
    private func nextChange() -> ProjectLibrary.Change? {
        guard let projectID, hasUnsavedChanges || unfinishedSave != nil else { return nil }
        let content = content
        var info = info
        let isEdited = content != saved.content
        if isEdited {
            info.modified = .now
            info.updateCounts(from: content.document)
            keepSettings(of: content, changedFrom: saved.content)
        }
        // As long as it isn't certain what is on disk, the project is written as a whole.
        let isWhole = isEdited || isNew || unfinishedSave != nil
        let change = ProjectLibrary.Change(id: projectID, content: isWhole ? content : nil, info: info, isNew: isNew)
        unfinishedSave = (change.number, self.info.modified)
        return change
    }

    private func finishSaving(_ change: ProjectLibrary.Change, error: Error? = nil) {
        // The project may have been closed in the meantime, or saved again.
        guard let unfinishedSave, unfinishedSave.number == change.number else { return }
        saveError = error.map(CoreMessages.message)
        guard error == nil else { return }
        self.unfinishedSave = nil
        saved.info = change.info
        if let content = change.content {
            saved.content = content
            // The rest may have changed since then.
            if info.modified == unfinishedSave.modifiedBefore { info.modified = change.info.modified }
            info.updateCounts(from: content.document)
        }
        isNew = false
    }

    /// Saves everything before the project is left. If that can't be done, the user decides
    /// whether to leave it anyway.
    func finishEditing() -> Bool {
        Self.leaveField(in: AppDelegate.window)
        rememberPosition()
        return Self.isDone(trying: { saveNow() }, title: String(localized: "The project couldn't be saved.")) { saveError }
    }

    /// Like `finishEditing`, for the tags.
    func finishTags() -> Bool {
        Self.leaveField(in: AppDelegate.window?.attachedSheet)
        return Self.isDone(trying: { library.saveTags() }, title: String(localized: "The tags couldn't be saved.")) { library.tagProblem }
    }

    /// Tries to save. If that can't be done, the user decides whether to go on anyway.
    private static func isDone(trying save: () -> Bool, title: String, problem: () -> String?) -> Bool {
        while !save() {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = problem() ?? ""
            alert.addButton(withTitle: String(localized: "Try Again"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.addButton(withTitle: String(localized: "Discard Changes")).hasDestructiveAction = true
            switch alert.runModal() {
            case .alertFirstButtonReturn: continue
            case .alertSecondButtonReturn: return false
            default: return true
            }
        }
        return true
    }

    /// Ends typing in a window, and takes over what was typed.
    static func leaveField(in window: NSWindow?) {
        // The last of it may still be waiting to be confirmed in an input method.
        if let editor = window?.firstResponder as? NSTextView, editor.hasMarkedText() {
            editor.unmarkText()
            editor.inputContext?.discardMarkedText()
        }
        window?.makeFirstResponder(nil)
    }

    /// Keeps where the playhead is. If there is no video now, the old place stays.
    private func rememberPosition() {
        if access != nil { info.position = currentTime }
    }

    // MARK: - Tags

    /// Adds a tag to the open project, or removes it.
    func setTag(_ tag: ProjectTag.ID, isOn: Bool) {
        info.setTag(tag, isOn: isOn)
    }

    func editTags() {
        // The list has to know which tags the open project has.
        saveNow()
        library.saveTags()
        showTags = true
    }

    // MARK: - Settings of new projects

    /// A new project starts with the settings that were changed last, in whichever project that was.
    private func newContent() -> ProjectContent {
        let defaults = UserDefaults.standard
        var content = ProjectContent()
        content.languageID = defaults.string(forKey: "languageID") ?? content.languageID
        content.showsSecondary = defaults.bool(forKey: "showsSecondarySubtitles")
        content.style = Self.setting(forKey: "subtitleStyle") ?? content.style
        content.secondaryStyle = Self.setting(forKey: "secondarySubtitleStyle") ?? content.secondaryStyle
        return content
    }

    private func keepSettings(of content: ProjectContent, changedFrom old: ProjectContent) {
        let defaults = UserDefaults.standard
        if content.languageID != old.languageID { defaults.set(content.languageID, forKey: "languageID") }
        if content.showsSecondary != old.showsSecondary { defaults.set(content.showsSecondary, forKey: "showsSecondarySubtitles") }
        if content.style != old.style { defaults.set(try? JSONEncoder().encode(content.style), forKey: "subtitleStyle") }
        if content.secondaryStyle != old.secondaryStyle {
            defaults.set(try? JSONEncoder().encode(content.secondaryStyle), forKey: "secondarySubtitleStyle")
        }
    }

    private static func setting<Value: Decodable>(forKey key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    // MARK: - Opening files

    /// Asks for a file and opens it.
    func chooseMedia() {
        if let access = askForMedia(message: String(localized: "Choose a video or audio file to add subtitles to")) {
            open([access], chosenIn: projectID)
        }
    }

    /// Asks for another file for this project. The transcript and the subtitles stay.
    func chooseReplacement() {
        guard let access = askForMedia(message: String(localized: "Choose the video or audio file for this project")) else { return }
        let id = projectID
        Task {
            let file = await OpenedMedia(access)
            guard id == projectID, !isWorking else { return }
            if let file { replaceMedia(with: file) } else { errorMessage = Self.message(forUnusable: [access]) }
        }
    }

    private func askForMedia(message: String) -> MediaAccess? {
        saveNow()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = MediaAccess.contentTypes
        panel.allowsMultipleSelection = false
        panel.message = message
        if isMediaMissing, let media, !media.file.folder.isEmpty { panel.directoryURL = URL(filePath: media.file.folder, directoryHint: .isDirectory) }
        return panel.runModal() == .OK ? panel.url.map(MediaAccess.init(chosen:)) : nil
    }

    /// Opens files the user has chosen or dropped, or asks what to do with them.
    /// - Parameter id: the project that was open then.
    func open(_ files: [MediaAccess], chosenIn id: UUID?) {
        Task {
            var opened: [OpenedMedia] = []
            var unusable: [MediaAccess] = []
            for access in files {
                if let file = await OpenedMedia(access) { opened.append(file) } else { unusable.append(access) }
            }
            if !opened.isEmpty { open(opened, unusable: unusable, chosenIn: id) }
            // A question mentions them too, and while something is being worked on, no file can be opened.
            if !unusable.isEmpty, question == nil, opened.isEmpty || !isWorking { errorMessage = Self.message(forUnusable: unusable) }
        }
    }

    private func open(_ files: [OpenedMedia], unusable: [MediaAccess], chosenIn id: UUID?) {
        guard !isWorking else {
            errorMessage = String(localized: "Before you open another file, cancel the work in progress or wait until it's done.")
            return
        }
        guard canOpen, let file = files.first else { return }
        let isSingle = files.count == 1
        let existing = isSingle ? library.project(madeWith: file.media.file, except: projectID) : nil
        if projectID == nil {
            if !isSingle { return newProjects(with: files) }
            if existing == nil { return newProject(with: file) }
        } else if isSingle {
            if let media, media.file.hasSameContent(as: file.media.file) {
                // The file the project already has. That is only news if it was missing.
                if access == nil, !(isLocatingMedia && keepsCopy) { useOriginal(file) } else if keepsCopy { relink(to: file) }
                return
            }
            // Unless the user went on to another project while a slow disk was being read.
            if media == nil, existing == nil, id == projectID { return replaceMedia(with: file) }
        }
        question = OpenQuestion(files: files, unusable: unusable, existing: existing)
    }

    /// Makes a project for each file, and leaves the user in the list.
    func newProjects(with files: [OpenedMedia]) {
        guard closeProject() else { return }
        // The new projects should be seen.
        showsTrash = false
        projectSearch = ""
        tagFilter = nil
        Task {
            do {
                for file in files {
                    var content = newContent()
                    content.trackName = file.media.file.nameWithoutExtension
                    var info = ProjectInfo(created: .now)
                    info.media = file.media
                    let id = UUID()
                    try await library.save(.init(id: id, content: content, info: info, isNew: true))
                    library.updateThumbnail(of: id, from: file)
                }
            } catch {
                errorMessage = CoreMessages.message(for: error)
            }
            library.refresh()
        }
    }

    static func message(forUnusable files: [MediaAccess]) -> String {
        let names = files.map(\.url.lastPathComponent).formatted(.list(type: .and))
        return String(localized: "Can't open \(names). Choose video or audio files that QuickTime Player can play.")
    }

    // MARK: - Media

    /// What is known about the project's file, even if it can't be found; nil if it has none.
    var media: ProjectMedia? { info.media }
    /// nil if there is no file to play.
    var mediaURL: URL? { access?.url }
    var isMediaMissing: Bool { media != nil && access == nil && !isLocatingMedia }
    var mediaDuration: Double { access == nil ? 0 : media?.duration ?? 0 }
    var hasVideo: Bool { access != nil && media?.hasVideo == true }
    /// Whether the subtitles may not fit the file.
    var hasMediaChanged: Bool { subtitledFile != nil && !document.lines.isEmpty }

    /// Gives the project another file. If it keeps a copy, it gets one of the new file first.
    func replaceMedia(with file: OpenedMedia) {
        let isSame = media?.file.hasSameContent(as: file.media.file) == true
        if isSame, media?.copyID != nil {
            if access != nil || isLocatingMedia { relink(to: file) } else { useOriginal(file) }
        } else if !isSame, media?.copyID != nil {
            checkOriginal { isThere in
                if isThere { self.keepCopy(of: file) } else { self.copyQuestion = .replace(file) }
            }
        } else {
            setMedia(file)
        }
    }

    /// - Parameter copyID: the copy the project has of this file.
    private func setMedia(_ file: OpenedMedia, copyID: UUID? = nil) {
        if media?.file.hasSameContent(as: file.media.file) != true {
            info.modified = .now
            selection = nil
            searchMessage = nil
        }
        if trackName.isEmpty { trackName = file.media.file.nameWithoutExtension }
        use(file, copyID: copyID)
    }

    /// Remembers where the original is now, while the copy stays in use.
    private func relink(to file: OpenedMedia) {
        guard !file.access.isInProject else { return }
        info.media?.bookmark = file.media.bookmark
        info.media?.file = file.media.file
        isOriginalMissing = false
    }

    /// Looks for the file of the project that was just opened.
    private func locateMedia() {
        guard let media, let id = projectID else { return }
        isLocatingMedia = true
        mediaTask = Task {
            let copy = library.copy(of: media, in: id)
            if let copy, var file = await OpenedMedia(MediaAccess(copy: copy)) {
                guard !Task.isCancelled else { return }
                // What is known about the original may have changed in the meantime.
                file.media.file = self.media?.file ?? media.file
                file.media.bookmark = self.media?.bookmark
                use(file, copyID: media.copyID)
                findOriginal()
                return
            }
            guard !Task.isCancelled else { return }
            // On a network disk, this can take a while.
            let access = await Task.detached { MediaAccess(reopening: media) }.value
            let file = await OpenedMedia(access)
            guard !Task.isCancelled else { return }
            isLocatingMedia = false
            // Using it gives up a copy that can't be played. That is only right if the original
            // is still the same; otherwise the user decides.
            if let file, copy == nil || file.media.file.hasSameContent(as: media.file) { useOriginal(file) }
        }
    }

    /// Uses the original because the copy, if there is one, is missing or can't be played.
    private func useOriginal(_ file: OpenedMedia) {
        let hadCopy = keepsCopy
        use(file)
        // Otherwise it would be taken for a good copy the next time.
        if hadCopy, let id = projectID, saveNow() { library.removeCopies(of: id, except: nil) }
    }

    /// Notices whether the original of the copy is still there, and where it is now.
    private func findOriginal() {
        guard let media else { return }
        originalTask = Task {
            let original = await MediaAccess.original(of: media)
            // The user may have chosen it, or another file, in the meantime.
            guard !Task.isCancelled, self.media == media else { return }
            isOriginalMissing = original == nil
            guard let original else { return }
            info.media?.bookmark = original.bookmark
            info.media?.file = original.file
        }
    }

    /// - Parameter copyID: the copy the project has of this file.
    private func use(_ file: OpenedMedia, copyID: UUID? = nil) {
        mediaTask?.cancel()
        originalTask?.cancel()
        isLocatingMedia = false
        isOriginalMissing = false
        isCheckingCopy = false
        // Only the place of the same recording has changed.
        let goesOn = isPlaying && media?.file.hasSameContent(as: file.media.file) == true
        rememberPosition()

        let old = media
        let isDifferent = old.map { !$0.file.hasSameContent(as: file.media.file) } ?? false
        if isDifferent, subtitledFile == nil, !document.lines.isEmpty { subtitledFile = old?.file }
        if subtitledFile?.hasSameContent(as: file.media.file) == true { subtitledFile = nil }
        // These say something about the recording. They stay true of a version of the same length.
        if isDifferent, abs((old?.duration ?? 0) - (file.media.duration ?? .infinity)) > 0.5 {
            report = nil
            unscriptedRegions = []
            info.position = 0
        }

        player.pause()
        info.media = file.media
        info.media?.copyID = copyID
        let used = projectID.flatMap { library.copy(of: info.media, in: $0) }.map(MediaAccess.init(copy:)) ?? file.access
        player.replaceCurrentItem(with: AVPlayerItem(url: used.url))
        access = used
        seek(to: info.position)
        if goesOn { player.play() }
        if let id = projectID, isDifferent || hasVideo && library.entries.first(where: { $0.id == id })?.thumbnailDate == nil {
            library.updateThumbnail(of: id, from: file) { [weak self] in
                if self?.projectID == id { await self?.save() }
            }
        }

        videoInfo = nil
        mediaTask = Task {
            let info = await VideoInfo.load(from: used.url)
            if !Task.isCancelled { videoInfo = info }
        }
    }

    // MARK: - Copy of the media

    /// Whether the project keeps a copy, so that it still works without the original.
    var keepsCopy: Bool { media?.copyID != nil }

    func setKeepsCopy(_ isOn: Bool) {
        guard isOn != keepsCopy, let media, let access else { return }
        if isOn {
            // It may have been moved or changed since the project was opened.
            isCheckingCopy = true
            originalTask?.cancel()
            originalTask = Task {
                var file = await OpenedMedia(access)
                if file?.media.file.hasSameContent(as: media.file) != true {
                    let moved = await Task.detached { MediaAccess(reopening: media) }.value
                    file = await OpenedMedia(moved) ?? file
                }
                guard !Task.isCancelled else { return }
                isCheckingCopy = false
                guard !isWorking, !isAsking else { return }
                if let file { keepCopy(of: file) } else { errorMessage = Self.message(forFailedCopy: CocoaError(.fileReadNoSuchFile)) }
            }
        } else {
            checkOriginal { isThere in
                if isThere { self.removeCopy() } else { self.copyQuestion = .remove }
            }
        }
    }

    /// Finds out whether something is left of the video without the copy.
    private func checkOriginal(then decide: @escaping (_ isThere: Bool) -> Void) {
        guard let media else { return }
        isCheckingCopy = true
        originalTask?.cancel()
        originalTask = Task {
            let isThere = await MediaAccess.original(of: media) != nil
            guard !Task.isCancelled else { return }
            isCheckingCopy = false
            isOriginalMissing = !isThere
            // Something else may have been started in the meantime.
            if !isWorking, !isAsking { decide(isThere) }
        }
    }

    /// Copies a file into the project and uses it from then on. Until that is done, and if it
    /// fails, everything stays as it was.
    func keepCopy(of file: OpenedMedia) {
        // The project has to be on disk first.
        guard let id = projectID, !isWorking, saveNow() else { return }
        errorMessage = nil
        do {
            // A question may have been open for a while. The project must describe what is copied.
            if let now = MediaFile(at: file.access.url), !now.hasSameContent(as: file.media.file) { throw MediaCopy.CopyError.originalChanged }
            let copy = try library.newCopy(of: file.access.url, for: id)
            // On the same disk, this takes no time.
            if try copy.clone() { return finishCopy(copy, of: file, in: id) }

            isWorking = true
            workTitle = String(localized: "Copying the file…")
            workProgress = 0
            workTask = Task {
                defer {
                    isWorking = false
                    workTask = nil
                }
                do {
                    try await copy.copyData { fraction in
                        Task { @MainActor [weak self] in
                            guard let self, self.isWorking else { return }
                            self.workProgress = fraction
                        }
                    }
                    finishCopy(copy, of: file, in: id)
                } catch is CancellationError {
                    // Cancelled by the user; the project is as it was.
                } catch {
                    errorMessage = Self.message(forFailedCopy: error)
                }
            }
        } catch {
            errorMessage = Self.message(forFailedCopy: error)
        }
    }

    private func finishCopy(_ copy: MediaCopy, of file: OpenedMedia, in id: UUID) {
        setMedia(file, copyID: copy.id)
        // An earlier copy counts until the project is saved. If that fails, one of them is
        // removed the next time the project is opened.
        if saveNow() { library.removeCopies(of: id, except: copy.id) }
    }

    private static func message(forFailedCopy error: Error) -> String {
        String(localized: "The file couldn't be copied: \(CoreMessages.message(for: error))")
    }

    /// Deletes the copy, and goes on with the original if it is there.
    func removeCopy() {
        guard let id = projectID, let copyID = media?.copyID else { return }
        rememberPosition()
        info.media?.copyID = nil
        guard saveNow() else {
            info.media?.copyID = copyID
            return
        }
        player.pause()
        player.replaceCurrentItem(with: nil)
        access = nil
        videoInfo = nil
        isOriginalMissing = false
        library.removeCopies(of: id, except: nil)
        locateMedia()
    }

    func togglePlayback() {
        guard mediaURL != nil else { return }
        if isPlaying {
            player.pause()
        } else {
            if mediaDuration > 0, currentTime >= mediaDuration - 0.05 { seek(to: 0) }
            player.play()
        }
    }

    func seek(to time: Double) {
        guard access != nil else { return }
        let clamped = min(max(0, time), mediaDuration)
        currentTime = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Seconds the skip buttons and ⇧← / ⇧→ move by; set in Settings.
    static let skipSecondsKey = "skipSeconds"
    static let skipSecondsRange = 1...15
    static var skipSeconds: Int {
        let stored = UserDefaults.standard.integer(forKey: skipSecondsKey)
        return stored == 0 ? 5 : min(max(stored, skipSecondsRange.lowerBound), skipSecondsRange.upperBound)
    }

    func skip(forward: Bool) {
        guard mediaURL != nil else { return }
        seek(to: currentTime + Double(forward ? Self.skipSeconds : -Self.skipSeconds))
    }

    /// Moves one video frame (1/30 s for audio) and stops there.
    func stepFrame(forward: Bool) {
        guard mediaURL != nil else { return }
        player.pause()
        let rate = videoInfo.map(\.frameRate).flatMap { $0 > 1 ? $0 : nil } ?? 30
        seek(to: currentTime + (forward ? 1 : -1) / rate)
    }

    // MARK: - Lyrics search

    func searchLyrics() {
        let track = trackName.trimmingCharacters(in: .whitespaces)
        guard !track.isEmpty, !isSearching else { return }
        isSearching = true
        searchMessage = nil
        let artist = artistName
        let duration = mediaDuration > 0 ? mediaDuration : nil
        searchTask = Task {
            // After it was cancelled, another project may be open.
            defer { if !Task.isCancelled { isSearching = false } }
            do {
                let found = try await LRCLIBClient().search(track: track, artist: artist)
                guard !Task.isCancelled else { return }
                searchResults = LRCLIBClient.rank(found, mediaDuration: duration)
                if searchResults.isEmpty {
                    searchMessage = String(localized: "No matching lyrics found. Try other keywords, or paste a transcript instead.")
                    selectedResultID = nil
                } else if let first = searchResults.first {
                    // Preselect the version closest in length; the user can pick another.
                    selectResult(first.id)
                }
            } catch {
                guard !Task.isCancelled else { return }
                searchResults = []
                searchMessage = String(localized: "Search failed: \(CoreMessages.message(for: error))")
            }
        }
    }

    func selectResult(_ id: Int) {
        guard let result = searchResults.first(where: { $0.id == id }) else { return }
        selectedResultID = id
        lyricsText = LyricsCleaner.clean(result.lyricsText ?? "").joined(separator: "\n")
    }

    private var selectedResult: LyricsSearchResult? {
        searchResults.first { $0.id == selectedResultID }
    }

    // MARK: - Aligning

    var canAlign: Bool {
        guard mediaURL != nil, !isWorking else { return false }
        switch source {
        case .paste: return !pastedScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .transcribe: return true
        case .lyrics: return !lyricsText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// The subtitle lines the current script would produce.
    var scriptLines: [String] {
        switch source {
        case .paste:
            // Pasted LRC keeps its line structure; its time tags are dropped and re-aligned.
            if LyricsCleaner.isLRC(pastedScript) {
                return LyricsCleaner.parseLRC(pastedScript).map(\.text).filter { !$0.isEmpty }
            }
            return ScriptSegmenter.segment(pastedScript, mode: autoWrap ? .automatic(maxWidth: maxLineWidth) : .keepLineBreaks)
        case .lyrics:
            return ScriptSegmenter.segment(lyricsText, mode: .keepLineBreaks)
        case .transcribe:
            return []
        }
    }

    func align(using models: ModelManager, undoManager: UndoManager?) {
        guard canAlign, let url = mediaURL else { return }
        guard let modelID = models.activeModelID else {
            needsModel = true
            return
        }
        let store = models.store
        let language = language
        let source = source
        let lines = scriptLines
        let maxWidth = maxLineWidth
        let scriptDuration = source == .lyrics ? selectedResult?.duration : nil

        player.pause()
        isWorking = true
        errorMessage = nil
        workProgress = nil

        workTask = Task {
            defer {
                isWorking = false
                workTask = nil
            }
            do {
                let loadedModel = recognizer?.modelID != modelID
                let engine = try await loadEngine(modelID, from: store)
                try Task.checkCancellation()

                workTitle = String(localized: "Reading audio…")
                let samples = try await Task.detached { try await AudioExtractor.samples(from: url) }.value
                try Task.checkCancellation()

                let duration = mediaDuration > 0 ? mediaDuration : nil
                let reportProgress: @Sendable (Double) -> Void = { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.isWorking else { return }
                        self.workProgress = fraction
                    }
                }
                workProgress = 0
                let result: [SubtitleLine]
                var regions: [ClosedRange<Double>] = []
                switch source {
                case .transcribe:
                    workTitle = String(localized: "Recognizing speech…")
                    let recognition = try await engine.recognize(samples: samples, language: language, progress: reportProgress)
                    result = try CaptionBuilder.transcribe(recognition, maxWidth: maxWidth, traditionalChinese: language.prefersTraditionalChinese, mediaDuration: duration)
                case .paste, .lyrics:
                    // The model reads the script against the audio, which also works for
                    // singing and noisy recordings where free transcription gets the words wrong.
                    workTitle = String(localized: "Aligning subtitles…")
                    let started = Date()
                    let alignment = try await engine.align(scriptLines: lines, samples: samples, language: language, progress: reportProgress)
                    result = alignment.lines
                    regions = alignment.unscriptedRegions

                    alignmentCount += 1
                    let run = AlignmentLog.Run(
                        projectID: projectID, ordinal: alignmentCount, loadedModel: loadedModel, modelID: modelID,
                        mediaName: url.lastPathComponent, sampleCount: samples.count,
                        audioChecksum: samples.reduce(0) { $0 + Double(abs($1)) },
                        language: language.id, scriptLines: lines,
                        seconds: Date().timeIntervalSince(started), alignment: alignment
                    )
                    Task.detached(priority: .utility) { AlignmentLog.write(run) }
                }
                try Task.checkCancellation()

                // Taken only now, because the subtitles can be edited in the meantime.
                let previous = document
                var aligned = SubtitleDocument(lines: result)
                aligned.carryOverSecondaryText(from: previous)
                document = aligned
                unscriptedRegions = regions.map { UnscriptedRegion(range: $0) }
                selection = nil
                lastCoalesceKey = nil
                report = AlignmentReport(lines: result, mediaDuration: duration, scriptDuration: scriptDuration)
                let previousFile = subtitledFile ?? media?.file
                subtitledFile = nil
                if !previous.lines.isEmpty {
                    registerUndo(previous, madeFor: previousFile, name: String(localized: "Align Subtitles", comment: "Undo action name"), undoManager: undoManager)
                }
            } catch is CancellationError {
                // Cancelled by the user; keep whatever was there before.
            } catch {
                if !Task.isCancelled { errorMessage = CoreMessages.message(for: error) }
            }
        }
    }

    func cancelWork() {
        workTask?.cancel()
    }

    private func loadEngine(_ modelID: String, from store: ModelStore) async throws -> WhisperRecognizer {
        if let recognizer, recognizer.modelID == modelID { return recognizer.engine }
        workTitle = String(localized: "Loading speech model…")
        recognizer = nil
        let engine = try await WhisperRecognizer(modelFolder: store.folder(for: modelID), supportFolder: store.baseFolder)
        recognizer = (modelID, engine)
        return engine
    }

    // MARK: - Speech outside the script

    /// Transcribes an unscripted passage and adds the result as subtitles.
    func fillRegion(_ region: UnscriptedRegion, using models: ModelManager, undoManager: UndoManager?) {
        guard !isWorking, let url = mediaURL else { return }
        guard let modelID = models.activeModelID else {
            needsModel = true
            return
        }
        let store = models.store
        let language = language
        let maxWidth = maxLineWidth

        player.pause()
        isWorking = true
        fillingRegionID = region.id
        errorMessage = nil
        workProgress = nil

        workTask = Task {
            defer {
                isWorking = false
                fillingRegionID = nil
                workTask = nil
            }
            do {
                let engine = try await loadEngine(modelID, from: store)
                try Task.checkCancellation()

                workTitle = String(localized: "Recognizing this passage…")
                let samples = try await Task.detached { try await AudioExtractor.samples(from: url) }.value
                try Task.checkCancellation()
                workProgress = 0
                let lines = try await engine.transcribe(region: region.range, samples: samples, language: language, maxWidth: maxWidth) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.isWorking else { return }
                        self.workProgress = fraction
                    }
                }
                try Task.checkCancellation()

                guard !lines.isEmpty else {
                    errorMessage = String(localized: "No text was recognized in this passage. You can use Add to write subtitles yourself.")
                    return
                }
                edit("Recognize Subtitles", undoManager: undoManager) { $0.insert(lines) }
            } catch is CancellationError {
                // Cancelled by the user; nothing was added.
            } catch {
                if !Task.isCancelled { errorMessage = CoreMessages.message(for: error) }
            }
        }
    }

    /// Hides the hint for a passage the user does not want subtitles for.
    func dismissRegion(_ id: UnscriptedRegion.ID) {
        unscriptedRegions.removeAll { $0.id == id }
    }

    // MARK: - Editing

    /// Applies a change to the subtitles and makes it undoable. Changes sharing a
    /// `coalesceKey` (typing in one line) collapse into a single undo step.
    func edit(_ name: LocalizedStringResource, undoManager: UndoManager?, coalesceKey: String? = nil, _ change: (inout SubtitleDocument) -> Void) {
        let before = document
        change(&document)
        guard before != document else { return }
        if let coalesceKey, coalesceKey == lastCoalesceKey { return }
        lastCoalesceKey = coalesceKey
        registerUndo(before, name: String(localized: name), undoManager: undoManager)
    }

    /// - Parameter file: the file the subtitles were made for, if the change was to make them for the file the project has now.
    private func registerUndo(_ snapshot: SubtitleDocument, madeFor file: MediaFile? = nil, name: String, undoManager: UndoManager?) {
        guard let undoManager else { return }
        // One click can take over a typed time and then add a line. The undo manager would make a single step of both.
        let isOwnStep = undoManager.groupsByEvent && undoManager.groupingLevel == 0
        if isOwnStep {
            undoManager.groupsByEvent = false
            undoManager.beginUndoGrouping()
        }
        defer {
            if isOwnStep {
                undoManager.endUndoGrouping()
                undoManager.groupsByEvent = true
            }
        }
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                let current = model.document
                var currentFile: MediaFile?
                if let file {
                    currentFile = model.subtitledFile ?? model.media?.file
                    model.subtitledFile = model.media?.file.hasSameContent(as: file) == true ? nil : file
                }
                model.document = snapshot
                model.lastCoalesceKey = nil
                if let selection = model.selection, model.document.index(of: selection) == nil {
                    model.selection = nil
                }
                model.registerUndo(current, madeFor: currentFile, name: name, undoManager: undoManager)
            }
        }
        undoManager.setActionName(name)
    }

    func addLine(undoManager: UndoManager?) {
        finishTyping()
        var newID: SubtitleLine.ID?
        edit("Add Subtitle", undoManager: undoManager) { document in
            if let selection {
                newID = document.insertLine(after: selection)
            } else {
                newID = document.insertLine(after: nil, at: currentTime)
            }
        }
        if let newID { selection = newID }
    }

    func deleteSelected(undoManager: UndoManager?) {
        guard let id = selection, let index = document.index(of: id) else { return }
        edit("Delete Subtitle", undoManager: undoManager) { $0.delete(id) }
        let lines = document.lines
        selection = lines.isEmpty ? nil : lines[min(index, lines.count - 1)].id
    }

    /// Splits the selected line at the playhead when it is inside the line, otherwise in the middle.
    func splitSelected(undoManager: UndoManager?) {
        finishTyping()
        guard let id = selection else { return }
        let time = currentTime
        edit("Split Subtitle", undoManager: undoManager) { $0.split(id, time: time) }
    }

    func mergeSelectedWithNext(undoManager: UndoManager?) {
        finishTyping()
        guard let id = selection else { return }
        edit("Merge Subtitles", undoManager: undoManager) { $0.mergeWithNext(id) }
    }

    // MARK: - Translating

    /// The subtitles, ready to be translated into the chosen language.
    func translationRequest(onlyMissing: Bool) -> TranslationRequest {
        let source = language.code == nil ? SpeechLanguage.detect(in: document.lines.map(\.text)) : language
        let target = SpeechLanguage.translationTargets.first { $0.id == translationTargetID } ?? .default
        return TranslationRequest(
            document, onlyMissing: onlyMissing, source: source, target: target, background: translationBackground
        )
    }

    /// A title and an artist tell a model a lot, so they are filled in when the search has found them.
    func suggestTranslationBackground() {
        guard translationBackground.isEmpty, source == .lyrics, let result = selectedResult else { return }
        translationBackground = [result.trackName, result.artistName].filter { !$0.isEmpty }.joined(separator: " – ")
    }

    /// - Parameters:
    ///   - texts: translations by line number, as numbered in `request`.
    ///   - earlier: the subtitles as they were when translating began. Lines edited since are left alone.
    func applyTranslation(
        _ texts: [Int: String], of request: TranslationRequest, madeFrom earlier: SubtitleDocument? = nil, undoManager: UndoManager?
    ) {
        var secondaryTexts: [SubtitleLine.ID: String] = [:]
        for line in request.lines { secondaryTexts[line.id] = texts[line.number] }
        edit("Translate Subtitles", undoManager: undoManager) { $0.setSecondaryTexts(secondaryTexts, unlessEditedSince: earlier) }
        showsSecondary = true
    }

    /// Translates with the model built into macOS.
    func translate(_ request: TranslationRequest, undoManager: UndoManager?) {
        guard !isWorking else { return }
        let earlier = document
        isWorking = true
        errorMessage = nil
        workTitle = String(localized: "Translating subtitles…")
        workProgress = 0

        workTask = Task {
            defer {
                isWorking = false
                workTask = nil
            }
            do {
                let texts = try await OnDeviceTranslator().translate(request) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.isWorking else { return }
                        self.workProgress = fraction
                    }
                }
                applyTranslation(texts, of: request, madeFrom: earlier, undoManager: undoManager)
                let missing = request.wanted.count - texts.count
                if missing > 0 {
                    errorMessage = String(localized: "\(missing) lines couldn't be translated and were left empty. Write them yourself, or choose Translate again to fill them in another way.")
                }
            } catch is CancellationError {
                // Cancelled by the user; nothing was changed.
            } catch {
                if !Task.isCancelled { errorMessage = CoreMessages.message(for: error) }
            }
        }
    }

    // MARK: - Export

    var canExport: Bool { !document.lines.isEmpty && !isWorking }

    /// Asks where to save, then writes the subtitle file, the video, or both.
    func export(_ content: ExportContent, tracks: SubtitleTracks, options: VideoExportOptions) {
        guard canExport else { return }
        saveNow()
        let wantsVideo = content != .srt && hasVideo
        // Also without the video, the subtitles are named after it and suggested for its folder.
        let baseName = media?.file.nameWithoutExtension ?? projectName
        let folder = media?.file.folder ?? ""
        var directory = folder.isEmpty ? nil : URL(filePath: folder, directoryHint: .isDirectory)
        // Exporting each subtitle on its own must not suggest the same file twice.
        let secondarySuffix = String(localized: "-secondary", comment: "Suffix added to the file name when exporting only the secondary subtitles")

        // Collect every destination first, so cancelling halfway writes nothing.
        var subtitleURL: URL?
        if content != .video || !hasVideo {
            let type = UTType(filenameExtension: "srt") ?? .plainText
            let name = baseName + (tracks == .secondary ? secondarySuffix : "") + ".srt"
            guard let url = askDestination(type: type, name: name, directory: directory, title: String(localized: "Save SRT Subtitle File")) else { return }
            subtitleURL = url
            directory = url.deletingLastPathComponent()
        }
        var videoURL: URL?
        if wantsVideo {
            // The file type follows the source, so the source's codec and audio fit as they are.
            let container = videoInfo.flatMap { SubtitleBurner.plan(for: $0, options: options) }?.container ?? .mp4
            let suffix = tracks == .secondary
                ? secondarySuffix
                : String(localized: "-subtitled", comment: "Suffix added to the video's file name when exporting with subtitles")
            let name = baseName + suffix + "." + container.fileExtension
            guard let url = askDestination(type: container == .mov ? .quickTimeMovie : .mpeg4Movie, name: name, directory: directory, title: String(localized: "Save Video with Subtitles")) else { return }
            guard !isMedia(url) else {
                errorMessage = String(localized: "The exported file can't replace the original video.")
                return
            }
            videoURL = url
        }

        let lines = document.lines.showing(tracks)
        if let subtitleURL {
            do {
                try SRTWriter.write(lines, placement: secondaryStyle.placement, to: subtitleURL)
            } catch {
                errorMessage = String(localized: "Can't save the SRT file: \(error.localizedDescription)")
                return
            }
        }
        guard let videoURL, let mediaURL else {
            if let subtitleURL {
                info.addExportedTag(from: library.tags)
                NSWorkspace.shared.activateFileViewerSelecting([subtitleURL])
            }
            return
        }

        let style = style
        // A subtitle shown alone needs no room for the other one.
        let secondaryStyle = tracks == .both ? secondaryStyle : nil
        player.pause()
        isWorking = true
        errorMessage = nil
        workTitle = String(localized: "Exporting video…")
        workProgress = 0

        workTask = Task {
            defer {
                isWorking = false
                workTask = nil
            }
            do {
                try await SubtitleBurner.burn(
                    lines: lines, style: style, secondaryStyle: secondaryStyle,
                    source: mediaURL, destination: videoURL, options: options
                ) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, self.isWorking else { return }
                        self.workProgress = fraction
                    }
                }
                // The project can't have been left in the meantime.
                info.addExportedTag(from: library.tags)
                NSWorkspace.shared.activateFileViewerSelecting([videoURL])
            } catch is CancellationError {
                // Cancelled by the user; the partial file has been removed.
            } catch {
                if !Task.isCancelled { errorMessage = CoreMessages.message(for: error) }
            }
        }
    }

    /// Whether this is the project's video, which may be used from a copy at the moment.
    private func isMedia(_ url: URL) -> Bool {
        guard let file = media?.file else { return false }
        if url.standardizedFileURL == mediaURL?.standardizedFileURL { return true }
        if url.standardizedFileURL.path == URL(filePath: file.folder + file.name).standardizedFileURL.path { return true }
        // It may have been moved since.
        return MediaFile(at: url)?.hasSameContent(as: file) == true
    }

    private func askDestination(type: UTType, name: String, directory: URL?, title: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.message = title
        panel.allowedContentTypes = [type]
        panel.directoryURL = directory
        panel.nameFieldStringValue = name
        return panel.runModal() == .OK ? panel.url : nil
    }
}
