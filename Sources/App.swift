import AppKit
#if SHELF_GUI_FIXTURE
import Combine
#endif
import SwiftUI
import Carbon.HIToolbox
import ServiceManagement
import UniformTypeIdentifiers

private extension NSEvent {
    var isShelfFind: Bool {
        guard type == .keyDown,
              modifierFlags.intersection([.command, .option, .shift, .control, .function]) == .command else { return false }
        return charactersIgnoringModifiers?.lowercased() == "f"
    }
}

class Panel: EdgePanel {
    // A nonactivating panel can own keyboard focus while another app remains active.
    var keyboardState: (visible: Bool, key: Bool) { (isVisible, isKeyWindow) }
    weak var searchField: NSSearchField?

    func focusSearch() -> Bool {
        guard let field = searchField, field.window === self, field.isEnabled,
              !field.isHiddenOrHasHiddenAncestor, makeFirstResponder(field) else { return false }
        field.selectText(nil)
        guard let responder = firstResponder else { return false }
        return responder === field || field.currentEditor() === responder
    }

    var escape: () -> Void = {}
    var handle: (NSEvent) -> Bool = { _ in false }
    // While a shortcut is being recorded, every key goes to the recorder first.
    var recording: () -> Bool = { false }
    var commandChanged: (Bool) -> Void = { _ in }
    override func resignKey() {
        commandChanged(false)
        super.resignKey()
    }
    // Shelf shortcuts get the first look, ahead of the Edit menu. Command-C is
    // matched by key code, exactly as `Shelf.handle` matches it. When the shelf
    // declines, for example while a text field is being edited, the event
    // continues to the views and then to the menu's nil-targeted commands.
    static func claimsKeyEquivalent(command: Bool, find: Bool, keyCode: Int, characters: String?) -> Bool {
        command && (find || NumberKeys.index(for: keyCode) != nil || characters?.lowercased() == "a" ||
            keyCode == kVK_ANSI_C || [kVK_Delete,kVK_ForwardDelete].contains(keyCode))
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown,
           recording() || (firstResponder is NSTextView && event.modifierFlags.contains(.command) &&
                            ["c", "x"].contains(event.charactersIgnoringModifiers?.lowercased() ?? "")) ||
           Self.claimsKeyEquivalent(command: event.modifierFlags.contains(.command), find: event.isShelfFind,
                                    keyCode: Int(event.keyCode), characters: event.charactersIgnoringModifiers),
           handle(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged {
            commandChanged(event.modifierFlags.contains(.command))
        }
        if event.type == .keyDown, handle(event) { return }
        super.sendEvent(event)
    }
    override func cancelOperation(_ sender: Any?) { escape() }
}

#if !SHELF_TEST
@main
#endif
final class Shelf: NSObject, NSApplicationDelegate, ObservableObject {
    static func main() {
        let app = NSApplication.shared
        let shelf = Shelf()
        app.delegate = shelf
        withExtendedLifetime(shelf) { app.run() }
    }
    #if RENDER_TEST || SHELF_TEST
    let demo = true
    // Rendering demo Settings must never initialize the lazy Carbon registrar.
    var shortcut: Shortcut { preconditionFailure("Unexpected shortcut access in demo fixture") }
    #else
    let demo = CommandLine.arguments.contains("--demo")
    lazy var shortcut = Shortcut()
    #endif
    @Published var open = false {
        didSet { if settings && open != oldValue { resetExclusionSession() } }
    }
    var generation = 0 {
        didSet { if pasteAccessMessage != nil { pasteAccessMessage = nil } }
    }
    @Published var commandHeld = false
    @Published var readingSize = 100
    var metricScale: CGFloat = 1
    var textScale: CGFloat {
        let preferred = NSFont.preferredFont(forTextStyle: .body, options: [:]).pointSize / 13
        return max(1, preferred, metricScale, CGFloat(readingSize) / 100)
    }
    func updateSize() {
        guard open, let screen = panel.screen ?? NSScreen.main else { return }
        let size = Placement.layout(on: screen.frame, visible: screen.visibleFrame, scale: textScale)
        if layout != size { layout = size }
        panel.setFrame(frame(on: screen), display: true)
    }
    // Settings uses a taller frame on the same display. Cards use the shelf height.
    func frame(on screen: NSScreen) -> CGRect {
        let height = settings ? Placement.settingsHeight(screen: screen.frame, visible: screen.visibleFrame, scale: textScale) : nil
        return Placement.shelf(in: screen.frame, scale: textScale, height: height)
    }
    // Expand upward for Settings and shrink on Back. Only a visible shelf resizes.
    private func resizeForMode() {
        guard open, let panel, panel.isVisible, let screen = panel.screen ?? NSScreen.main else { return }
        let target = frame(on: screen)
        guard panel.frame != target else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrame(target, display: true)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.24
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(target, display: true)
            }
        }
    }
    private(set) var inspectorDraft: InspectorDraft?
    @Published private(set) var draftExpired = false
    @Published private(set) var draftQuitCancelled = false
    private var restoringInspector = false

    func dismissDraftNotice() {
        draftExpired = false
        draftQuitCancelled = false
    }

    var storageDraftGuidance: String? {
        guard draftBehindStorage else { return nil }
        if reviewRequired {
            return "Your draft is unavailable. Review can’t recover it. Quitting or expiry discards it."
        }
        return "Your draft is in memory only. Retry doesn’t save it. Quitting or expiry discards it."
    }

    func inspectorAppeared(_ draft: InspectorDraft) {
        if storageProblem == nil, inspectorDraft === draft { restoringInspector = false }
    }

    @Published var inspecting: UUID? {
        didSet {
            guard inspecting != oldValue else { return }
            restoringInspector = false
            if message == Self.draftWarning { message = "" }
            inspectorDraft = inspecting.flatMap { id in library.clips.first { $0.id == id }.map(InspectorDraft.init) }
            if inspecting != nil { resetPasteRequest() }
        }
    }
    @Published var boardFilter = "" { didSet { if boardFilter != oldValue { selection = CardSelection() } } }
    @Published var startHidden = false
    @Published var copyOnly = false {
        didSet {
            guard copyOnly != oldValue else { return }
            resetPasteRequest()
            pasteAccessMessage = nil
            // Turning the mode off must never revive a previous destination.
            pasteTarget = .noDestination
        }
    }
    @Published var canPaste = false
    var returnAction: String { canPaste ? "Return · Attempt paste" : "Return · Copy only" }
    var returnHelp: String {
        copyOnly ? "Copy Only is on. Return and double-click copy the clip. Press ⌘V in your destination." : pasteTarget.help
    }
    @Published private(set) var pasteAccessMessage: String?
    private var requestingPasteAccess = false

    func enableAutomaticPaste(preflight: () -> Bool = CGPreflightPostEventAccess,
                              request: () -> Bool = CGRequestPostEventAccess) {
        guard !demo else { return }
        checkPasteAccess(preflight: preflight, request: request)
    }

    private func checkPasteAccess(preflight: () -> Bool, request: () -> Bool) {
        let opening = generation
        let navigation = pasteRequest
        func current() -> Bool {
            !copyOnly && open && settings && storageProblem == nil && !quitting && generation == opening && pasteRequest == navigation
        }
        guard current(), !requestingPasteAccess else { return }
        requestingPasteAccess = true
        defer { requestingPasteAccess = false }
        var available = preflight()
        guard current() else { return }
        if !available {
            // A prompt can change focus. Never upgrade or resume this opening.
            if canPaste { pasteTarget = .permissionRequired }
            guard current() else { return }
            _ = request()
            guard current() else { return }
            available = preflight()
        }
        guard current() else { return }
        pasteAccessMessage = available
            ? "Event access is available. Reopen the shelf from your destination to check automatic paste."
            : PasteTarget.permissionRequired.help
    }
    var boards: [String] { Set(library.clips.compactMap(\.board)).sorted() }
    func canEditBoard(_ name: String) -> Bool {
        readOnly == nil && storageProblem == nil && !reviewRequired && !stackTransaction &&
            !quitting && library.boardColors[name] != nil
    }
    @Published var access = BackgroundOptions()
    var status: NSStatusItem!
    var panel: Panel!
    var revision = 0
    private var lastObservation: RevisionSample?
    // Only the most recent admission. Never save marker diagnostics to history.
    @Published private(set) var latestMarkerlessClip: UUID?
    // Display context for the newest 64 clips only. Never part of Clip or Snapshot.
    @Published private(set) var focusHints: [UUID: String] = [:]
    private var pasteTarget: PasteTarget = .noDestination {
        didSet { canPaste = pasteTarget.destination != nil }
    }
    private var pasteRequest = UUID()
    private var noticePanel: NSPanel?
    private var history: HistoryWriter?
    @Published private(set) var loading = false
    private var quitting = false
    var canExportClip: Bool { !quitting && !loading && !reviewRequired && storageProblem == nil }
    private var reading = false
    private(set) var preparingCopy = false
    private var stackTransaction = false
    private var pruningForWrite = false
    private var captureSession = UUID()
    @Published var storageProblem: String? {
        didSet {
            // Recovery can reveal Settings again before a permission callback returns.
            if settings && storageProblem != nil {
                resetPasteRequest()
                pasteAccessMessage = nil
                invalidateExclusionUndo()
            }
            if oldValue != nil && storageProblem == nil { protectRestoredExclusions() }
        }
    }
    @Published private(set) var reviewRequired = false
    static let heldMessage = "Capture stayed paused after a safety stop. Start capture when ready."
    // Authenticated history whose startup prune could not be sealed. Nothing was
    // written. Show the pruned clips, keep expiring them, and allow plain copies.
    // Capture, edits, deletion, retention and Stack changes stay off until Retry.
    @Published private(set) var readOnly: String? {
        didSet {
            if settings && readOnly != nil { invalidateExclusionUndo() }
            if oldValue != nil && readOnly == nil { protectRestoredExclusions() }
        }
    }
    private var readOnlyStore: HistoryStore?
    // Once a sealed history has opened, Retry must never become first-run setup.
    private var requireExistingHistory = false
    // Assigning a @Published property inside its own didSet runs the observer again.
    private var restoringReadOnly = false
    private var capturePreference: CapturePreference {
        #if TRIAL_PAUSED
        CapturePreference(store: UserDefaults.standard, trial: true)
        #else
        CapturePreference(store: UserDefaults.standard, trial: false)
        #endif
    }
    @Published private(set) var review: ReviewFlow?
    var capacityNotice: String? {
        get { warnings.notice }
        set { warnings.notice = newValue }
    }
    @Published private var warnings = CapacityWarnings() {
        didSet {
            guard !demo else { return }
            if let pause = warnings.pause, oldValue.pause != pause {
                UserDefaults.standard.set(pause.rawValue, forKey: CapacityWarnings.preference)
            }
            guard oldValue.notice != capacityNotice, let status else { return }
            status.button?.image = capacityNotice.flatMap {
                NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: $0)
            } ?? MenuBarIcon.cards
            status.button?.toolTip = capacityNotice ?? "Sky Paste"
        }
    }
    @Published var library = Library() {
        didSet {
            guard oldValue != library, !restoringReadOnly else { return }
            // Read-only history may only lose clips that have expired.
            if readOnly != nil, !Self.onlyExpired(library, from: oldValue, hours: hours) {
                restoringReadOnly = true
                library = oldValue
                restoringReadOnly = false
                message = "History is read-only. Nothing was changed."
                return
            }
            if !focusHints.isEmpty {
                // Drop deleted, expired, edited and refreshed entries. A successful
                // admission below can supply a new hint for the same retained ID.
                var kept: [UUID: String] = [:]
                for clip in library.clips.prefix(64) {
                    if let name = focusHints[clip.id],
                       oldValue.clips.prefix(64).first(where: { $0.id == clip.id }) == clip {
                        kept[clip.id] = name
                    }
                }
                if kept != focusHints { focusHints = kept }
            }
            if let id = latestMarkerlessClip,
               library.clips.first(where: { $0.id == id })?.text != oldValue.clips.first(where: { $0.id == id })?.text {
                latestMarkerlessClip = nil
            }
            selection.retainVisible(selectionOrder)
            if storageProblem == nil && !pruningForWrite { persist() }
        }
    }
    @Published var layout = Placement(width: 1440, height: 900)
    @Published var query = "" { didSet { if query != oldValue { selection = CardSelection() } } }
    @Published var tab = "History" {
        didSet {
            if tab != oldValue {
                resetPasteRequest()
                selection = CardSelection()
                boardFilter = ""
            }
        }
    }
    @Published var selection = CardSelection()
    var draggingCard: UUID?
    var pendingDeletion: ClipDeletion? {
        didSet { if pendingDeletion != nil && pendingDeletion != oldValue { resetPasteRequest() } }
    }
    var deletionPanel: EdgePanel { panel }
    var canDelete: Bool { storageProblem == nil && readOnly == nil && inspecting == nil && !settings }
    func afterDeletion() {
        if !boards.contains(boardFilter) { boardFilter = "" }
        message = ""
    }
    var selected: UUID? {
        get { selection.focus }
        set { selection.select(newValue) }
    }
    @Published var settings = false {
        didSet {
            if settings && !oldValue {
                resetPasteRequest()
                if !demo { loginItem = LoginItemState.read(SMAppService.mainApp) }
            }
            if !settings { pasteAccessMessage = nil; recordingShortcut = false }
            if settings != oldValue {
                resetExclusionSession()
                resizeForMode()
            }
        }
    }
    @Published var paused = true
    @Published var message = ""
    private struct ChooserIssue {
        let text: String
        let duplicateID: String?
    }
    @Published private var chooserIssues = [ChooserIssue]()
    var chooserFeedback: String? {
        chooserIssues.isEmpty ? nil : "Not added: " + chooserIssues.map(\.text).joined(separator: "; ") + "."
    }
    var inlineChooserFeedback: String? { capacityNotice == nil ? nil : chooserFeedback }
    private func updateChooserIssues(_ issues: [ChooserIssue]) {
        // A newer status may have replaced the chooser's copy in the shelf header.
        let ownsMessage = chooserFeedback == message
        chooserIssues = issues
        if ownsMessage { message = chooserFeedback ?? "" }
    }
    @Published var copyFailure: CopyFailure?
    // The saved shortcut choice. `shortcut.active` is what is actually registered.
    @Published var hotKey: HotKey? = .standard
    @Published var recordingShortcut = false
    @Published var shortcutProblem: String?
    @Published var loginItem = LoginItemState(status: .notRegistered)
    // A newly captured clip, briefly highlighted while the shelf is open.
    @Published var arrival: UUID?
    #if SHELF_GUI_FIXTURE
    let fixtureChooser = FixtureChooser()
    let fixtureRetention = PassthroughSubject<Double, Never>()
    var fixtureSliderValue: Double?
    #endif
    #if SHELF_POINTER_SMOKE
    var fixtureDelivered = false
    var fixtureDragged = false
    var fixtureCancelled = false
    var fixtureWarning: Int?
    #endif
    private var choosingApps = false
    private var clickMonitor: Any?
    @Published var hours = 24 {
        didSet {
            if readOnly == nil, hours < oldValue { history?.restrictActiveWrite(to: hours) }
            guard readOnly != nil, hours != oldValue, !restoringReadOnly else { return }
            restoringReadOnly = true
            hours = oldValue
            restoringReadOnly = false
        }
    }

    static func onlyExpired(_ new: Library, from old: Library, hours: Int, now: Date = Date()) -> Bool {
        let kept = Set(new.clips.map(\.id))
        let removed = old.clips.filter { !kept.contains($0.id) }
        let names = Set(new.clips.compactMap(\.board))
        return new.boardColors == old.boardColors.filter { names.contains($0.key) } &&
            new.clips == old.clips.filter { kept.contains($0.id) } &&
            new.stack == old.stack.filter { kept.contains($0) } &&
            removed.allSatisfy { Retention.expired($0.date, hours: hours, now: now) }
    }
    struct ExclusionAddition: Identifiable, Equatable {
        let id = UUID()
        let identifier: String
    }
    @Published private(set) var exclusionAdditions: [ExclusionAddition] = []
    private var exclusionSession = UUID()
    private var protectedExclusions = Set<String>()

    private func invalidateExclusionUndo() {
        exclusionSession = UUID()
        exclusionAdditions = []
    }
    private func protectRestoredExclusions() {
        guard open, settings else { return }
        // Keep earlier protections even if a rule was removed before the interruption.
        protectedExclusions.formUnion(ExcludedApps.ids(ignored).map { $0.lowercased() })
    }
    private func resetExclusionSession() {
        invalidateExclusionUndo()
        updateChooserIssues([])
        // Include hidden rules and even defaults previously removed by the user.
        protectedExclusions = open && settings
            ? Set((ExcludedApps.ids(ignored) + ExcludedApps.ids(ExcludedApps.defaults)).map { $0.lowercased() })
            : []
    }

    private var exclusionPreferences: PreferenceStore?
    func loadExclusions(from store: PreferenceStore) {
        exclusionPreferences = store
        ignored = store.string(forKey: "ignored") ?? ignored
        resetExclusionSession()
    }
    var canEditExclusions: Bool {
        exclusionPreferences != nil && history != nil && readOnly == nil && storageProblem == nil && !reviewRequired
    }
    func addExclusions(_ ids: [String]) {
        guard open, settings, canEditExclusions, ids.allSatisfy(ExcludedApps.validID) else { return }
        let session = exclusionSession
        var next = ignored
        var additions = [ExclusionAddition]()
        for id in ids {
            let updated = ExcludedApps.adding(id, to: next)
            guard updated != next else { continue }
            next = updated
            if !protectedExclusions.contains(id.lowercased()) {
                additions.append(ExclusionAddition(identifier: id))
            }
        }
        setExclusions(next)
        guard session == exclusionSession, canEditExclusions, ignored == next, !additions.isEmpty else { return }
        exclusionAdditions += additions
    }
    func undoExclusionAdd(_ addition: ExclusionAddition) {
        let key = addition.identifier.lowercased()
        guard open, settings, canEditExclusions, exclusionAdditions.contains(addition),
              !protectedExclusions.contains(key),
              ExcludedApps.ids(ignored).contains(where: { $0.lowercased() == key }) else { return }
        setExclusions(ExcludedApps.removing(addition.identifier, from: ignored))
    }
    func setExclusions(_ next: String) {
        guard canEditExclusions, next != ignored, let exclusionPreferences else { return }
        // Commit the preference in this action, even if Settings disappears immediately.
        exclusionPreferences.set(next, forKey: "ignored")
        let retained = Set(ExcludedApps.ids(next).map { $0.lowercased() })
        updateChooserIssues(chooserIssues.filter { issue in
            guard let id = issue.duplicateID else { return true }
            return retained.contains(id.lowercased())
        })
        // Ordinary minus-button removal also consumes that specific Undo action.
        exclusionAdditions.removeAll { !retained.contains($0.identifier.lowercased()) }
        ignored = next
        configure()
    }
    @Published private(set) var ignored = ExcludedApps.defaults
    var results: [Clip] {
        let list = tab == "Stack" ? library.queued : library.clips
        return list.filter { (tab != "Pinned" || ($0.pinned && (boardFilter.isEmpty || $0.board == boardFilter))) && $0.matches(query) }
    }
    var current: Clip? {
        let ids = selectedIDs
        return results.first { $0.id == selected && ids.contains($0.id) } ?? results.first { ids.contains($0.id) }
    }

    @objc private func displayOptionsChanged(_ notification: Notification) { updateSize() }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        updateSize()
    }

    func wirePanelKeys() {
        panel.escape = { [weak self] in self?.back() }
        panel.handle = { [weak self] event in self?.handle(event) ?? false }
        panel.recording = { [weak self] in self?.recordingShortcut == true }
        panel.commandChanged = { [weak self] held in
            guard let self else { return }
            self.commandHeld = self.open && held
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenuAccess()
        panel = Panel(contentRect: NSRect(x: 0, y: 0, width: 950, height: 400),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = EdgePanel.shelfLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hidesOnDeactivate = false
        panel.title = "Sky Paste"
        wirePanelKeys()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(displayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        let host = NSHostingView(rootView: ShelfView(s: self))
        host.sizingOptions = []
        panel.contentView = host
        if demo {
            addSamples()
        } else {
            let defaults = UserDefaults.standard
            copyOnly = defaults.bool(forKey: "copyOnly")
            hotKey = HotKey.saved(in: defaults)
            loadExclusions(from: defaults)
            paused = capturePreference.startsPaused
            let storedSize = defaults.integer(forKey: "readingSize")
            if [125, 150].contains(storedSize) { readingSize = storedSize }
            startHidden = defaults.bool(forKey: "startHidden")
            setBackground(defaults.object(forKey: "runInBackground") as? Bool ?? true)
            configureShortcut()
            loadHistory()
            Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in self?.poll() }
        }
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.expire() }
        #if RENDER_TEST
        runRenderTest()
        #else
        if !startHidden || !message.isEmpty { show() }
        #endif
    }

    private func loadHistory() {
        guard !demo, !loading, !reviewRequired else { return }
        loading = true
        storageProblem = "Opening encrypted history…"
        HistoryWriter.queue.async { [requireExisting = requireExistingHistory] in
            let result = autoreleasepool { Result { try HistoryStore.local(requireExisting: requireExisting) } }
            DispatchQueue.main.async { [self] in
                loading = false
                switch result {
                case .success(let store):
                    hours = store.saved.hours
                    if let prune = store.unsavedPrune {
                        // Keep the store, and its lock, without a writer.
                        requireExistingHistory = true
                        library = prune.snapshot.library
                        readOnlyStore = store
                        readOnly = Self.readOnlyMessage(prune.reason)
                        paused = true
                        capturePreference.safetyPause(.storage)
                        storageProblem = nil
                        break
                    }
                    library = store.saved.library
                    history = HistoryWriter(store)
                    storageProblem = nil
                    warnings.restore(UserDefaults.standard.string(forKey: CapacityWarnings.preference))
                    if capacityNotice != nil { paused = true }
                    else if paused, capturePreference.hold != nil { message = Self.heldMessage }
                    configure()
                case .failure(let error): storageFailed(error)
                }
                if quitting, history == nil {
                    quitting = false
                    // Read-only history has no unsaved changes to lose.
                    NSApp.reply(toApplicationShouldTerminate: readOnly != nil)
                }
            }
        }
    }

    @MainActor func reviewHistory() {
        guard !demo, canReview else { return }
        do {
            let directory = try HistoryStore.localDirectory(create: false)
            let storage = ReviewStore(source: directory, key: { try? HistoryKey.local(create: false) },
                                      writerLock: history?.reviewLock)
            startReview(storage)
        } catch { storageProblem = "Cannot locate the history folder. Keep every file in place." }
    }

    private var canReview: Bool {
        reviewRequired && review == nil && paused && !loading && !quitting &&
            !preparingCopy && !stackTransaction && history?.saving != true
    }

    @MainActor func startReview(_ storage: ReviewStore) {
        guard canReview else { return }
        let flow = ReviewFlow(host:self, storage:storage)
        review = flow
        Task { await flow.start() }
    }

    @MainActor func finishReview() {
        switch review?.phase {
        case .cancelled, .blocked, .prepared: review = nil
        default: return
        }
    }

    static func readOnlyMessage(_ reason: HistoryError) -> String {
        let fix: String
        switch reason {
        case .disk: fix = "Free disk space, then Retry."
        case .memory: fix = "Free memory, then Retry."
        default: fix = "The history is too large to save."
        }
        return "Read-only. Expired clips couldn’t be removed from disk. " + fix
    }

    func retryStorage() {
        guard !reviewRequired, !loading else { return }
        if readOnly != nil {
            // Release the lock, then reopen and classify again from disk.
            resetPasteRequest()
            inspecting = nil
            readOnlyStore = nil
            readOnly = nil
            loadHistory()
            return
        }
        guard history != nil else { loadHistory(); return }
        // Accepted edits may have aged out after their Inspector was closed.
        persist()
    }

    func setCapture(_ on: Bool) {
        guard readOnly == nil else { return }
        if on {
            capacityNotice = nil
            if message == Self.heldMessage { message = "" }
        }
        paused = !on
        if !demo { capturePreference.userChose(capture: on) }
        configure()
    }

    // Only lock contention while opening (another running copy) says nothing about this
    // history: it pauses this session without a lasting hold. Every other failure holds
    // capture across launches until the user explicitly starts it again.
    static func holdsCapture(after error: Error, opened: Bool) -> Bool {
        if case HistoryError.busy = error, !opened { return false }
        return true
    }

    private func storageFailed(_ error: Error) {
        paused = true
        if !demo, Self.holdsCapture(after: error, opened: history != nil) {
            capturePreference.safetyPause(.storage)
        }
        let state = history == nil ? "Can’t open history." : "Changes unsaved. Capture paused."
        switch error {
        case is ExpiredProposal:
            storageProblem = state + " Clips expired while saving. Retry to save the remaining history."
        case HistoryError.interrupted:
            reviewRequired = true
            captureSession = UUID()
            lastObservation = nil
            storageProblem = "History needs review. Preserve the entire history folder. A review can prepare a separate encrypted copy."
        case HistoryError.unpairedKey:
            storageProblem = "A history key exists, but its history file is missing. Retry can’t fix this. If you have a backup, quit and restore it. To start fresh, quit and rename the key’s Account from history-v1 to history-v1-old in Keychain Access. Keep the old key, as a backup may need it."
        case HistoryError.changed where history == nil:
            storageProblem = "History is missing or changed while opening. Preserve the folder and matching key. Check the expected file before retrying."
        case HistoryError.changed:
            storageProblem = "History changed on disk. Capture paused. Quit and reopen to load the disk copy."
        case HistoryError.memory: storageProblem = state + " Free memory and retry."
        case HistoryError.disk: storageProblem = state + " Free disk space and retry."
        case HistoryError.length: storageProblem = state + " Invalid or unsupported encrypted history length."
        default:
            storageProblem = history == nil ? "Can’t open history. Check file, key or other copies." :
                state + " Check disk space and access. Retry before quitting."
        }
        if draftBehindStorage { expire() }
        if !demo, !open { show() }
    }

    // Expire against the current library, never a rejected writer snapshot.
    // Suppress only the automatic save caused by this prune.
    private func pruneForWrite() {
        let now = Date()
        guard library.clips.contains(where: { Retention.expired($0.date, hours: hours, now: now) }) else { return }
        pruningForWrite = true
        defer { pruningForWrite = false }
        expire(now: now)
    }

    func persist() { persist(rebuilds: ExpiredProposal.maxRebuilds) }

    private func persist(rebuilds: Int) {
        guard !reviewRequired, readOnly == nil, !stackTransaction, let history else { return }
        pruneForWrite()
        history.save(Snapshot(library: library, hours: hours)) { [self] outcome in
            let error: Error?
            switch outcome {
            case .superseded: return // The newer request reports.
            case .expired, .committed:
                // A newer snapshot is still saving. It owns the result and any quit reply.
                if history.saving { return }
                pruneForWrite()
                // A rejection still needs a fresh destination check even if the
                // remaining library happens to match the last committed version.
                if outcome.error != nil || history.committed != Snapshot(library: library, hours: hours) {
                    if rebuilds > 0 {
                        persist(rebuilds: rebuilds - 1)
                        return
                    }
                    error = ExpiredProposal()
                } else { error = nil }
            case .failed(let failure): error = failure
            }
            if let error {
                storageFailed(error)
            } else {
                if draftBehindStorage { restoringInspector = true }
                storageProblem = nil
            }
            if quitting {
                quitting = false
                NSApp.reply(toApplicationShouldTerminate: error == nil && inspectorDraft?.isDirty != true)
            }
        }
    }

    func terminationReply(saved: Snapshot?, busy: Bool = false, confirmDiscard: () -> Bool) -> NSApplication.TerminateReply {
        // A draft is outside the writer's snapshot. A successful Retry must not
        // complete a deferred quit and silently lose it.
        let dirtyDraft = inspectorDraft?.isDirty == true
        if busy { return dirtyDraft ? .terminateCancel : .terminateLater }
        if !dirtyDraft {
            guard let saved, saved != Snapshot(library: library, hours: hours) else { return .terminateNow }
        }
        return confirmDiscard() ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        requestTermination {
            let alert = NSAlert()
            alert.messageText = "Quit without saving changes?"
            alert.informativeText = inspectorDraft?.isDirty == true
                ? "Your Inspector draft and any unsaved history changes will be lost."
                : "Unsaved changes will be lost. Cancel to return to the shelf and retry."
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.addButton(withTitle: "Quit Without Saving").hasDestructiveAction = true
            alert.window.level = NSWindow.Level(rawValue: EdgePanel.shelfLevel.rawValue + 1)
            return alert.runModal() == .alertSecondButtonReturn
        }
    }

    @MainActor func requestTermination(confirmDiscard: () -> Bool) -> NSApplication.TerminateReply {
        if review?.phase == .writing { return .terminateCancel }
        if storageProblem == nil, !canLeaveInspector() { return .terminateCancel }
        if preparingCopy {
            message = "Copy in progress. Try quitting again when it finishes."
            return .terminateCancel
        }
        let busy = loading || history?.saving == true
        let reply = terminationReply(saved: history?.committed, busy: busy, confirmDiscard: confirmDiscard)
        quitting = reply == .terminateLater
        if busy, reply == .terminateCancel, draftBehindStorage {
            draftQuitCancelled = true
            if !open, panel != nil { show() } else { panel?.makeKeyAndOrderFront(nil) }
        }
        return reply
    }

    func expire(now: Date = Date(), previousHours: Int = Retention.unlimited) {
        let limit = min(previousHours, hours)
        // Review freezes the library, not the lifetime of an unsaved edit.
        // A duplicate capture may have refreshed the date since inspection began.
        if let inspecting, let draft = inspectorDraft,
           let clip = library.clips.first(where: { $0.id == inspecting }),
           Retention.expired(clip.date, hours: limit, now: now) {
            if draft.isDirty { draftExpired = true }
            self.inspecting = nil
            draft.discardExpired()
        }
        guard !reviewRequired else { return }
        library.prune(hours: limit, now: now)
        if let inspecting, !library.clips.contains(where: { $0.id == inspecting }) { self.inspecting = nil }
        if !boards.contains(boardFilter) { boardFilter = "" }
    }
    func configure() {
        #if SHELF_GUI_FIXTURE
        guard !reviewRequired, history != nil else { return }
        persist()
        #else
        guard !demo, !reviewRequired, history != nil else { return }
        captureSession = UUID()
        lastObservation = nil
        let defaults = UserDefaults.standard
        defaults.set(startHidden, forKey: "startHidden")
        persist()
        // The saved capture choice changes only through setCapture.
        _ = captureChanged(reset: true) { NSPasteboard.general.changeCount }
        #endif
    }

    // After an invalid count or counter reset, the current item may predate resume.
    // Establish a fresh baseline without requesting its contents.
    func captureChanged(reset: Bool = false, count: () -> Int) -> Bool {
        guard !paused else { return false }
        let prior = revision
        let sampled = Date()
        revision = count()
        guard Clipboard.validStartingRevision(revision) else {
            lastObservation = nil
            if reset || Clipboard.validStartingRevision(prior) {
                capacityNotice = "Clipboard count unavailable. Capture will skip the first item after recovery."
            }
            return false
        }
        // A valid baseline can corroborate the next change, never the existing item.
        lastObservation = RevisionSample(count: revision, time: sampled)
        guard !reset else { return false }
        guard Clipboard.validStartingRevision(prior), revision >= prior else {
            capacityNotice = "Clipboard changed unexpectedly. Copy again to save this item."
            return false
        }
        return revision != prior
    }
    func poll() {
        guard !demo, !paused, !reading, !quitting, storageProblem == nil, history != nil else { return }
        let board = NSPasteboard.general
        var previous = lastObservation
        let focus = FocusSample.current()
        let changed = captureChanged(count: { board.changeCount })
        lastObservation?.focus = focus
        guard changed else { return }
        if board.accessBehavior == .alwaysDeny {
            paused = true
            capturePreference.safetyPause(.access)
            configure()
            message = "Clipboard access denied"
            return
        }
        guard let initial = CaptureIdentity.current() else {
            lastObservation?.focus = nil
            return
        }
        // A switch across the count read invalidates only the optional hint.
        if focus?.matches(initial) != true {
            previous?.focus = nil
            lastObservation?.focus = nil
        }
        reading = true
        Clipboard.reader.async { [revision, ignored, captureSession, previous] in
            var failure: Library.Admission?
            var interrupted = false
            var missingMarker = false
            var focusHint: String?
            let source = "\(initial.pid):\(initial.launched?.timeIntervalSinceReferenceDate ?? -1):\(initial.id ?? "")"
            let clip = autoreleasepool {
                let board = NSPasteboard.general
                var first = true
                return Clipboard.capture(ignored: ignored, revision: revision, previous: previous,
                    ownPID: ProcessInfo.processInfo.processIdentifier, identity: {
                        if first { first = false; return initial }
                        return DispatchQueue.main.sync { CaptureIdentity.current() }
                    }, count: { board.changeCount }, acquire: {
                        ClipboardIsolation.acquire(revision: revision, bundleID: initial.id ?? "", ignored: ignored,
                                                   available: Capacity.available(), source: source)
                    }, now: Date.init,
                    verify: LocalArtwork.matches, onForegroundInterruption: { interrupted = true },
                    onMissingMarker: { missingMarker = true; focusHint = $0 },
                    onFailure: { failure = $0 })
            }
            DispatchQueue.main.async { [self, failure, interrupted, missingMarker, focusHint] in
                reading = false
                guard !paused, !quitting, storageProblem == nil, captureSession == self.captureSession,
                      self.revision == revision, ignored == self.ignored else { return }
                guard let final = initial.finishObservation(&lastObservation, interrupted: interrupted,
                    sameRevision: NSPasteboard.general.changeCount == revision, current: CaptureIdentity.current) else {
                    capacityNotice = "Copy skipped. The clipboard or source changed during capture."
                    return
                }
                if let failure { record(failure) }
                if var clip {
                    if !final.unique { clip.source = "Unknown"; clip.reportedAppV1 = nil }
                    let timely = previous?.isTimely(revision, now: Date()) == true
                    admit(clip, missingMarker: missingMarker, focusHint: final.unique && timely ? focusHint : nil)
                }
            }
        }
    }
    func admit(_ item: Clip, available: Int = Capacity.available(), missingMarker: Bool = false,
               focusHint: String? = nil) {
        expire()
        guard storageProblem == nil, readOnly == nil else { return }
        // A new History card enters first while the others glide right. The view
        // limits motion to History and falls back to a fade with Reduce Motion.
        let animate = open && tab == "History" && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var result = Library.Admission.empty
        withAnimation(animate ? .spring(duration: 0.38, bounce: 0.12) : nil) {
            result = library.add(item, available: available)
        }
        record(result)
        if result == .added || result == .refreshed, let saved = library.clips.first {
            latestMarkerlessClip = missingMarker ? saved.id : nil
            focusHints[saved.id] = missingMarker && saved.reportedAppV1 == nil ? focusHint : nil
        }
        if open, result == .added || result == .refreshed, let first = library.clips.first?.id {
            arrival = first
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                if self?.arrival == first { self?.arrival = nil }
            }
        }
    }
    private func record(_ result: Library.Admission) {
        warnings.record(result)
        if result == .full {
            paused = true
            if !demo { capturePreference.safetyPause(.capacity) }
        }
    }
    @objc func toggle() { open ? hide() : show() }
    private static let draftWarning = "Save or discard your edits first."
    private var draftBehindStorage: Bool { storageProblem != nil && inspectorDraft?.isDirty == true }
    private var reviewWriting: Bool { MainActor.assumeIsolated { review?.phase == .writing } }

    private func canLeaveInspector() -> Bool {
        guard inspectorDraft?.isDirty == true else { return true }
        message = Self.draftWarning
        if !open, panel != nil { show() } else { panel?.makeKeyAndOrderFront(nil) }
        return false
    }

    func showSettings() {
        guard storageProblem == nil, panel?.attachedSheet == nil, canLeaveInspector() else { return }
        inspecting = nil
        settings = true
    }

    func back() {
        guard draggingCard == nil else { return }
        if draftBehindStorage { hide() }
        // Escape delivered between Retry completion and the editor appearing
        // still belongs to the storage surface. Never discard a hidden draft.
        else if inspectorDraft?.isDirty == true && (restoringInspector || !open) { return }
        else if inspecting != nil { inspecting = nil }
        else if settings { settings = false }
        else if !query.isEmpty { query = "" }
        else { hide() }
    }
    func handle(_ event: NSEvent) -> Bool {
        let state = panel.keyboardState
        guard event.type == .keyDown, open, state.visible, state.key, pendingDeletion == nil, panel.attachedSheet == nil,
              event.window == nil || event.window === panel else { return false }
        if recordingShortcut { recordShortcut(event); return true }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = Int(event.keyCode)
        // Name and Pinboard use shared field editors. Only gate commands
        // here while inspecting. Leave Search and Settings responders alone.
        if flags == .command, panel.firstResponder is NSTextView, let draft = inspectorDraft,
           let command = event.charactersIgnoringModifiers?.lowercased(), command == "c" || command == "x" {
            return !draft.permitsExport(from: self, cutting: command == "x")
        }
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        if key == kVK_Escape {
            // Leave Escape to the native drag session instead of navigating the shelf.
            guard draggingCard == nil else { return false }
            back()
            return true
        }
        if flags == .command {
            if key == kVK_ANSI_W { hide(); return true }
            if key == kVK_ANSI_Q { NSApp.terminate(nil); return true }
            if key == kVK_ANSI_Comma {
                if settings { settings = false } else { showSettings() }
                return true
            }
        }
        guard !settings, inspecting == nil, storageProblem == nil else { return false }
        if event.isShelfFind { return panel.focusSearch() }
        if flags.isEmpty, let button = panel.firstResponder as? BoardColorButton,
           key == kVK_Space || key == kVK_Return || key == kVK_DownArrow {
            if !event.isARepeat { button.performClick(nil) }
            return true
        }
        if flags == .command, let index = NumberKeys.index(for: key) {
            guard !event.isARepeat else { return true }
            let displayed = results
            guard displayed.indices.contains(index) else { return true }
            let clip = displayed[index]
            selected = clip.id
            use(clip, paste: false)
            return true
        }
        if handleSelectionKey(event) { return true }
        let typing = panel.firstResponder is NSTextView
        if selectedIDs.count > 1 && !typing { return false }
        if !typing, flags == .command, key == kVK_ANSI_C, let current {
            use(current, paste: false)
            return true
        }
        guard flags.isEmpty else { return false }
        if key == kVK_Return { return handleReturn() }
        guard let current else { return false }
        if key == kVK_Space, !typing { inspecting = current.id; return true }
        let forward = key == kVK_DownArrow || (!typing && key == kVK_RightArrow)
        let backward = key == kVK_UpArrow || (!typing && key == kVK_LeftArrow)
        if forward || backward {
            let list = results
            let index = list.firstIndex { $0.id == current.id } ?? 0
            selected = list[min(list.count - 1, max(0, index + (forward ? 1 : -1)))].id
            return true
        }
        return false
    }
    func handleReturn() -> Bool {
        guard let current else { return false }
        use(current, paste: canPaste)
        return true
    }
    func hide(completion: @escaping () -> Void = {}) {
        // The draft may expire while a recovery copy is still being written.
        guard pendingDeletion == nil, panel?.attachedSheet == nil, !reviewWriting else { return }
        guard draftBehindStorage || canLeaveInspector() else { return }
        open = false
        commandHeld = false
        recordingShortcut = false
        generation += 1
        stopClickAway()
        let token = generation
        let finish = {
            defer { completion() }
            guard self.generation == token else { return }
            if let panel = self.panel {
                panel.orderOut(nil)
                self.query = ""
                self.settings = false
                self.selected = nil
            }
            // Retry may have succeeded during the slide. Keep the same draft
            // for reopening even if the storage warning has already cleared.
            if self.inspectorDraft?.isDirty == true { self.expire() }
            else { self.inspecting = nil }
        }
        #if SHELF_TEST
        if panel == nil {
            if let testDismiss { testDismiss(finish) } else { finish() }
            return
        }
        #endif
        #if SHELF_GUI_FIXTURE
        finish()
        #else
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !Placement.canSlide(panel.frame, screens: NSScreen.screens.map(\.frame)) {
            finish()
        } else {
            panel.slide(to: Placement.hidden(panel.frame), showing: false, completion: finish)
        }
        #endif
    }
    private func prepareOpening(_ target: @autoclosure () -> PasteTarget) {
        resetPasteRequest()
        pasteTarget = copyOnly ? .noDestination : target()
    }

    func show() {
        MainActor.assumeIsolated { SourceArtwork.shared.invalidate() }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        prepareOpening(!demo && storageProblem == nil ? PasteTarget.current() : .noDestination)
        expire()
        generation += 1
        open = true
        commandHeld = NSEvent.modifierFlags.contains(.command)
        layout = Placement.layout(on: screen.frame, visible: screen.visibleFrame, scale: textScale)
        let frame = frame(on: screen)
        startClickAway()
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && Placement.canSlide(frame, screens: NSScreen.screens.map(\.frame))
        panel.setFrame(animate ? Placement.hidden(frame) : frame, display: true)
        panel.alphaValue = animate ? 0 : 1
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
        if animate {
            // Let the first layout finish before starting the window animation.
            panel.displayIfNeeded()
            let token = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) {
                guard self.open, self.generation == token else { return }
                // Settings may have opened since, for example from the menu bar item.
                self.panel.slide(to: self.frame(on: screen), showing: true)
            }
        }
    }
    #if SHELF_TEST
    func enableAutomaticPasteFixture(preflight: () -> Bool, request: () -> Bool) {
        checkPasteAccess(preflight: preflight, request: request)
    }
    var mockBoard = MockPasteboard()
    var testDestination: CopyDestination?
    var testNow = DispatchTime.now
    var testDismiss: ((@escaping () -> Void) -> Void)?
    var testDecision: ((PasteNotice) -> Void)?
    var testDelay: ((DispatchTime, @escaping () -> Void) -> Void)?
    var testNotice: ((PasteNotice) -> Void)?
    func openFixture(_ target: @autoclosure () -> PasteTarget) {
        prepareOpening(target())
        generation += 1
        open = true
    }
    func setQuittingForTest(_ value: Bool) { quitting = value }
    func enterReadOnlyFixture(_ reason: HistoryError) { paused = true; readOnly = Self.readOnlyMessage(reason) }
    var testStackSave: ((Snapshot) throws -> Void)?
    func attachFixture(_ writer: HistoryWriter?) { history = writer }
    #endif

    private func saveStack(_ state: Snapshot, completion: @escaping (Error?) -> Void) {
        #if SHELF_TEST
        if let testStackSave {
            do { try testStackSave(state); completion(nil) }
            catch { completion(error) }
            return
        }
        #endif
        guard let history else { completion(demo ? nil : HistoryError.unavailable); return }
        // No coalescing across the publication barrier, including rollback.
        guard !history.saving else { completion(HistoryError.busy); return }
        // Only a committed outcome counts as durable.
        history.save(state) { completion($0.error) }
    }

    // Returning to the cards cannot revive a cancelled request. Navigation
    // invalidates its token even if the new surface closes before the next check.
    private var reuseBlocked: Bool {
        settings || inspecting != nil || pendingDeletion != nil || panel?.attachedSheet != nil ||
            quitting || storageProblem != nil || copyFailure != nil || reviewRequired
    }

    func use(_ clip: Clip, paste requestedPaste: Bool, plain: Bool = false) {
        guard open, !reuseBlocked else { return }
        guard !preparingCopy else { message = "Copy already in progress"; return }
        resetPasteRequest()
        let request = pasteRequest
        let paste = requestedPaste && !copyOnly
        let target = paste ? pasteTarget.destination : nil
        #if SHELF_TEST
        let board = testDestination
        #else
        let board: CopyDestination? = demo ? nil : NSPasteboard.general
        #endif
        let token = generation, scope = tab
        func contextValid() -> Bool {
            request == pasteRequest && generation == token && tab == scope && open && !reuseBlocked
        }
        let previous = board?.changeCount
        guard contextValid() else { return }
        if let previous, !Clipboard.validStartingRevision(previous) {
            copyFailure = .changed
            return
        }
        expire()
        guard storageProblem == nil, let clip = library.clips.first(where: { $0.id == clip.id }) else { return }
        let stack = tab == "Stack"
        if stack && !library.stack.contains(clip.id) { return }
        if stack && readOnly != nil { message = "Stack is read-only until history can be saved."; return }
        preparingCopy = true

        func ready(_ item: NSPasteboardItem?) {
            guard valid() else {
                preparingCopy = false
                if request == pasteRequest { message = "Copy cancelled" }
                return
            }
            guard let item else { preparingCopy = false; copyFailure = .invalid; return }
            // Avoid a needless durable dequeue if the clipboard already changed.
            if stack, let previous, board?.changeCount != previous {
                preparingCopy = false
                copyFailure = .changed
                return
            }
            guard valid() else { preparingCopy = false; return }
            var publication: CopyReceipt?
            func publish() -> Bool {
                guard valid() else { return false }
                if let board, let previous {
                    let sampled = Date()
                    switch Clipboard.write(item, to: board, startingAt: previous, proceed: contextValid) {
                    case .failure(let problem):
                        // An invalidation before clearing is a cancellation. Keep
                        // the warning if we may already have cleared the board.
                        if problem != .changed || contextValid() { copyFailure = problem }
                        return false
                    case .success(let receipt):
                        publication = receipt
                        revision = receipt.revision
                        lastObservation = paused ? nil : RevisionSample(count: receipt.revision, time: sampled)
                        return true
                    }
                }
                #if SHELF_TEST
                return mockBoard.write(clip, plain: plain, paste: paste)
                #else
                return true
                #endif
            }
            func published() {
                guard let publication else {
                    if demo { message = paste ? "Simulated paste • Clipboard unchanged" : "Simulated copy • Clipboard unchanged" }
                    return
                }
                didCopy(publication, paste: paste, target: target, request: request)
            }
            guard stack else {
                let copied = publish()
                preparingCopy = false
                if copied { published() }
                else if request == pasteRequest { message = "Copy failed" }
                return
            }
            guard history?.saving != true else {
                preparingCopy = false
                message = "Saving history. Try Stack copy again."
                return
            }
            pruneForWrite()
            let original = Snapshot(library: library, hours: hours)
            guard original.library.stack.contains(clip.id) else {
                if history?.committed != original { persist() }
                preparingCopy = false; message = "Stack changed. Copy cancelled"; return
            }
            var next = original
            next.library.stack.removeAll { $0 == clip.id }
            stackTransaction = true
            func finish(_ error: Error?) {
                // A rejected dequeue never authorized publication. Reconcile
                // the live queue, including failed compensation and newer edits.
                if error == nil || error is ExpiredProposal { pruneForWrite() }
                stackTransaction = false
                preparingCopy = false
                if error is ExpiredProposal {
                    message = "Copy cancelled. Clips expired while saving."
                    persist(rebuilds: ExpiredProposal.maxRebuilds - 1)
                } else if let error { storageFailed(error) }
                else if let history, history.committed != Snapshot(library: library, hours: hours) { persist() }
            }
            saveStack(next) { [self] error in
                if let error { finish(error); return }
                pruneForWrite()
                guard valid(), original == Snapshot(library: library, hours: hours), publish() else {
                    if request == pasteRequest { message = "Copy failed or Stack changed." }
                    // Preserve edits, arrivals and explicit deletions made while saving.
                    pruneForWrite()
                    saveStack(Snapshot(library: library, hours: hours), completion: finish)
                    return
                }
                library = next.library
                finish(nil)
                published()
            }
        }
        func valid() -> Bool {
            contextValid() && library.clips.contains(clip) &&
                !Retention.expired(clip.date, hours: hours, now: Date())
        }
        if board == nil { ready(Clipboard.output(clip, plain: plain)) }
        else { Clipboard.prepare(clip, plain: plain, completion: ready) }
    }

    private func resetPasteRequest() {
        pasteRequest = UUID()
        noticePanel?.orderOut(nil)
        noticePanel = nil
    }

    private func didCopy(_ receipt: CopyReceipt, paste: Bool, target: EligiblePasteTarget?, request: UUID) {
        // Publication is committed. Never requeue, rebind or retry.
        guard request == pasteRequest else { return }
        let opening = generation
        let screen = panel?.screen
        #if SHELF_TEST
        let now = testNow
        #else
        let now = DispatchTime.now
        #endif
        let eligible = open && !reuseBlocked && target?.eligible() == true
        guard request == pasteRequest, generation == opening else { return }
        let earliest = now() + 0.22
        let token = opening + 1 // hide advances the generation before either completion path.
        var finished = false
        func active() -> Bool {
            request == pasteRequest && token == generation && !open && !reuseBlocked &&
                panel?.isVisible != true && panel?.isKeyWindow != true
        }
        func report(_ notice: PasteNotice) {
            #if SHELF_TEST
            testDecision?(notice)
            #endif
            guard request == pasteRequest, token == generation, !open, !quitting else { return }
            showPasteNotice(notice, screen: screen)
        }
        hide {
            guard !finished else { return }
            finished = true
            guard active() else { report(.canceled); return }
            guard paste, let target else {
                report(receipt.isCurrent ? .copyOnly : .unverified)
                return
            }
            guard eligible, target.eligible(), active() else {
                report(receipt.isCurrent ? .canceled : .unverified)
                return
            }
            // Keep the old minimum delay and allow focus to settle even after a slow slide.
            let deadline = max(earliest, now() + 0.05)
            var dispatched = false
            let attempt = {
                guard !dispatched else { return }
                dispatched = true
                guard active() else { report(.canceled); return }
                report(target.attempt(receipt, active: active))
            }
            #if SHELF_TEST
            self.testDelay?(deadline, attempt)
            #else
            DispatchQueue.main.asyncAfter(deadline: deadline, execute: attempt)
            #endif
        }
    }

    // Keep fallback feedback independent of shelf messages, storage and copy alerts.
    private func showPasteNotice(_ notice: PasteNotice, screen: NSScreen?) {
        #if SHELF_TEST
        testNotice?(notice)
        #else
        guard let screen = NSScreen.screens.first(where: { $0 == screen }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let width = min(460, area.width)
        let label = NSTextField(wrappingLabelWithString: notice.rawValue)
        label.alignment = .center
        let contentWidth = max(1, width - 24)
        let height = ceil(label.sizeThatFits(NSSize(width: contentWidth, height: 500)).height) + 24
        let frame = NSRect(x: area.midX - width / 2, y: area.maxY - height - 20, width: width, height: height)
        let banner = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        banner.isRestorable = false
        banner.animationBehavior = .none
        banner.ignoresMouseEvents = true
        banner.hidesOnDeactivate = false
        banner.level = EdgePanel.shelfLevel
        banner.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        label.frame = NSRect(x: 12, y: 12, width: contentWidth, height: height - 24)
        banner.contentView?.addSubview(label)
        noticePanel = banner
        banner.orderFrontRegardless()
        NSAccessibility.post(element: banner, notification: .announcementRequested, userInfo: [
            .announcement: notice.rawValue, .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self, weak banner] in
            guard let self, let banner, self.noticePanel === banner else { return }
            banner.orderOut(nil)
            self.noticePanel = nil
        }
        #endif
    }
}

