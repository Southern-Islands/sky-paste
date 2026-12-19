import SwiftUI
import CryptoKit

// Standalone fixture only. Never install Shelf as the application delegate.
#if FIXTURE_HEADLESS
#error("Never link the graphical driver into the headless checks")
#endif

@MainActor private final class FixturePanel: Panel {
    override func sendEvent(_ event: NSEvent) {}
    override func performKeyEquivalent(with event: NSEvent) -> Bool { true }
}

@main @MainActor enum ShelfGraphical {
    static func main() {
        guard CommandLine.arguments.count == 2 else { exit(64) }
        let mode = CommandLine.arguments[1]
        guard ["--fictional-only", "--fictional-extension", "--fictional-reopen"].contains(mode) else { exit(64) }
        let app = NSApplication.shared
        precondition(app.delegate == nil)
        setbuf(stdout, nil)
        DispatchQueue.global().asyncAfter(deadline: .now() + 45) { _exit(124) }
        Task { @MainActor in
            do {
                switch mode {
                case "--fictional-extension": try await extensionWarning()
                case "--fictional-reopen": try await checkReopen()
                default: try await checkAll()
                }
                exit(0)
            } catch {
                print("Fixture stopped:", error)
                exit(1)
            }
        }
        app.run()
    }

    private static func find<T: NSView>(_ root: NSView?, _ type: T.Type,
                                        matching: (T) -> Bool = { _ in true }) -> T? {
        guard let root else { return nil }
        if let view = root as? T, matching(view) { return view }
        for child in root.subviews {
            if let result = find(child, type, matching: matching) { return result }
        }
        return nil
    }

