import AppKit
import SwiftUI
import Carbon.HIToolbox

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    var escape: () -> Void = {}
    var handle: (NSEvent) -> Bool = { _ in false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handle(event) { return }
        super.sendEvent(event)
    }
    override func cancelOperation(_ sender: Any?) { escape() }
}

@main
final class Shelf: NSObject, NSApplicationDelegate, ObservableObject {
    static func main() {
        let app = NSApplication.shared
        let shelf = Shelf()
        app.delegate = shelf
        withExtendedLifetime(shelf) { app.run() }
    }
    #if RENDER_TEST
    let demo = true
    #else
    let demo = CommandLine.arguments.contains("--demo")
    #endif
    lazy var shortcut = Shortcut()
    var open = false
    var generation = 0
    @Published var inspecting: UUID?
    @Published var boardFilter = ""
    @Published var startHidden = false
    @Published var canPaste = false
    var boards: [String] { Set(library.clips.compactMap(\.board)).sorted() }
    var status: NSStatusItem!
    var panel: Panel!
    var revision = 0
    var target: NSRunningApplication?
    private var history: HistoryStore?
    @Published var storageProblem: String?
    @Published var library = Library() {
        didSet { if oldValue != library { persist() } }
    }
    @Published var layout = Placement(width: 1440, height: 900)
    @Published var query = ""
    @Published var tab = "History"
    @Published var selected: UUID?
    @Published var settings = false
    @Published var paused = true
    @Published var message = ""
    @Published var key = "V"
    @Published var hours = 24
    @Published var ignored = "com.apple.Passwords, com.1password.1password, com.bitwarden.desktop"
    var results: [Clip] {
        let list = tab == "Stack" ? library.queued : library.clips
        return list.filter { (tab != "Pinned" || ($0.pinned && (boardFilter.isEmpty || $0.board == boardFilter))) && $0.matches(query) }
    }
    var current: Clip? { results.first { $0.id == selected } ?? results.first }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard panel != nil, open, let screen = panel.screen ?? NSScreen.main else { return }
        layout = Placement(width: screen.visibleFrame.width, height: screen.visibleFrame.height)
        panel.setFrame(Placement.shelf(in: screen.visibleFrame), display: true)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName: "clipboard", accessibilityDescription: "Offline Clipboard")
        status.button?.target = self
        status.button?.action = #selector(toggle)
        panel = Panel(contentRect: NSRect(x: 0, y: 0, width: 950, height: 400),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hidesOnDeactivate = false
        panel.title = "Offline Clipboard"
        panel.escape = { [weak self] in self?.back() }
        panel.handle = { [weak self] event in self?.handle(event) ?? false }
        panel.contentView = NSHostingView(rootView: ShelfView(s: self))
        if demo {
            addSamples()
        } else {
            let defaults = UserDefaults.standard
            key = defaults.string(forKey: "shortcut") ?? key
            ignored = defaults.string(forKey: "ignored") ?? ignored
            paused = !defaults.bool(forKey: "capture")
            startHidden = defaults.bool(forKey: "startHidden")
            loadHistory()
            Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in self?.poll() }
        }
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.expire() }
        #if RENDER_TEST
        runRenderTest()
        #else
        if !startHidden || storageProblem != nil { show() }
        #endif
    }

    private func loadHistory() {
        guard !demo else { return }
        do {
            let store = try HistoryStore.local()
            hours = store.saved.hours
            library = store.saved.library
            history = store
            storageProblem = nil
            configure()
        } catch {
            paused = true
            storageProblem = "Can’t open history. Check Keychain access or quit other copies."
        }
    }

    func retryStorage() {
        if history == nil { loadHistory() } else { persist() }
    }

    func persist() {
        guard !demo, let history else { return }
        do {
            try history.save(Snapshot(library: library, hours: hours))
            storageProblem = nil
        } catch {
            paused = true
            UserDefaults.standard.set(false, forKey: "capture")
            storageProblem = "Changes unsaved. Capture paused. Retry before quitting."
        }
    }

    func expire() {
        library.prune(hours: hours)
        if let inspecting, !library.clips.contains(where: { $0.id == inspecting }) { self.inspecting = nil }
        if !boards.contains(boardFilter) { boardFilter = "" }
    }
    func configure() {
        guard !demo, history != nil else { return }
        let defaults = UserDefaults.standard
        defaults.set(startHidden, forKey: "startHidden")
        defaults.set(key, forKey: "shortcut")
        defaults.set(ignored, forKey: "ignored")
        persist()
        defaults.set(!paused, forKey: "capture")
        message = shortcut.register(key) ? "" : "Shortcut unavailable. Choose another in Settings."
        shortcut.action = { [weak self] in self?.toggle() }
        if !paused { revision = NSPasteboard.general.changeCount }
    }
    func poll() {
        guard !demo, !paused, storageProblem == nil, history != nil else { return }
        let board = NSPasteboard.general
        guard revision != board.changeCount else { return }
        revision = board.changeCount
        if board.accessBehavior == .alwaysDeny {
            paused = true
            configure()
            message = "Clipboard access denied"
            return
        }
        if let item = Clipboard.read(ignored: ignored, revision: revision) {
            expire()
            if storageProblem == nil { library.add(item) }
        }
    }
    @objc func toggle() { open ? hide() : show() }
    func back() {
        if inspecting != nil { inspecting = nil }
        else if settings { settings = false }
        else if !query.isEmpty { query = "" }
        else { hide() }
    }
    func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = Int(event.keyCode)
        if key == kVK_Escape { back(); return true }
        if flags == .command {
            if key == kVK_ANSI_W { hide(); return true }
            if key == kVK_ANSI_Q { NSApp.terminate(nil); return true }
            if key == kVK_ANSI_Comma { inspecting = nil; settings.toggle(); return true }
        }
        guard !settings, inspecting == nil else { return false }
        if flags == .command, key == kVK_ANSI_F {
            panel.makeFirstResponder(panel.initialFirstResponder)
            return true
        }
        let typing = panel.firstResponder is NSTextView
        if !typing, flags == .command, key == kVK_ANSI_C, let current {
            use(current, paste: false)
            return true
        }
        guard flags.isEmpty, let current else { return false }
        if key == kVK_Return { use(current, paste: canPaste); return true }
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
    func hide() {
        open = false
        generation += 1
        let token = generation
        let finish = {
            guard self.generation == token else { return }
            self.panel.orderOut(nil)
            self.query = ""
            self.settings = false
            self.inspecting = nil
            self.selected = nil
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            finish()
        } else {
            slide(to: Placement.hidden(panel.frame), showing: false, completion: finish)
        }
    }
    func slide(to frame: CGRect, showing: Bool, completion: @escaping () -> Void = {}) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = showing ? 0.24 : 0.15
            context.timingFunction = CAMediaTimingFunction(name: showing ? .easeOut : .easeIn)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = showing ? 1 : 0
        } completionHandler: { completion() }
    }
    func show() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        if !demo, storageProblem == nil {
            target = NSWorkspace.shared.frontmostApplication
            canPaste = CGPreflightPostEventAccess() && target != nil
        }
        expire()
        generation += 1
        open = true
        layout = Placement(width: screen.visibleFrame.width, height: screen.visibleFrame.height)
        let frame = Placement.shelf(in: screen.visibleFrame)
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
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
                self.slide(to: frame, showing: true)
            }
        }
    }
    func use(_ clip: Clip, paste: Bool, plain: Bool = false) {
        expire()
        guard let clip = library.clips.first(where: { $0.id == clip.id }) else { return }
        if demo {
            message = "Simulated • Clipboard unchanged"
            if tab == "Stack" { library.stack.removeAll { $0 == clip.id } }
            return
        }
        guard Clipboard.write(clip, plain: plain) else { message = "Copy failed"; return }
        revision = NSPasteboard.general.changeCount
        if tab == "Stack" { library.stack.removeAll { $0 == clip.id } }
        hide()
        guard paste, let target, CGPreflightPostEventAccess() else { return }
        let expected = revision
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            guard NSWorkspace.shared.frontmostApplication == target, !target.isTerminated,
                  NSPasteboard.general.changeCount == expected, !self.open, self.generation == token else { return }
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
                event?.flags = .maskCommand
                event?.postToPid(target.processIdentifier)
            }
        }
    }
}