extension Shelf: CaptureHold {}

// Ordinary clicks in other apps dismiss the shelf, except while an interaction
// that belongs to the shelf is still in progress.
struct ClickAwayState: Equatable {
    var open = false
    var dragging = false
    var deleting = false
    var sheet = false
    var modal = false
    var choosingApps = false
    var requestingAccess = false
    var reviewWriting = false
    var alert = false
    var copying = false
    var dirtyInspector = false
    var dismisses: Bool {
        open && !dragging && !deleting && !sheet && !modal && !choosingApps && !requestingAccess &&
            !reviewWriting && !alert && !copying && !dirtyInspector
    }
}

extension Shelf {
    #if TRIAL_PAUSED
    static let trialBuild = true
    #else
    static let trialBuild = false
    #endif

    var clickAwayState: ClickAwayState {
        ClickAwayState(open: open, dragging: draggingCard != nil, deleting: pendingDeletion != nil,
                       sheet: panel?.attachedSheet != nil, modal: NSApp?.modalWindow != nil,
                       choosingApps: choosingApps, requestingAccess: requestingPasteAccess,
                       reviewWriting: reviewWriting, alert: copyFailure != nil,
                       copying: preparingCopy, dirtyInspector: inspectorDraft?.isDirty == true)
    }
    func outsideClick() {
        guard clickAwayState.dismisses else { return }
        hide()
    }
    func startClickAway() {
        #if !SHELF_TEST || SHELF_POINTER_SMOKE
        guard clickMonitor == nil else { return }
        // Mouse-down events delivered to other apps. Clicks on the shelf, its menus,
        // alerts and the menu bar item stay inside this app and never arrive here.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] _ in
            self?.outsideClick()
            #if SHELF_POINTER_SMOKE
            self?.stopClickAway()
            self?.fixtureDelivered = true
            #endif
        }
        #endif
    }
    func stopClickAway() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    func recordShortcut(_ event: NSEvent) {
        guard event.type == .keyDown, !event.isARepeat else { return }
        let flags = event.modifierFlags.intersection(HotKey.handled)
        if Int(event.keyCode) == kVK_Escape, flags.isEmpty {
            recordingShortcut = false
            shortcutProblem = nil
            return
        }
        switch HotKey.record(keyCode: Int(event.keyCode), flags: flags, characters: event.charactersIgnoringModifiers) {
        case .failure(let problem): shortcutProblem = problem.message
        case .success(let key): setShortcut(key)
        }
    }
    func setShortcut(_ next: HotKey?) {
        recordingShortcut = false
        guard !demo else { return }
        let choice = ShortcutChoice.after(shortcut.apply(next), requested: next, saved: hotKey)
        hotKey = choice.saved
        shortcutProblem = choice.problem
        if let store = choice.store { UserDefaults.standard.set(store, forKey: HotKey.preferenceKey) }
        updateShortcutAccess()
    }
    func shortcutPressed() {
        // The current shortcut pressed while recording keeps it unchanged.
        if recordingShortcut { recordingShortcut = false; shortcutProblem = nil } else { toggle() }
    }

    func refreshLoginOnReturn() {
        guard !demo, !Self.trialBuild else { return }
        let visible = open && settings && panel?.isVisible == true
        if let updated = loginItem.onReturn(settingsVisible: visible, service: SMAppService.mainApp) {
            loginItem = updated
        }
    }

    func setOpenAtLogin(_ on: Bool) {
        guard !demo, !Self.trialBuild else { return }
        loginItem = LoginItemState.change(on, service: SMAppService.mainApp)
    }
    func openLoginItemsSettings() {
        guard !demo else { return }
        SMAppService.openSystemSettingsLoginItems()
    }

    // A user-chosen app adds its bundle ID. Nothing is enumerated.
    func chooseExcludedApps() {
        guard open, settings else { return }
        let session = exclusionSession
        #if SHELF_GUI_FIXTURE
        guard canEditExclusions, !choosingApps else { return }
        let chooser = fixtureChooser
        #else
        guard !demo, canEditExclusions, !choosingApps else { return }
        let chooser = NSOpenPanel()
        chooser.title = "Exclude Apps from History"
        chooser.prompt = "Exclude"
        chooser.allowedContentTypes = [.application]
        chooser.allowsMultipleSelection = true
        chooser.canChooseDirectories = false
        chooser.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        chooser.level = NSWindow.Level(rawValue: EdgePanel.shelfLevel.rawValue + 1)
        #endif
        updateChooserIssues([])
        choosingApps = true
        defer { choosingApps = false }
        guard chooser.runModal() == .OK, session == exclusionSession, canEditExclusions else { return }
        var seen = Set(ExcludedApps.ids(ignored).map { $0.lowercased() })
        var ids = [String]()
        var skipped = [ChooserIssue]()
        for url in chooser.urls {
            #if SHELF_GUI_FIXTURE
            let name = "Fixture"
            let identifier: String? = url
            #else
            let name = FileManager.default.displayName(atPath: url.path)
            let identifier = Bundle(url: url)?.bundleIdentifier
            #endif
            guard let id = identifier, ExcludedApps.validID(id) else {
                skipped.append(ChooserIssue(text: name + " has no usable bundle ID", duplicateID: nil))
                continue
            }
            if seen.insert(id.lowercased()).inserted { ids.append(id) }
            else { skipped.append(ChooserIssue(text: name + " is already excluded", duplicateID: id)) }
        }
        addExclusions(ids)
        chooserIssues = skipped
        if let chooserFeedback { message = chooserFeedback }
    }
}