    private static func waitFor<T>(line: Int = #line, _ read: () -> T?) async throws -> T {
        for _ in 0..<150 {
            if let result = read() { return result }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw Failure.timeout(line)
    }
    enum Failure: Error { case missingControl, missedBoundary, timeout(Int) }

    private static func host(_ s: Shelf) -> Panel {
        precondition(s.demo && s.paused && NSApp.delegate == nil)
        let panel = FixturePanel(contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
                                 styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.ignoresMouseEvents = true
        panel.isRestorable = false
        s.panel = panel
        panel.contentView = NSHostingView(rootView: ShelfView(s: s))
        panel.orderFront(nil)
        s.open = true
        return panel
    }

    private static func checkReopen() async throws {
        let (directory, key, expected) = try await deletion()
        func read(at now: Date) throws -> Snapshot {
            let reopened = try HistoryStore(directory: directory, now: now) { create in
                precondition(!create)
                return key
            }
            precondition(reopened.unsavedPrune == nil)
            return reopened.saved
        }
        let cutoff = expected.library.clips[0].date + Double(expected.hours * 3600)
        let before = try read(at: cutoff - 1)
        precondition(before == expected)
        print("PASS encrypted reopen retained exact edit, pin, Stack and hours, deleted IDs absent")
        let due = try read(at: cutoff)
        let again = try read(at: cutoff + 1)
        precondition(due == Snapshot(library: Library(), hours: expected.hours) && again == due)
        print("PASS exact restart expiry and durable Stack cleanup")
    }

    private static func extensionWarning() async throws {
        let test = try ShelfFixture()
        let s = test.shelf
        let start = Date()
        let pin = Clip(text: "Due", source: "Fixture", date: start - 3595, board: "Pin")
        let fresh = Clip(text: "Keep", source: "Fixture", date: start)
        s.hours = 1
        s.library = Library(clips: [fresh, pin], stack: [pin.id, fresh.id])
        try await test.verifyDisk()
        s.settings = true
        let panel = host(s)
        defer { panel.orderOut(nil); panel.contentView = nil }
        _ = try await waitFor { s.fixtureSliderValue == 0 ? true : nil }
        // After a stale approval, also try a normally silent extension and cancel.
        for (hours, count, title) in [(Retention.unlimited, 0, "Apply"), (168, 1, "Cancel"),
                                      (Retention.unlimited, 1, "Apply and Expire")] {
            s.fixtureRetention.send(Double(Retention.index(of: hours)))
            let sheet = try await waitFor { panel.attachedSheet }
            let button = try await waitFor { find(sheet.contentView, NSButton.self) { $0.title == title } }
            let message = Retention.confirmation(hours, expiring: count)
            _ = try await waitFor { find(sheet.contentView, NSTextField.self) { $0.stringValue == message } }
            if count == 0 {
                guard Date() < start + 5 else { throw Failure.missedBoundary }
                while Date() < start + 5 { try await Task.sleep(for: .milliseconds(50)) }
            }
            button.performClick(nil)
            _ = try await waitFor { panel.attachedSheet == nil ? true : nil }
            if title != "Apply and Expire" {
                _ = try await waitFor { s.fixtureSliderValue == 0 ? true : nil }
                precondition(s.hours == 1 && s.library.clips == [fresh, pin] && s.library.stack == [pin.id, fresh.id])
            } else {
                precondition(s.hours == Retention.unlimited && s.library.clips == [fresh] && s.library.stack == [fresh.id])
            }
            try await test.verifyDisk()
        }
        print("PASS native extension alert, stale Apply rejected, one-week Cancel, reset and new destructive confirmation")
    }

    private static func deletion() async throws -> (URL, SymmetricKey, Snapshot) {
        let test = try ShelfFixture()
        let s = test.shelf
        test.seed(at: Date())
        var kept = s.library.clips[0]
        s.inspecting = kept.id
        guard let draft = s.inspectorDraft else { throw Failure.missingControl }
        draft.title = "Fictional name"
        draft.board = "Continuity board"
        draft.text = "Fictional revision"
        precondition(draft.save(to: s))
        kept.title = draft.title
        kept.board = draft.board
        kept.text = draft.text
        kept.source = "Unknown"
        s.query = "continuity board"
        precondition(s.results == [kept])
        s.query = ""
        var prompt = RetentionPrompt()
        prompt.select(Retention.index(of: 168), on: s)
        try await test.verifyDisk()
        let initial = s.library
        let panel = host(s)
        defer { panel.orderOut(nil); panel.contentView = nil }
        s.clickCard(initial.clips[1].id, flags: [])
        s.clickCard(initial.clips[2].id, flags: [.shift])
        let targets = Set(initial.clips.dropFirst().map(\.id))
        precondition(targets.count == 2 && s.selectedIDs == targets)
        for title in ["Cancel", "Delete"] {
            s.requestDeletion()
            let sheet = try await waitFor { panel.attachedSheet }
            _ = try await waitFor { find(sheet.contentView, NSTextField.self) { $0.stringValue == "Delete 2 clips?" } }
            precondition(!s.clickAwayState.dismisses)
            let button = try await waitFor { find(sheet.contentView, NSButton.self) { $0.title == title } }
            button.performClick(nil)
            _ = try await waitFor { panel.attachedSheet == nil && s.pendingDeletion == nil ? true : nil }
            if title == "Cancel" { precondition(s.library == initial && s.selectedIDs == targets) }
            try await test.verifyDisk()
        }
        let expected = Snapshot(library: Library(clips: [kept], stack: [kept.id]), hours: 168)
        precondition(test.writer.committed == expected && s.selectedIDs.isEmpty)
        print("PASS native two-clip deletion sheet, Cancel preserves selection, Delete cleans pins and Stack")
        // SwiftUI can retain the observed shelf after its panel is ordered out.
        // Detach the drained writer so normal teardown releases its exclusive lock.
        s.attachFixture(nil)
        return (test.directory, test.key, expected)
    }

    static func inspector(save: Bool) async throws {
        let test = try ShelfFixture()
        test.seed(at: Date())
        try await test.verifyDisk()
        let s = test.shelf
        let original = s.library.clips[0]
        s.inspecting = original.id
        let panel = host(s)
        defer { panel.orderOut(nil) }
        let editor = try await waitFor { find(panel.contentView, FixtureEditor.self) }
        guard let draft = s.inspectorDraft else { throw Failure.missingControl }
        precondition(panel.makeFirstResponder(editor) && editor.string == original.text)
        precondition(s.clickAwayState.dismisses)
        editor.insertText("Edited", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        // Deliberately no yield between native insertion and the outside-click handler.
        s.outsideClick()
        precondition(s.open && s.inspectorDraft === draft && draft.isDirty && draft.text == "Edited")
        precondition(s.library.clips[0] == original)
        if save { precondition(draft.save(to: s)) } else { s.back() }
        precondition(s.inspectorDraft == nil && s.library.clips[0].text == (save ? "Edited" : original.text))
        s.outsideClick()
        precondition(!s.open && !panel.isVisible)
        try await test.verifyDisk()
    }

    static func checkAll() async throws {
        for confirm in [false, true] {
            try await inspector(save: confirm)
            print("PASS native edit, immediate outside click, dismissal. Saved:", confirm)
            let test = try ShelfFixture()
            test.shelf.settings = true
            let panel = host(test.shelf)
            defer { panel.orderOut(nil) }
            let original = try await waitFor { test.shelf.fixtureSliderValue }
            precondition(original == Double(Retention.index(of: 24)))
            test.chooser(loseWriteAccess: false)
            print("PASS chooser cancel and writable completion")
            try await warning(test, panel, original, confirm: confirm)
        }
        let blocked = try ShelfFixture()
        blocked.shelf.settings = true
        let panel = host(blocked.shelf)
        defer { panel.orderOut(nil) }
        _ = try await waitFor { blocked.shelf.fixtureSliderValue }
        blocked.chooser(loseWriteAccess: true)
        print("PASS chooser read-only transition and entry guard")
    }

    private static func warning(_ test: ShelfFixture, _ panel: Panel,
                                _ original: Double, confirm: Bool) async throws {
        let s = test.shelf
        let start = Date()
        test.seed(at: start)
        try await test.verifyDisk()
        let initial = s.library
        s.fixtureRetention.send(0)
        let sheet = try await waitFor { panel.attachedSheet }
        precondition(s.fixtureSliderValue == 0)
        let title = confirm ? "Apply and Expire" : "Cancel"
        let button = try await waitFor { find(sheet.contentView, NSButton.self) { $0.title == title } }
        func shows(_ count: Int) -> Bool {
            let message = Retention.confirmation(1, expiring: count)
            return find(sheet.contentView, NSTextField.self) { $0.stringValue == message } != nil
        }
        guard shows(1), Date() < start + 5 else { throw Failure.missedBoundary }
        while Date() < start + 5 { try await Task.sleep(for: .milliseconds(50)) }
        precondition(panel.attachedSheet === sheet && s.hours == 24 && s.library == initial)
        precondition(initial.expiringCount(hours: 1) == 2)
        precondition(shows(1))
        button.performClick(nil)
        _ = try await waitFor { panel.attachedSheet == nil ? true : nil }
        _ = try await waitFor { s.fixtureSliderValue == original ? true : nil }
        print("PASS slider reset after", confirm ? "changed-count Apply" : "Cancel")
        precondition(s.hours == 24 && s.library == initial)
        try await test.verifyDisk()
        if confirm {
            // A changed count requires a fresh choice and explicit confirmation.
            s.fixtureRetention.send(0)
            let updated = try await waitFor { panel.attachedSheet }
            let apply = try await waitFor { find(updated.contentView, NSButton.self) { $0.title == title } }
            let message = Retention.confirmation(1, expiring: 2)
            precondition(find(updated.contentView, NSTextField.self) { $0.stringValue == message } != nil)
            apply.performClick(nil)
            _ = try await waitFor { panel.attachedSheet == nil && s.hours == 1 ? true : nil }
            _ = try await waitFor { s.library.clips.count == 1 ? true : nil }
            precondition(s.fixtureSliderValue == 0)
            precondition(s.library.clips == [initial.clips[0]] && s.library.stack == [initial.clips[0].id])
        } else {
            precondition(s.library == initial)
        }
        try await test.verifyDisk()
        print("PASS boundary warning, reconfirmed:", confirm)
    }
}
