import SwiftUI
import CryptoKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

struct MockPasteboard {
    var lastItem: NSPasteboardItem?
    var writes = 0
    var pasteRequests = 0

    var refuse = false
    var attempts = 0
    mutating func write(_ clip: Clip, plain: Bool, paste: Bool) -> Bool {
        attempts += 1
        if refuse { return false }
        lastItem = Clipboard.output(clip, plain: plain)
        writes += 1
        if paste { pasteRequests += 1 }
        return true
    }
}

// Substitute only the two window-server flags. No window is brought forward.
final class TestPanel: Panel {
    var simulatedVisible = true
    var simulatedKey = true
    override var keyboardState: (visible: Bool, key: Bool) { (simulatedVisible, simulatedKey) }
}

@main enum ShelfChecks {
    @MainActor static func main() async throws {
        #if PASTE_CHECKS
        try await PasteChecks.run()
        #else
        if CommandLine.arguments.contains("--search-only") {
            checkSearchSelectAll()
            return
        }
        if CommandLine.arguments.contains("--arrows-only") {
            checkHorizontalArrows()
            return
        }
        if !CommandLine.arguments.contains("--drag-only") {
            let focused = CommandLine.arguments.contains("--corrections-only")
            if !focused { checkReturn() }
            if CommandLine.arguments.contains("--return-only") { return }
            try checkExclusionTransitions()
            checkInspectorDrafts()
            checkDraftExpiry()
            checkInspectorExport()
            if focused { checkReadOnly(); return }
            try checkStackRecovery()
            try await checkAsyncStack()
            try await checkExpiredRetry()
            try await checkInterruptedReview()
            checkReadOnly()
            checkEditCommands()
            try checkLockFailures()
            checkClickAway()
            if CommandLine.arguments.contains("--stack-only") { return }
            checkHorizontalArrows()
            checkBoardMenu()
            checkModifierUpdates()
            checkShelf()
        }
        try await checkDrags()
        checkTabDrops()
        checkCapacity()
        #endif
    }

    @MainActor static func checkExclusionTransitions() throws {
        let prefs = MemoryPreferences()
        let choice = CapturePreference(store: prefs, trial: false)
        choice.userChose(capture: true)
        let original = "org.fixture.first"
        prefs.set(original, forKey: "ignored")
        let shelf = Shelf()
        precondition(shelf.demo && NSApp == nil && !shelf.canEditExclusions)
        shelf.loadExclusions(from: prefs)
        shelf.setExclusions("")
        precondition(!shelf.canEditExclusions && shelf.ignored == original)
        shelf.enterReadOnlyFixture(.disk)
        choice.safetyPause(.storage)
        let proposed = ExcludedApps.adding("org.fixture.second", to: original)
        for change in [proposed, ExcludedApps.removing(original, from: original), "org.fixture.raw"] {
            shelf.setExclusions(change)
            precondition(!shelf.canEditExclusions && shelf.ignored == original && prefs.string(forKey: "ignored") == original)
        }
        shelf.retryStorage() // Demo skips the live reopen. There is still no writer.
        shelf.setExclusions(proposed)
        precondition(shelf.readOnly == nil && !shelf.canEditExclusions && shelf.ignored == original)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("exclusions-" + UUID().uuidString)
        let store = try HistoryStore(directory: dir) { _ in SymmetricKey(size: .bits256) }
        let writer = HistoryWriter(store)
        shelf.attachFixture(writer)
        precondition(shelf.canEditExclusions)
        shelf.setExclusions(proposed)
        precondition(shelf.ignored == proposed && prefs.string(forKey: "ignored") == proposed)
        shelf.enterReadOnlyFixture(.disk)
        shelf.setExclusions(original) // A late editor callback, even with a writer attached.
        let reopened = Shelf()
        reopened.loadExclusions(from: prefs)
        precondition(!shelf.canEditExclusions && shelf.ignored == proposed && reopened.ignored == proposed)
        precondition(choice.startsPaused && choice.hold == .storage && choice.choice && NSApp == nil)
        checkExclusionAdditions(writer)
        print("PASS exclusions through read-only, retry, writable edit and simulated relaunch")
    }

    @MainActor static func checkExclusionAdditions(_ writer: HistoryWriter) {
        let prefs = MemoryPreferences()
        let original = "org.fixture.Hidden, legacy:token, com.apple.Passwords"
        prefs.set(original, forKey: "ignored")
        let shelf = Shelf()
        shelf.loadExclusions(from: prefs)
        shelf.attachFixture(writer)
        shelf.open = true
        shelf.settings = true
        shelf.addExclusions(["org.fixture.hidden", "COM.APPLE.PASSWORDS"])
        shelf.addExclusions(["valid", "not valid"])
        precondition(shelf.ignored == original && shelf.exclusionAdditions.isEmpty)

        // Re-adding a baseline rule or a missing default never grants Undo.
        shelf.setExclusions(ExcludedApps.removing("org.fixture.Hidden", from: shelf.ignored))
        shelf.addExclusions(["ORG.FIXTURE.HIDDEN", "COM.BITWARDEN.DESKTOP", "com.1password.1password"])
        let baseline = shelf.ignored
        precondition(baseline == "legacy:token, com.apple.Passwords, ORG.FIXTURE.HIDDEN, COM.BITWARDEN.DESKTOP, com.1password.1password")
        precondition(shelf.exclusionAdditions.isEmpty)

        shelf.addExclusions(["one_helper", "ONE_HELPER", "two"])
        let added = shelf.exclusionAdditions
        precondition(added.map(\.identifier) == ["one_helper", "two"])
        shelf.addExclusions(["Two"])
        precondition(shelf.exclusionAdditions == added)
        shelf.addExclusions(["three"])
        shelf.attachFixture(nil)
        shelf.undoExclusionAdd(added[0])
        precondition(shelf.ignored == baseline + ", one_helper, two, three")
        precondition(prefs.string(forKey: "ignored") == shelf.ignored)
        shelf.attachFixture(writer)
        shelf.undoExclusionAdd(added[0])
        precondition(shelf.ignored == baseline + ", two, three")
        precondition(shelf.exclusionAdditions.map(\.identifier) == ["two", "three"])

        // A stale button cannot undo a later addition of the same logical ID.
        shelf.setExclusions(ExcludedApps.removing("TWO", from: shelf.ignored))
        shelf.addExclusions(["two"])
        shelf.undoExclusionAdd(added[1])
        precondition(shelf.ignored == baseline + ", three, two")
        let pending = shelf.exclusionAdditions
        precondition(pending.map(\.identifier) == ["three", "two"])
        shelf.undoExclusionAdd(pending[1])
        shelf.settings = false
        shelf.settings = true
        shelf.undoExclusionAdd(pending[0])
        shelf.addExclusions(["THREE"])
        precondition(shelf.ignored == baseline + ", three" && shelf.exclusionAdditions.isEmpty)

        shelf.addExclusions(["four"])
        guard let fourth = shelf.exclusionAdditions.first else { preconditionFailure() }
        shelf.open = false
        shelf.open = true
        shelf.undoExclusionAdd(fourth)
        precondition(shelf.exclusionAdditions.isEmpty && shelf.ignored == baseline + ", three, four")
        // An absent original rule stays protected across the interruption too.
        shelf.setExclusions(ExcludedApps.removing("three", from: shelf.ignored))
        shelf.addExclusions(["five"])
        guard let fifth = shelf.exclusionAdditions.first else { preconditionFailure() }
        let saved = shelf.ignored
        shelf.storageProblem = "Fixture unavailable"
        shelf.undoExclusionAdd(fifth)
        shelf.addExclusions(["blocked"])
        shelf.storageProblem = nil
        shelf.undoExclusionAdd(fifth)
        precondition(shelf.canEditExclusions && shelf.exclusionAdditions.isEmpty && shelf.ignored == saved)
        shelf.setExclusions(ExcludedApps.removing("FIVE", from: shelf.ignored))
        precondition(shelf.ignored == baseline + ", four")
        shelf.addExclusions(["THREE", "Five"])
        precondition(shelf.ignored == baseline + ", four, THREE, Five" && shelf.exclusionAdditions.isEmpty)

        let restored = shelf.ignored
        shelf.addExclusions(["six"])
        guard let sixth = shelf.exclusionAdditions.first else { preconditionFailure() }
        shelf.enterReadOnlyFixture(.disk)
        shelf.undoExclusionAdd(sixth)
        shelf.addExclusions(["blocked"])
        precondition(shelf.exclusionAdditions.isEmpty && shelf.ignored == restored + ", six")
        shelf.retryStorage() // Demo keeps the injected writer and skips live history.
        shelf.undoExclusionAdd(sixth)
        precondition(shelf.canEditExclusions && shelf.ignored == restored + ", six")
        shelf.setExclusions(ExcludedApps.removing("six", from: shelf.ignored))
        precondition(shelf.ignored == restored)
        shelf.addExclusions(["SIX", "seven"])
        precondition(shelf.ignored == restored + ", SIX, seven")
        precondition(shelf.exclusionAdditions.map(\.identifier) == ["seven"])
        precondition(prefs.string(forKey: "ignored") == shelf.ignored && NSApp == nil)
    }

    @MainActor static func checkInspectorDrafts() {
        let shelf = Shelf()
        precondition(shelf.demo && NSApp == nil)
        let clip = Clip(text: "Fictional note", source: "Fixture", board: "Original")
        shelf.library = Library(clips: [clip])
        shelf.openFixture(.noDestination)
        var dismissed = 0
        shelf.testDismiss = { dismissed += 1; $0() }
        for field in [\InspectorDraft.title, \InspectorDraft.text, \InspectorDraft.board] {
            shelf.inspecting = clip.id
            guard let draft = shelf.inspectorDraft else { fatalError("Missing draft") }
            let initial = draft[keyPath: field]
            draft[keyPath: field] = "Changed"
            shelf.outsideClick()
            precondition(shelf.open && dismissed == 0 && shelf.inspectorDraft === draft && draft[keyPath: field] == "Changed")
            draft[keyPath: field] = initial
            precondition(shelf.clickAwayState.dismisses)
            draft[keyPath: field] = "Discard"
            shelf.back() // Also VoiceOver escape.
            precondition(shelf.inspectorDraft == nil && shelf.library.clips == [clip])
        }
        shelf.inspecting = clip.id
        guard let draft = shelf.inspectorDraft else { fatalError("Missing draft") }
        draft.text = ""
        precondition(!draft.save(to: shelf))
        shelf.outsideClick()
        shelf.hide()
        precondition(shelf.open && dismissed == 0 && shelf.inspectorDraft === draft)
        draft.text = "Edited"
        draft.title = "Name"
        draft.board = " Board "
        precondition(draft.save(to: shelf) && shelf.inspectorDraft == nil)
        let saved = shelf.library.clips[0]
        precondition(saved.text == "Edited" && saved.title == "Name" && saved.board == "Board")
        shelf.inspecting = clip.id
        shelf.outsideClick()
        precondition(!shelf.open && dismissed == 1 && NSApp == nil)
        print("PASS Inspector click-away, revert, escape, failed and successful save, clean dismissal")
    }

    @MainActor static func checkDraftExpiry() {
        let shelf = Shelf()
        precondition(shelf.demo && NSApp == nil)
        let old = Clip(text: "Original", source: "Fixture", date: Date() - 7200, board: "Pin")
        shelf.hours = 1
        shelf.library = Library(clips: [old], stack: [old.id])
        shelf.inspecting = old.id
        guard let draft = shelf.inspectorDraft else { fatalError("Missing draft") }
        draft.title = "Unsaved name"
        // Save before the timer fires must refuse the already due clip.
        precondition(!draft.save(to: shelf) && shelf.draftExpired && shelf.inspectorDraft == nil)
        precondition(shelf.library.clips.isEmpty && shelf.library.stack.isEmpty && shelf.boards.isEmpty)
        precondition(draft.title.isEmpty && draft.board.isEmpty && draft.text.isEmpty)
        shelf.openFixture(.noDestination)
        shelf.hide()
        precondition(!shelf.open && shelf.draftExpired)
        shelf.dismissDraftNotice()
        shelf.library = Library(clips: [old])
        shelf.inspecting = old.id
        shelf.expire()
        precondition(shelf.inspectorDraft == nil && !shelf.draftExpired)

        // A refreshed clip keeps its ID but has a newer retention deadline.
        var fresh = old
        fresh.date = Date()
        shelf.library = Library(clips: [fresh])
        shelf.inspecting = fresh.id
        guard let refreshed = shelf.inspectorDraft else { fatalError("Missing draft") }
        refreshed.board = "New board"
        fresh.date += 60
        shelf.library.add(fresh)
        shelf.expire(now: fresh.date + 3540)
        precondition(shelf.inspectorDraft === refreshed && !shelf.draftExpired)
        shelf.expire(now: fresh.date + 3600)
        precondition(shelf.inspectorDraft == nil && shelf.draftExpired && refreshed.board.isEmpty)
    }

    @MainActor static func checkInspectorExport() {
        let shelf = Shelf()
        let clip = Clip(text: "Fixture", source: "Test")
        shelf.open = true
        shelf.hours = 1
        shelf.library = Library(clips: [clip])
        shelf.inspecting = clip.id
        guard let draft = shelf.inspectorDraft else { fatalError("Missing draft") }
        draft.text = "Unsaved"
        precondition(draft.permitsExport(from: shelf, cutting: true, now: clip.date + 3599))
        shelf.storageProblem = "Unavailable"
        precondition(!draft.permitsExport(from: shelf, cutting: false) && draft.text == "Unsaved")
        shelf.storageProblem = nil
        precondition(!draft.permitsExport(from: shelf, cutting: true, now: clip.date + 3600))
        precondition(shelf.draftExpired && shelf.inspectorDraft == nil && shelf.library.clips.isEmpty)
        shelf.library = Library(clips: [clip])
        shelf.enterReadOnlyFixture(.disk)
        shelf.inspecting = clip.id
        guard let preview = shelf.inspectorDraft else { fatalError("Missing preview") }
        precondition(!draft.permitsExport(from: shelf, cutting: false))
        precondition(preview.permitsExport(from: shelf, cutting: false))
        precondition(!preview.permitsExport(from: shelf, cutting: true) && preview.text == clip.text)
        precondition(!preview.permitsExport(from: shelf, cutting: false, now: clip.date + 3600))
    }

    // Demo shelf, mock destination. No window, preferences or pasteboard.
    @MainActor static func checkReadOnly() {
        let shelf = Shelf()
        precondition(shelf.demo && shelf.testDestination == nil && NSApp == nil)
        let fresh = Clip(text: "Synthetic fresh", source: "Test")
        let old = Clip(text: "Synthetic old", source: "Test", date: Date().addingTimeInterval(-7200), board: "Test")
        shelf.hours = 1
        shelf.library = Library(clips: [fresh, old], stack: [old.id, fresh.id])
        shelf.enterReadOnlyFixture(.disk)
        precondition(shelf.readOnly != nil && shelf.paused && !shelf.canDelete)
        let before = shelf.library
        // Edits, pins, Stack changes, arrivals, retention and clearing are refused.
        precondition(!shelf.canEditBoard("Test"))
        shelf.library.setColor(.purple, for: "Test")
        precondition(shelf.library == before)
        shelf.library.clips[0].board = "Pinned"
        shelf.library.toggleStack(fresh.id)
        shelf.library.delete(fresh.id)
        shelf.library = Library()
        shelf.hours = 720
        shelf.setCapture(true)
        precondition(shelf.library == before && shelf.hours == 1 && shelf.paused, "Read-only state changed")
        precondition(shelf.dropStatus(for: [fresh.id], into: .stack) == .unavailable)
        // Expiry still applies, to the clip and its Stack entry.
        shelf.expire()
        precondition(shelf.library.boardColors.isEmpty)
        precondition(shelf.library.clips == [fresh] && shelf.library.stack == [fresh.id], "Expiry not applied")
        shelf.admit(Clip(text: "Synthetic arrival", source: "Test"))
        precondition(shelf.library.clips == [fresh], "Read-only history admitted a clip")
        // Stack reuse would dequeue, so it is refused without touching the board.
        shelf.open = true
        shelf.tab = "Stack"
        shelf.use(fresh, paste: false)
        precondition(!shelf.preparingCopy && shelf.mockBoard.attempts == 0 && shelf.library.stack == [fresh.id])
        // A plain copy from History changes nothing in history.
        shelf.tab = "History"
        shelf.use(fresh, paste: false)
        precondition(shelf.mockBoard.writes == 1 && shelf.library.clips == [fresh] && shelf.library.stack == [fresh.id])
        precondition(shelf.mockBoard.lastItem?.string(forType: .string) == fresh.text)
        print("PASS read-only history: no edits, Stack, capture or retention changes; expiry and copy still work")
    }

    // Static checks only. Live AppKit routing would need a window and the real pasteboard.
    final class MemoryPreferences: PreferenceStore {
        var values = [String: Any]()
        func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
        func string(forKey key: String) -> String? { values[key] as? String }
        func set(_ value: Any?, forKey key: String) { values[key] = value }
        func removeObject(forKey key: String) { values.removeValue(forKey: key) }
    }

    // Fictional history folders under this run's TMPDIR, a test key and in-memory
    // preferences. Never the real history folder, Keychain item or defaults.
    static func checkLockFailures() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("locks-\(UUID().uuidString)")
        let real = try HistoryStore.localDirectory(create: false).standardizedFileURL.path
        precondition(!root.standardizedFileURL.path.hasPrefix(real), "Fixture must not use real history")
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let key = SymmetricKey(data: Data(repeating: 0x3c, count: 32))
        let noKey: (Bool) throws -> SymmetricKey = { _ in fatalError("Key requested after a lock failure") }

        // A later launch from the same saved state: the user had chosen to capture.
        func relaunch(after error: Error, opened: Bool = false) -> (normal: Bool, trial: Bool, hold: SafetyPause?) {
            let prefs = MemoryPreferences()
            CapturePreference(store: prefs, trial: false).userChose(capture: true)
            if Shelf.holdsCapture(after: error, opened: opened) {
                CapturePreference(store: prefs, trial: false).safetyPause(.storage)
            }
            let normal = CapturePreference(store: prefs, trial: false)
            let trial = CapturePreference(store: prefs, trial: true)
            let result = (normal.startsPaused, trial.startsPaused, normal.hold)
            if normal.hold != nil {
                // The trial cannot acknowledge the hold. Only an explicit Start can.
                trial.userChose(capture: true)
                precondition(normal.hold == .storage && normal.startsPaused, "Trial cleared a hold")
                normal.userChose(capture: true)
                precondition(normal.hold == nil && !normal.startsPaused && normal.choice, "Explicit Start")
            }
            return result
        }

        // Genuine contention: another opener holds the lock.
        let busyDir = root.appendingPathComponent("contention")
        let holder = try HistoryStore(directory: busyDir) { _ in key }
        do {
            _ = try HistoryStore(directory: busyDir, keyProvider: noKey)
            fatalError("Second opener acquired a held lock")
        } catch HistoryError.busy {
            let next = relaunch(after: HistoryError.busy)
            precondition(!next.normal && next.trial && next.hold == nil, "Contention leaves no lasting hold")
        }
        withExtendedLifetime(holder) {}
        // Busy after the history opened (a save in progress) still holds.
        precondition(relaunch(after: HistoryError.busy, opened: true).hold == .storage)
        precondition(HistoryStore.lockOpenError(EWOULDBLOCK) == .busy && HistoryStore.lockOpenError(EAGAIN) == .busy)

        // Non-contention: the lock file cannot be opened at all.
        let cases: [(String, (URL) throws -> Void)] = [
            ("directory", { try fm.createDirectory(at: $0, withIntermediateDirectories: false) }),
            ("no access", { precondition(fm.createFile(atPath: $0.path, contents: nil, attributes: [.posixPermissions: 0])) }),
            ("symlink", { try fm.createSymbolicLink(atPath: $0.path, withDestinationPath: "Elsewhere.lock") }),
        ]
        for (name, makeLock) in cases {
            let dir = root.appendingPathComponent(name.replacingOccurrences(of: " ", with: "-"))
            try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let lock = dir.appendingPathComponent(".lock")
            try makeLock(lock)
            let before = try fm.contentsOfDirectory(atPath: dir.path).sorted()
            do {
                _ = try HistoryStore(directory: dir, keyProvider: noKey)
                fatalError("Opened with an unusable lock: \(name)")
            } catch HistoryError.unavailable {
                let next = relaunch(after: HistoryError.unavailable)
                precondition(next.normal && next.trial && next.hold == .storage, "Open failure holds capture: \(name)")
            } catch {
                fatalError("Lock failure misclassified (\(name)): \(error)")
            }
            let after = try fm.contentsOfDirectory(atPath: dir.path).sorted()
            precondition(before == after && !fm.fileExists(atPath: dir.appendingPathComponent("Elsewhere.lock").path),
                         "Nothing created or removed: \(name)")
        }
        for code in [EACCES, EISDIR, ELOOP, EROFS, ENOSPC, EINTR] {
            precondition(HistoryStore.lockOpenError(code) == .unavailable)
        }
        print("PASS lock contention pauses only this session; other lock failures hold capture across launches")
    }

    // Demo shelf without a panel. Dismissal goes through hide() and its test hook.
    @MainActor static func checkClickAway() {
        let shelf = Shelf()
        precondition(shelf.demo && NSApp == nil)
        var dismissed = 0
        shelf.testDismiss = { dismissed += 1; $0() }
        shelf.library = Library(clips: [Clip(text: "Synthetic", source: "Test")])
        shelf.outsideClick()
        precondition(dismissed == 0, "A closed shelf is not dismissed again")
        shelf.openFixture(.noDestination)
        let generation = shelf.generation
        precondition(shelf.clickAwayState.dismisses)
        shelf.outsideClick()
        precondition(dismissed == 1 && !shelf.open && shelf.generation > generation, "Outside click hides through hide()")
        // Interactions that belong to the shelf keep it open.
        shelf.openFixture(.noDestination)
        shelf.draggingCard = shelf.library.clips[0].id
        shelf.outsideClick()
        precondition(dismissed == 1 && shelf.open, "A card drag keeps the shelf")
        shelf.draggingCard = nil
        shelf.copyFailure = .changed
        shelf.outsideClick()
        precondition(dismissed == 1 && shelf.open, "An alert keeps the shelf")
        shelf.copyFailure = nil
        let blocked: [ClickAwayState] = [
            ClickAwayState(open: true, deleting: true), ClickAwayState(open: true, sheet: true),
            ClickAwayState(open: true, modal: true), ClickAwayState(open: true, choosingApps: true),
            ClickAwayState(open: true, requestingAccess: true), ClickAwayState(open: true, reviewWriting: true),
            ClickAwayState(open: true, copying: true),
            ClickAwayState(open: false)
        ]
        precondition(blocked.allSatisfy { !$0.dismisses } && ClickAwayState(open: true).dismisses)
        // Settings and recording close with the shelf. Escape is unchanged.
        shelf.settings = true
        shelf.recordingShortcut = true
        shelf.outsideClick()
        precondition(dismissed == 2 && !shelf.open && !shelf.recordingShortcut, "Recording ends on dismissal")

        // Recording takes keys first. Escape cancels. Demo never registers anything.
        shelf.openFixture(.noDestination)
        shelf.settings = true
        func key(_ code: Int, _ flags: NSEvent.ModifierFlags, _ text: String) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                             context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false,
                             keyCode: UInt16(code))!
        }
        shelf.recordingShortcut = true
        shelf.recordShortcut(key(kVK_ANSI_W, .command, "w"))
        precondition(shelf.recordingShortcut && shelf.open && shelf.shortcutProblem != nil, "⌘W is rejected while recording")
        shelf.recordShortcut(key(kVK_Escape, [], "\u{1b}"))
        precondition(!shelf.recordingShortcut && shelf.shortcutProblem == nil && shelf.open && shelf.settings, "Escape cancels")
        shelf.recordingShortcut = true
        shelf.recordShortcut(key(kVK_ANSI_K, [.control, .option], "k"))
        precondition(!shelf.recordingShortcut && shelf.hotKey == .standard, "Demo records nothing")
        shelf.recordingShortcut = true
        shelf.settings = false
        precondition(!shelf.recordingShortcut, "Leaving Settings cancels recording")
        print("PASS outside click dismisses only when nothing is in progress; recording keys and cancel")
    }

    @MainActor static func checkEditCommands() {
        let menu = Shelf.editMenu()
        let items = menu.items.filter { !$0.isSeparatorItem }
        let expected: [(String, String)] = [("undo:", "z"), ("redo:", "Z"), ("cut:", "x"), ("copy:", "c"),
                                            ("paste:", "v"), ("selectAll:", "a")]
        precondition(items.count == expected.count)
        for (item, (action, key)) in zip(items, expected) {
            precondition(item.action.map(NSStringFromSelector) == action && item.keyEquivalent == key &&
                         item.keyEquivalentModifierMask == .command && item.target == nil, "Edit item \(action)")
        }
        // Shelf shortcuts are claimed ahead of the menu, matched like Shelf.handle.
        for code in [kVK_ANSI_C, kVK_ANSI_1, kVK_Delete, kVK_ForwardDelete] {
            precondition(Panel.claimsKeyEquivalent(command: true, find: false, keyCode: code, characters: "?"))
        }
        precondition(Panel.claimsKeyEquivalent(command: true, find: false, keyCode: kVK_ANSI_A, characters: "a"))
        precondition(Panel.claimsKeyEquivalent(command: true, find: true, keyCode: kVK_ANSI_F, characters: "f"))
        for (code, text) in [(kVK_ANSI_X, "x"), (kVK_ANSI_V, "v"), (kVK_ANSI_Z, "z")] {
            precondition(!Panel.claimsKeyEquivalent(command: true, find: false, keyCode: code, characters: text))
        }
        precondition(!Panel.claimsKeyEquivalent(command: false, find: false, keyCode: kVK_ANSI_C, characters: "c"))
        print("PASS Edit menu commands target the responder chain; shelf claims its shortcuts first")
    }

    @MainActor static func checkReturn() {
        for canPaste in [true, false] {
            let shelf = Shelf()
            precondition(shelf.demo && shelf.panel == nil && shelf.testDestination == nil)
            let clip = Clip(text: "Synthetic Return", source: "Test")
            shelf.library.clips = [clip]
            shelf.selected = clip.id
            shelf.open = true
            shelf.canPaste = canPaste

            let handled = shelf.handleReturn()
            precondition(handled && shelf.mockBoard.writes == 1)
            precondition(shelf.mockBoard.lastItem?.string(forType: .string) == clip.text)
            let requests = shelf.mockBoard.pasteRequests
            guard requests == (canPaste ? 1 : 0) else {
                print("FAIL Return canPaste=\(canPaste) pasteRequests=\(requests)")
                exit(1)
            }
            print("PASS Return canPaste=\(canPaste) pasteRequests=\(requests)")
        }
    }

    @MainActor static func checkCapacity() {
        let limited = Shelf()
        precondition(limited.demo)
        limited.paused = false
        for i in 0..<100 { limited.admit(Clip(text:"Test \(i)",source:"Test")) }
        let before = limited.library
        limited.admit(Clip(text:"Another",source:"Test"), available: 0)
        precondition(limited.paused && limited.capacityNotice != nil && limited.library == before)
        limited.library.clips[0].date = Date().addingTimeInterval(-3601)
        limited.library.clips[0].board = "Test"
        precondition(limited.library.expiringCount(hours:1) == 1)
        limited.hours = 1
        limited.expire()
        precondition(limited.library.clips.count == 99)
        limited.paused = false
        limited.admit(Clip(text:"Another",source:"Test"))
        precondition(limited.library.clips.count == 100 && !limited.paused)
        limited.admit(Clip(text:"More",source:"Test"))
        precondition(limited.library.clips.count == 101 && limited.capacityNotice == nil)
        let dirty = Snapshot(library: before, hours: 24)
        precondition(limited.terminationReply(saved: dirty, busy: true) { fatalError() } == .terminateLater)
        precondition(limited.terminationReply(saved: dirty) { false } == .terminateCancel)
        precondition(limited.terminationReply(saved: dirty) { true } == .terminateNow)
        print("Passed capacity notices, pause, expiry, resume and quit decisions")
    }



    // Run the actual Shelf.use path with no window, event posting or live pasteboard.
    @MainActor static func checkStackRecovery() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let key = SymmetricKey(data: Data(repeating: 0xca, count: 32))
        let a = Clip(text: "A", source: "Test", board: "Synthetic")
        let b = Clip(text: "B", source: "Test")
        let c = Clip(text: "C", source: "Test")
        let first = Snapshot(library: Library(clips: [a,b,c], stack: [b.id,a.id,c.id]), hours: 24)
        var consumed = first
        consumed.library.stack.remove(at: 1)
        for scenario in ["save failure", "success", "copy failure", "rollback failure", "stale", "history"] {
            let dir = root.appendingPathComponent(scenario)
            let parked = root.appendingPathComponent("parked")
            let shelf = Shelf()
            precondition(shelf.demo)
            shelf.open = true
            shelf.tab = scenario == "history" ? "History" : "Stack"
            shelf.library = first.library
            shelf.paused = false
            shelf.mockBoard.refuse = scenario == "copy failure" || scenario == "rollback failure"
            var saves = 0
            do {
                let store = try HistoryStore(directory: dir) { _ in key }
                try store.save(first)
                shelf.testStackSave = { [unowned shelf] state in
                    saves += 1
                    precondition(shelf.library == first.library)
                    if saves == 1 {
                        precondition(state == consumed && shelf.mockBoard.attempts == 0)
                    } else {
                        precondition(saves == 2 && state == first && shelf.mockBoard.attempts == 1)
                        if scenario == "rollback failure" { throw HistoryError.unavailable }
                    }
                    try store.save(state)
                }
                if scenario == "save failure" { try fm.moveItem(at: dir, to: parked) }
                if scenario == "stale" { shelf.library = consumed.library }
                shelf.use(a, paste: true)
                switch scenario {
                case "save failure":
                    precondition(saves == 1 && shelf.paused && shelf.storageProblem != nil)
                    precondition(shelf.mockBoard.attempts == 0 && shelf.mockBoard.pasteRequests == 0)
                    precondition(shelf.library == first.library && store.saved == first)
                    try fm.moveItem(at: parked, to: dir)
                    try store.save(first)
                case "success":
                    precondition(saves == 1 && shelf.library == consumed.library && store.saved == consumed)
                    precondition(shelf.mockBoard.writes == 1 && shelf.mockBoard.pasteRequests == 1)
                    shelf.use(a, paste: false)
                    precondition(shelf.mockBoard.attempts == 1)
                case "copy failure", "rollback failure":
                    precondition(saves == 2 && shelf.library == first.library && shelf.mockBoard.writes == 0)
                    precondition(shelf.mockBoard.attempts == 1 && shelf.mockBoard.pasteRequests == 0)
                    if scenario == "rollback failure" {
                        precondition(shelf.paused && shelf.storageProblem != nil && store.saved == consumed)
                        precondition(shelf.terminationReply(saved: store.saved) { false } == .terminateCancel)
                        try store.save(Snapshot(library: shelf.library, hours: shelf.hours))
                    } else { precondition(shelf.storageProblem == nil && store.saved == first) }
                case "stale":
                    precondition(saves == 0 && shelf.mockBoard.attempts == 0)
                default:
                    precondition(saves == 0 && shelf.mockBoard.writes == 1 && shelf.library == first.library)
                }
                shelf.testStackSave = nil
            }
            let reopened = try HistoryStore(directory: dir) { _ in key }
            precondition(reopened.saved == (scenario == "success" ? consumed : first))
            print("Passed Stack recovery and reopen", scenario)
        }
    }

    // Exercise the real serial writer, including edits between dequeue and publish.
    @MainActor static func checkAsyncStack() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let key = SymmetricKey(data: Data(repeating: 0x51, count: 32))
        for scenario in ["success", "conflict", "arrival", "busy", "refused", "rollback", "retry", "expiry during retry"] {
            let dir = root.appendingPathComponent(scenario)
            let rollback = scenario == "rollback" || scenario == "expiry during retry"
            let a = Clip(text: "Fiction A", source: "Test", date: Date() - 3600, board: "Travel")
            let b = Clip(text: "Fiction B", source: "Test")
            let original = Library(clips: [a,b], stack: [a.id,b.id])
            var expected = original
            var checks = 0
            do {
                let store = try HistoryStore(directory: dir, space: { _ in
                    checks += 1
                    if scenario == "retry" && checks == 2 || rollback && checks == 3 { return 0 }
                    return 1 << 20
                }) { _ in key }
                try store.save(Snapshot(library: original, hours: 24))
                let writer = HistoryWriter(store)
                let shelf = Shelf()
                precondition(shelf.demo && NSApp == nil)
                shelf.open = true
                shelf.tab = "Stack"
                shelf.library = original
                shelf.attachFixture(writer)
                shelf.paused = false
                shelf.mockBoard.refuse = scenario == "refused" || rollback
                func drain() async throws {
                    for _ in 0..<3000 {
                        if !writer.saving && !shelf.preparingCopy { return }
                        try await Task.sleep(nanoseconds: 1_000_000)
                    }
                    preconditionFailure("Writer did not drain")
                }
                if scenario == "busy" {
                    expected.clips[0].title = "Edited"
                    shelf.library = expected
                    precondition(writer.saving)
                }
                shelf.use(a,paste:true)
                precondition(shelf.mockBoard.attempts == 0)
                if scenario == "conflict" { shelf.tab = "History" }
                if scenario == "arrival" {
                    let incoming = Clip(text:"Fiction C",source:"Test")
                    expected.add(incoming)
                    shelf.library.add(incoming)
                }
                try await drain()
                if scenario == "success" { expected.stack.removeFirst() }
                if scenario == "retry" || rollback {
                    precondition(shelf.paused && shelf.storageProblem != nil && shelf.library == original)
                    if rollback {
                        precondition(shelf.terminationReply(saved:writer.committed) { false } == .terminateCancel)
                    }
                    shelf.inspecting = a.id
                    guard let draft = shelf.inspectorDraft else { fatalError("Missing draft") }
                    draft.text = "Only in the editor"
                    precondition(shelf.storageDraftGuidance != nil)
                    var finishHiding: (() -> Void)?
                    shelf.testDismiss = { finishHiding = $0 }
                    shelf.retryStorage()
                    shelf.hide()
                    precondition(!shelf.open && finishHiding != nil && writer.saving)
                    precondition(shelf.requestTermination { fatalError() } == .terminateCancel)
                    precondition(shelf.draftQuitCancelled)
                    if scenario == "expiry during retry" {
                        // Simulate the expiry tick before the writer can reply on the main queue.
                        precondition(writer.saving && shelf.storageProblem != nil)
                        shelf.expire(now: a.date + 86400)
                        expected = Library(clips: [b], stack: [b.id])
                    }
                    try await drain()
                    finishHiding?()
                    finishHiding = nil
                    shelf.testDismiss = nil
                    precondition(!shelf.open && shelf.draftQuitCancelled && shelf.storageDraftGuidance == nil)
                    shelf.openFixture(.noDestination)
                    if scenario == "expiry during retry" {
                        precondition(shelf.draftExpired && shelf.inspectorDraft == nil && draft.text.isEmpty)
                        let bytes = try HistoryStore.readSealed(dir.appendingPathComponent("History.sealed"))
                        let disk = try HistoryStore.authenticate(bytes, with: key)
                        precondition(disk.library == expected, "Retry left the expired pin and Stack entry on disk")
                        precondition(shelf.paused)
                    } else {
                        shelf.back() // Escape before SwiftUI restores the Inspector.
                        precondition(shelf.inspectorDraft === draft && draft.text == "Only in the editor")
                        shelf.inspectorAppeared(draft)
                        precondition(shelf.requestTermination { fatalError() } == .terminateCancel)
                        if scenario == "retry" {
                            precondition(shelf.library == expected && writer.committed.library == expected)
                            precondition(draft.save(to: shelf))
                            expected.clips[0].text = "Only in the editor"
                            expected.clips[0].source = "Unknown"
                            try await drain()
                        } else {
                            shelf.back()
                        }
                        precondition(shelf.inspectorDraft == nil && !shelf.draftExpired)
                    }
                    shelf.dismissDraftNotice()
                    precondition(!shelf.draftExpired && !shelf.draftQuitCancelled)
                }
                precondition(shelf.storageProblem == nil && shelf.library == expected && writer.committed.library == expected)
                precondition(shelf.mockBoard.writes == (scenario == "success" ? 1 : 0))
                precondition(shelf.mockBoard.attempts == (["success","refused"].contains(scenario) || rollback ? 1 : 0))
            }
            let reopened = try HistoryStore(directory:dir) { _ in key }
            precondition(reopened.saved.library == expected)
            print("Passed async Stack and reopen",scenario)
        }
    }

    @MainActor static func checkExpiredRetry() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let key = SymmetricKey(size: .bits256)
        var space = 0
        let store = try HistoryStore(directory: dir, space: { _ in space }) { _ in key }
        var workerTime: Date?
        var refusals = 0
        let writer = HistoryWriter(store) {
            guard let workerTime else { return Date() }
            refusals += 1
            return workerTime
        }
        let shelf = Shelf()
        precondition(shelf.demo && NSApp == nil)
        let old = Clip(text: "Old", source: "Test", board: "Pin")
        var kept = Clip(text: "Keep", source: "Test", board: "Travel")
        shelf.library = Library(clips: [old, kept], stack: [kept.id, old.id])
        shelf.attachFixture(writer)
        shelf.inspecting = old.id
        guard let draft = shelf.inspectorDraft else { fatalError("Missing draft") }
        draft.text = "Accepted before failure"
        precondition(draft.save(to: shelf) && shelf.inspectorDraft == nil)
        kept.title = "Newer unsaved edit"
        shelf.library.clips[1] = kept
        for _ in 0..<5000 where writer.saving { try await Task.sleep(nanoseconds: 1_000_000) }
        precondition(!writer.saving && shelf.storageProblem != nil && shelf.paused)
        // The accepted edit is now due. No Inspector or expiry tick before Retry.
        shelf.library.clips[0].date = Date() - 86400
        space = 1 << 20
        shelf.retryStorage()
        precondition(writer.saving && shelf.storageProblem != nil && shelf.library.clips == [kept])
        for _ in 0..<5000 where writer.saving { try await Task.sleep(nanoseconds: 1_000_000) }
        let disk = try HistoryStore.authenticate(Data(contentsOf: dir.appendingPathComponent("History.sealed")), with: key)
        precondition(!writer.saving && shelf.storageProblem == nil && shelf.paused)
        precondition(disk == writer.committed && disk.library == shelf.library && disk.library.stack == [kept.id])
        precondition(disk.library.clips == [kept] && disk.library.boardColors["Pin"] == nil)

        // A worker that keeps seeing a later deadline must never authorize
        // Stack publication or spin. The shelf retains the current queue.
        workerTime = kept.date + 86400
        shelf.open = true
        shelf.tab = "Stack"
        shelf.use(kept, paste: false)
        for _ in 0..<5000 where writer.saving { try await Task.sleep(nanoseconds: 1_000_000) }
        precondition(!writer.saving && !shelf.preparingCopy && shelf.storageProblem != nil)
        precondition(refusals == 1 + ExpiredProposal.maxRebuilds && shelf.mockBoard.attempts == 0)
        precondition(writer.committed == disk && shelf.library == disk.library)
    }

    @MainActor static func checkInterruptedReview() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:root) }
        let key = SymmetricKey(data:Data(repeating:0x55,count:32))
        let directory = root.appendingPathComponent("store")
        let main = directory.appendingPathComponent("History.sealed")
        let exchange = directory.appendingPathComponent("History.exchange")
        let clip = Clip(text:"Fiction",source:"Safari",reportedAppV1:"com.apple.Safari",board:"Travel")
        let library = Library(clips:[clip],stack:[clip.id])
        let first = Snapshot(library:library,hours:24)
        let store = try HistoryStore(directory:directory) { _ in key }
        try store.save(first)
        let writer = HistoryWriter(store)
        let shelf = Shelf()
        precondition(NSApp == nil && shelf.demo)
        shelf.library = library
        shelf.attachFixture(writer)
        shelf.paused = false
        shelf.open = true
        let before = try HistoryStore.readSealed(main)
        try HistoryStore.writeExclusive(before,to:exchange)
        // A real save failure triggers the same gate as an interrupted launch.
        var dirty = library
        dirty.clips[0].title = "Unsaved edit"
        shelf.library = dirty
        shelf.inspecting = clip.id
        guard let draft = shelf.inspectorDraft else { fatalError("Missing draft") }
        draft.text = "Pending Inspector edit"
        for _ in 0..<3000 where writer.saving { try await Task.sleep(nanoseconds:1_000_000) }
        precondition(!writer.saving && shelf.reviewRequired && shelf.storageProblem != nil && shelf.paused)
        // Recovery replaced the editor. Closing and Escape must leave its draft intact.
        shelf.hide()
        precondition(!shelf.open && shelf.inspectorDraft === draft && shelf.inspecting == clip.id)
        shelf.openFixture(.noDestination)
        shelf.back()
        precondition(!shelf.open && shelf.inspectorDraft === draft && draft.text == "Pending Inspector edit")
        shelf.openFixture(.noDestination)
        shelf.showSettings()
        precondition(!shelf.settings && !draft.save(to: shelf) && shelf.library == dirty)
        precondition(shelf.reviewRequired && shelf.paused && !writer.saving && writer.committed == first)
        // Even a matching history snapshot cannot account for an unsaved draft.
        let current = Snapshot(library: dirty, hours: shelf.hours)
        precondition(shelf.terminationReply(saved: current, busy: true) { fatalError() } == .terminateCancel)
        precondition(shelf.terminationReply(saved: current) { false } == .terminateCancel)
        precondition(shelf.terminationReply(saved: current) { true } == .terminateNow)
        precondition(shelf.inspectorDraft === draft)
        precondition(shelf.storageDraftGuidance?.contains("Review") == true)
        precondition(!draft.permitsExport(from: shelf, cutting: false))
        precondition(shelf.requestTermination { false } == .terminateCancel)
        precondition(shelf.requestTermination { true } == .terminateNow)
        func checkHold() throws {
            shelf.retryStorage()
            shelf.persist()
            shelf.expire()
            shelf.admit(Clip(text:"Blocked",source:"Test"))
            shelf.use(clip,paste:false)
            precondition(shelf.library == dirty && !writer.saving && writer.committed == first)
            precondition(shelf.terminationReply(saved:writer.committed) { false } == .terminateCancel)
            precondition(shelf.mockBoard.attempts == 0 && !shelf.canDelete && shelf.dragPayload(for:clip.id) == nil)
            let one = try HistoryStore.readSealed(main)
            let two = try HistoryStore.readSealed(exchange)
            precondition(one == before && two == before && shelf.paused && shelf.storageProblem != nil)
            do {
                _ = try HistoryStore(directory:directory) { _ in fatalError("Unexpected access") }
                fatalError("Writer lock lost")
            } catch HistoryError.busy {}
        }
        for cancel in [true,false] {
            let storage = ReviewStore(source:directory,key:{key},writerLock:writer.reviewLock)
            shelf.startReview(storage)
            guard let flow = shelf.review else { fatalError("Review missing") }
            for _ in 0..<3000 {
                if flow.phase != .loading && flow.phase != .idle { break }
                try await Task.sleep(nanoseconds:1_000_000)
            }
            precondition(flow.phase == .choosing && flow.rows.count == 1 && flow.selected == nil)
            try checkHold()
            if cancel { await flow.cancel() }
            else {
                let id=flow.rows[0].id
                flow.pick(id)
                flow.advance()
                await flow.confirm(id)
                precondition(flow.phase == .prepared)
                let output = try HistoryStore(directory:flow.result!) { _ in key }
                precondition(output.saved == first)
            }
            shelf.finishReview()
            precondition(shelf.review == nil && shelf.reviewRequired)
            precondition(shelf.inspectorDraft === draft && shelf.storageDraftGuidance != nil)
            try checkHold()
        }
        // Expire only the draft. Keep the held library, lock and both files intact.
        shelf.expire(now: clip.date + 86400)
        precondition(shelf.inspectorDraft == nil && shelf.draftExpired && draft.text.isEmpty)
        precondition(shelf.storageDraftGuidance == nil)
        try checkHold()
        print("Passed interrupted Shelf hold, writer lock, unsaved edits, blocked actions, cancel and separate copy")
    }

    // Opt in explicitly. AppKit needs a real key window for the menu's responder chain.
    // No application delegate, capture, global shortcut, event loop or system key posting.
    @MainActor static func checkSearchSelectAll() {
        let app = NSApplication.shared
        let shelf = Shelf()
        precondition(shelf.demo && shelf.paused && shelf.testDestination == nil)
        let clips = ["Sky Lake", "Orbit", "Sky Dusk"].map { Clip(text: $0, source: "Fixture") }
        shelf.library = Library(clips: clips)
        let panel = Panel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 50),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        shelf.panel = panel
        shelf.wirePanelKeys()
        shelf.installMenuAccess()
        shelf.open = true
        panel.isRestorable = false
        panel.contentView = NSHostingView(rootView: Search(text: Binding(
            get: { shelf.query }, set: { shelf.query = $0 }
        )))
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil) }

        func send(_ key: Int, _ text: String, _ flags: NSEvent.ModifierFlags = .command) {
            precondition(panel.isVisible && panel.isKeyWindow && app.keyWindow === panel && app.modalWindow == nil)
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(key))!
            precondition(event.window === panel)
            app.sendEvent(event)
        }
        send(kVK_ANSI_F, "f")
        guard let editor = panel.searchField?.currentEditor() as? NSTextView, editor === panel.firstResponder else {
            fatalError("Expected the native search field editor")
        }
        editor.insertText("sky", replacementRange: editor.selectedRange())
        precondition(shelf.query == "sky" && shelf.results == [clips[0], clips[2]])
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        send(kVK_LeftArrow, "\u{F702}", [.function, .numericPad])
        precondition(editor.selectedRange() == NSRange(location: 0, length: 0))
        send(kVK_RightArrow, "\u{F703}", [.function, .numericPad])
        precondition(editor.selectedRange() == NSRange(location: 1, length: 0))
        send(kVK_ANSI_A, "a")
        precondition(editor.selectedRange() == NSRange(location: 0, length: 3), "Command-A did not select the query")
        precondition(panel.firstResponder === editor && shelf.selectedIDs == [clips[0].id])
        editor.insertText("orbit", replacementRange: editor.selectedRange())
        precondition(editor.string == "orbit" && shelf.query == "orbit" && shelf.results == [clips[1]])

        send(kVK_ANSI_A, "a")
        editor.insertText("sky", replacementRange: editor.selectedRange())
        precondition(panel.makeFirstResponder(nil) && !(panel.firstResponder is NSTextView))
        precondition(shelf.selectedIDs == [clips[0].id])
        send(kVK_ANSI_A, "a")
        precondition(shelf.query == "sky" && shelf.selectedIDs == [clips[0].id, clips[2].id])
        precondition(shelf.library.clips == clips && shelf.mockBoard.attempts == 0)
        print("Passed native Command-A, query replacement, caret movement and unfocused matching cards")
    }

    @MainActor static func checkHorizontalArrows() {
        _ = NSApplication.shared
        let shelf = Shelf()
        precondition(shelf.demo && shelf.testDestination == nil)
        let panel = TestPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 40),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        shelf.panel = panel
        shelf.wirePanelKeys()
        shelf.open = true
        let clips = ["Sky Lake", "River", "Sky Dusk", "Orbit", "Sky Hill"].map {
            Clip(text: $0, source: "Fixture", board: $0 == "Sky Dusk" ? nil : "Blue")
        }
        let ids = clips.map(\.id)
        let original = Library(clips: clips, stack: [ids[4], ids[1], ids[0], ids[2]])
        shelf.library = original

        func arrow(_ key: Int, shift: Bool = false) -> NSEvent {
            let text = key == kVK_LeftArrow ? "\u{F702}" : "\u{F703}"
            let flags: NSEvent.ModifierFlags = shift ? [.function, .numericPad, .shift] : [.function, .numericPad]
            return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: UInt16(key))!
        }
        func move(_ key: Int, to index: Int, line: UInt = #line) {
            panel.sendEvent(arrow(key))
            precondition(shelf.selectedIDs == [ids[index]] && shelf.current?.id == ids[index],
                         "Unexpected arrow selection", line: line)
        }

        precondition(shelf.current?.id == ids[0])
        move(kVK_RightArrow, to: 1)
        move(kVK_LeftArrow, to: 0)
        move(kVK_LeftArrow, to: 0)
        shelf.query = "sky"
        move(kVK_RightArrow, to: 2)
        move(kVK_RightArrow, to: 4)
        move(kVK_RightArrow, to: 4)
        move(kVK_LeftArrow, to: 2)

        let field = ShelfSearchField()
        field.stringValue = shelf.query
        panel.contentView = field
        precondition(panel.focusSearch() && panel.firstResponder is NSTextView)
        for key in [kVK_LeftArrow, kVK_RightArrow] {
            for shift in [false, true] {
                precondition(!shelf.handle(arrow(key, shift: shift)), "Shelf intercepted a search editing key")
                precondition(shelf.selectedIDs == [ids[2]] && shelf.selected == ids[2] && shelf.query == "sky")
            }
        }
        precondition(panel.makeFirstResponder(nil))

        func selectAll(in window: NSWindow? = nil) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                windowNumber: window?.windowNumber ?? 0, context: nil, characters: "a", charactersIgnoringModifiers: "a",
                isARepeat: false, keyCode: UInt16(kVK_ANSI_A))!
        }
        let other = NSPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        let foreign = selectAll(in: other)
        precondition(foreign.window === other && !shelf.handle(foreign))
        shelf.open = false
        precondition(!shelf.handle(selectAll()))
        shelf.open = true
        panel.simulatedKey = false
        precondition(!shelf.handle(selectAll()))
        panel.simulatedKey = true
        panel.simulatedVisible = false
        precondition(!shelf.handle(selectAll()))
        panel.simulatedVisible = true
        precondition(shelf.selectedIDs == [ids[2]])
        precondition(shelf.handle(selectAll()) && shelf.selectedIDs == [ids[0], ids[2], ids[4]])
        shelf.selected = ids[2]
        move(kVK_LeftArrow, to: 0)
        shelf.tab = "Pinned"
        move(kVK_RightArrow, to: 4)
        shelf.tab = "Stack"
        move(kVK_RightArrow, to: 0)
        move(kVK_RightArrow, to: 2)
        move(kVK_LeftArrow, to: 0)
        shelf.query = "lake"
        move(kVK_RightArrow, to: 0)
        move(kVK_LeftArrow, to: 0)
        shelf.query = "no matches"
        panel.sendEvent(arrow(kVK_LeftArrow))
        panel.sendEvent(arrow(kVK_RightArrow))
        precondition(shelf.selectedIDs.isEmpty && shelf.current == nil && shelf.selected == nil)
        precondition(shelf.library == original && shelf.mockBoard.attempts == 0 && !panel.isVisible)
        print("Passed horizontal arrows, filtered History, Pinned, Stack, boundaries and search focus")
    }

    @MainActor static func checkBoardMenu() {
        _ = NSApplication.shared
        let shelf = Shelf()
        precondition(shelf.demo)
        let clips = ["Studio", "Art"].map { Clip(text: $0, source: "Fixture", board: $0) }
        shelf.library = Library(clips: clips)
        shelf.selected = clips[0].id
        let panel = TestPanel(contentRect: NSRect(x: 0, y: 0, width: 28, height: 32),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isRestorable = false
        shelf.panel = panel
        let host = NSHostingView(rootView: BoardColorPicker(shelf: shelf, name: "Studio"))
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> BoardColorButton? {
            if let button = view as? BoardColorButton { return button }
            for child in view.subviews {
                if let button = find(child) { return button }
            }
            return nil
        }
        guard let button = find(host), let menu = button.colorMenu() else { fatalError("Missing board button") }
        precondition(button.accessibilityRole() == .button && button.accessibilityLabel() == "Color for Studio")
        precondition(button.accessibilityValue() as? String == "Orange" && panel.makeFirstResponder(button))
        precondition(menu.item(withTitle: "Orange")?.state == .on && menu.item(withTitle: "Red (in use)") != nil)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Blue"))
        precondition(shelf.library.boardColors["Studio"] == .blue && shelf.library.boardColors["Art"] == .red)
        precondition(shelf.tab == "History" && shelf.boardFilter.isEmpty && shelf.selected == clips[0].id)
        shelf.enterReadOnlyFixture(.disk)
        precondition(button.colorMenu() == nil && !panel.isVisible && shelf.mockBoard.attempts == 0)
    }

    @MainActor static func checkModifierUpdates() {
        _ = NSApplication.shared
        let shelf = Shelf()
        let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: true)
        shelf.panel = panel
        shelf.wirePanelKeys()
        shelf.open = true
        var updates = [Bool]()
        let observer = shelf.$commandHeld.dropFirst().sink { updates.append($0) }
        panel.commandChanged(false)
        panel.commandChanged(true)
        panel.commandChanged(true)
        panel.commandChanged(false)
        shelf.open = false
        // Modifier releases can arrive while the panel is sliding out.
        panel.commandChanged(false)
        panel.commandChanged(true)
        observer.cancel()
        precondition(updates == [true, false])
    }

    @MainActor static func checkShelf() {
        // No application delegate, event loop, status item or visible window.
        _ = NSApplication.shared
        let shelf = Shelf()
        precondition(shelf.demo)
        let panel = TestPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: true)
        shelf.panel = panel
        shelf.wirePanelKeys()
        shelf.open = true
        shelf.canPaste = true
        for i in 1...12 {
            shelf.library.clips.append(Clip(text: "Synthetic item \(i)", source: "Test",
                                            board: i.isMultiple(of: 2) ? "Even" : nil))
        }
        func event(_ code: Int, _ flags: NSEvent.ModifierFlags, repeatKey: Bool = false,
                   characters: String? = nil, window: Int = 0) -> NSEvent {
            let text = characters ?? (code == kVK_ANSI_F ? "f" : "")
            return NSEvent.keyEvent(with: code == kVK_Command ? .flagsChanged : .keyDown,
                location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: repeatKey, keyCode: UInt16(code))!
        }
        func checkCopy(_ index: Int) {
            let clip = shelf.results[index]
            precondition(shelf.selected == clip.id && shelf.mockBoard.lastItem?.string(forType: .string) == clip.text)
            precondition(shelf.mockBoard.pasteRequests == 0)
        }
        panel.sendEvent(event(kVK_Command, .command))
        precondition(shelf.commandHeld)
        precondition((0..<12).compactMap(NumberKeys.number) == Array(1...9))
        panel.sendEvent(event(kVK_ANSI_2, .command))
        checkCopy(1)
        precondition(shelf.mockBoard.writes == 1)
        panel.sendEvent(event(kVK_ANSI_2, .command, repeatKey: true))
        precondition(shelf.mockBoard.writes == 1)
        for i in 0..<9 {
            precondition(panel.performKeyEquivalent(with: event(NumberKeys.row[i], .command)))
            checkCopy(i)
            panel.sendEvent(event(NumberKeys.pad[i], [.command, .numericPad]))
            checkCopy(i)
        }
        panel.sendEvent(event(kVK_Command, []))
        precondition(!shelf.commandHeld)
        shelf.tab = "Pinned"
        panel.sendEvent(event(kVK_ANSI_2, .command))
        checkCopy(1)
        shelf.tab = "History"
        shelf.query = "item 1"
        panel.sendEvent(event(kVK_ANSI_2, .command))
        checkCopy(1)
        let count = shelf.mockBoard.writes
        for flags: NSEvent.ModifierFlags in [[], [.shift, .command], [.option, .command], [.control, .command]] {
            precondition(!shelf.handle(event(kVK_ANSI_2, flags)))
        }
        precondition(!shelf.handle(event(kVK_ANSI_0, .command)))
        panel.sendEvent(event(kVK_ANSI_9, .command))
        shelf.settings = true
        precondition(!shelf.handle(event(kVK_ANSI_2, .command)))
        shelf.settings = false
        shelf.inspecting = shelf.current?.id
        precondition(!shelf.handle(event(kVK_ANSI_2, .command)))
        shelf.inspecting = nil
        shelf.open = false
        precondition(!shelf.handle(event(kVK_ANSI_2, .command)))
        precondition(shelf.mockBoard.writes == count && shelf.mockBoard.pasteRequests == 0)
        print("Passed modifier, row, keypad, repeat, filtered views, missing item, panel state and copy-only checks")

        for scale: CGFloat in [1, 1.25, 1.5] {
            let layout = Placement(width: 5120, height: 1400, scale: scale)
            precondition(layout.cardHeight + layout.toolbarHeight + 48 == layout.shelfHeight)
            let small = CGRect(x: -1024, y: 42, width: 1024, height: 680)
            let frame = Placement.shelf(in: small, scale: scale)
            precondition(frame.minY == small.minY + 8 && frame.width == 1008 && frame.height <= small.height - 16)
            let sample = HStack(spacing: 16) {
                ForEach(Array(shelf.library.clips.prefix(2).enumerated()), id: \.element.id) { index, clip in
                    Card(item: clip, active: index == 0, layout: layout, number: index + 1)
                }
            }.padding(10).background(Color(nsColor: .windowBackgroundColor))
            let renderer = ImageRenderer(content: sample)
            guard let image = renderer.cgImage else { fatalError("Card render failed") }
            precondition(image.height == Int(layout.cardHeight) + 20)
            let url = URL(fileURLWithPath: ".build/sample-\(Int(scale * 100)).png")
            let bitmap = NSBitmapImageRep(cgImage: image)
            try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
            print("Synthetic shelf height", Int(layout.shelfHeight), "at", Int(scale * 100), "percent")
        }
        shelf.query = ""
        shelf.message = ""
        shelf.commandHeld = true
        print("AppKit automatic text scale", shelf.textScale)
        for (width, height, scale) in [(1024.0, 680.0, 1.0), (1280.0, 800.0, 1.5), (5120.0, 1400.0, 1.0)] {
            let layout = Placement(width: width, height: height, scale: scale)
            shelf.layout = layout
            let view = NSHostingView(rootView: ShelfView(s: shelf))
            panel.contentView = view
            panel.setContentSize(NSSize(width: width, height: layout.shelfHeight))
            view.layoutSubtreeIfNeeded()
            precondition(!panel.isVisible && panel.frame.width == width && panel.frame.height == layout.shelfHeight)
            var rect = view.bounds
            rect.size.width = min(1250, rect.width)
            let rep = view.bitmapImageRepForCachingDisplay(in: rect)!
            view.cacheDisplay(in: rect, to: rep)
            let url = URL(fileURLWithPath: ".build/shelf-\(Int(width)).png")
            try! rep.representation(using: .png, properties: [:])!.write(to: url)
        }
        print("Passed offscreen panel sizes")
        guard let field = panel.searchField else { fatalError("Search not attached") }
        let find = event(kVK_ANSI_F, .command)
        panel.makeFirstResponder(nil)
        precondition(!shelf.handle(find), "Closed shelf consumed Find")
        shelf.open = true
        panel.simulatedVisible = false
        precondition(!shelf.handle(find), "Hidden shelf consumed Find")
        panel.simulatedVisible = true
        panel.simulatedKey = false
        precondition(!shelf.handle(find) && !panel.performKeyEquivalent(with: find), "Inactive shelf consumed Find")
        precondition(!shelf.handle(event(kVK_ANSI_2, .command)) && !shelf.handle(event(kVK_Return, [])))
        precondition(field.currentEditor() == nil)
        panel.simulatedKey = true
        let other = NSPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        precondition(!shelf.handle(event(kVK_ANSI_F, .command, window: other.windowNumber)), "Wrong window")
        for flags: NSEvent.ModifierFlags in [[], .control, [.command, .shift], [.command, .option], [.command, .control]] {
            precondition(!shelf.handle(event(kVK_ANSI_F, flags)))
        }
        precondition(!shelf.handle(event(kVK_ANSI_F, .command, characters: "g")))
        shelf.settings = true
        precondition(!shelf.handle(find))
        shelf.settings = false
        shelf.inspecting = shelf.current?.id
        precondition(!shelf.handle(find))
        shelf.inspecting = nil
        shelf.storageProblem = "Test only"
        precondition(!shelf.handle(find))
        shelf.use(shelf.library.clips[0], paste: true)
        precondition(shelf.mockBoard.writes == count && shelf.mockBoard.pasteRequests == 0)
        let saved = Snapshot(library: shelf.library, hours: shelf.hours)
        let dirty = Snapshot(library: Library(), hours: shelf.hours)
        precondition(shelf.terminationReply(saved: nil) { fatalError() } == .terminateNow)
        precondition(shelf.terminationReply(saved: saved) { fatalError() } == .terminateNow)
        precondition(shelf.terminationReply(saved: dirty) { false } == .terminateCancel)
        precondition(shelf.terminationReply(saved: dirty) { true } == .terminateNow)
        precondition(shelf.library == saved.library)
        print("Passed blocked stale reuse and clean, cancel, discard quit decisions")
        shelf.storageProblem = nil
        print("Passed closed, hidden, inactive, foreign-window, modifier and non-search contexts")

        field.isEnabled = false
        precondition(!shelf.handle(find))
        field.isEnabled = true
        precondition(!Shortcut.keys.values.contains(kVK_ANSI_F))
        field.stringValue = "item 2"
        precondition(panel.performKeyEquivalent(with: find), "Find key equivalent was not handled")
        guard let editor = field.currentEditor() as? NSTextView, panel.firstResponder === editor else {
            fatalError("Search field editor did not take focus")
        }
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        panel.simulatedKey = false
        precondition(!shelf.handle(find) && !panel.performKeyEquivalent(with: find))
        precondition(editor.selectedRange() == NSRange(location: 2, length: 0))
        panel.simulatedKey = true
        panel.sendEvent(find)
        precondition(editor.selectedRange() == NSRange(location: 0, length: 6), "Existing query not selected")
        editor.insertText("item 1", replacementRange: editor.selectedRange())
        precondition(shelf.query == "item 1" && shelf.results.count == 4, "Search did not filter")
        // Use the same character that handleSelectionKey matches, with multiple visible cards.
        let commandA = event(kVK_ANSI_A, .command, characters: "a")
        let matches = Set(shelf.results.map(\.id))
        precondition(panel.firstResponder === editor && !editor.hasMarkedText())
        let beforeIDs = shelf.selectedIDs
        let beforeFocus = shelf.selected
        precondition(beforeIDs.count == 1)
        precondition(!shelf.handle(commandA), "Shelf intercepted Command-A during search")
        precondition(shelf.selectedIDs == beforeIDs && shelf.selected == beforeFocus && shelf.query == "item 1")
        for code in [kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_Z] {
            precondition(!shelf.handle(event(code, .command)), "Native text command intercepted")
        }
        for code in [kVK_LeftArrow, kVK_RightArrow, kVK_Space, kVK_Tab, kVK_Delete] {
            precondition(!shelf.handle(event(code, [])), "Native editing key intercepted")
        }
        shelf.draggingCard = shelf.results[0].id
        precondition(!shelf.handle(event(kVK_Escape, [])))
        panel.cancelOperation(nil)
        precondition(shelf.query == "item 1" && shelf.open)
        shelf.draggingCard = nil
        precondition(shelf.handle(event(kVK_Escape, [])) && shelf.query.isEmpty && shelf.open)
        precondition(panel.makeFirstResponder(nil) && !(panel.firstResponder is NSTextView))
        shelf.query = "item 1"
        precondition(shelf.selectedIDs.count == 1)
        precondition(shelf.handle(commandA), "Shelf declined Command-A after search lost focus")
        precondition(shelf.selectedIDs == matches && shelf.query == "item 1")
        shelf.query = ""
        shelf.selected = nil
        precondition(shelf.handle(event(kVK_RightArrow, [])) && shelf.current?.id == shelf.results[1].id)
        precondition(shelf.handle(event(kVK_LeftArrow, [])) && shelf.current?.id == shelf.results[0].id)
        precondition(shelf.handle(event(kVK_Space, [])) && shelf.inspecting != nil)
        precondition(shelf.handle(event(kVK_Escape, [])) && shelf.inspecting == nil)
        precondition(shelf.mockBoard.writes == count && shelf.mockBoard.pasteRequests == 0)
        precondition(shelf.handle(event(kVK_ANSI_C, .command)))
        checkCopy(0)
        precondition(shelf.handle(event(kVK_Return, [])) && shelf.mockBoard.pasteRequests == 1)
        precondition(shelf.handle(event(kVK_ANSI_Comma, .command)) && shelf.settings)
        precondition(shelf.handle(event(kVK_Escape, [])) && !shelf.settings)
        precondition(!other.isVisible)
        print("Passed local Find, query replacement, editing pass-through, navigation, preview and mock reuse")
        let batch = Shelf()
        let batchPanel = TestPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:true)
        batch.panel = batchPanel
        batch.wirePanelKeys()
        batch.open = true
        let clips = (0..<9).map { i in
            Clip(text:"Fixture \(i)",source:i % 2 == 0 ? "East" : "West",
                 board:i % 3 == 0 ? "Blue" : i % 2 == 0 ? "Red" : nil)
        }
        let id = clips.map(\.id)
        batch.library = Library(clips:clips,stack:[id[5],id[1],id[6],id[3]])
        let initial = batch.library
        func choose(_ i: Int,_ flags: NSEvent.ModifierFlags = []) { batch.clickCard(id[i],flags:flags) }
        func expect(_ indexes: [Int]) {
            precondition(batch.selectedIDs == Set(indexes.map { id[$0] }))
        }
        choose(2); choose(5,.shift); expect([2,3,4,5])
        choose(0,.shift); expect([0,1,2])
        choose(1,.command); choose(8,.command); expect([0,2,8])
        choose(6,[.command,.shift]); expect([0,2,6,7,8])
        choose(2); choose(2,.command); expect([])
        precondition(batch.handle(event(kVK_Delete,[])) && batch.pendingDeletion == nil)
        choose(3)
        precondition(batch.handle(event(kVK_RightArrow,.shift)))
        precondition(batch.handle(event(kVK_RightArrow,.shift)))
        expect([3,4,5])
        precondition(batch.handle(event(kVK_LeftArrow,.shift)))
        expect([3,4])
        batchPanel.simulatedKey = false
        precondition(!batch.handle(event(kVK_Delete,[])))
        batchPanel.simulatedKey = true
        precondition(batch.handle(event(kVK_Delete,[],repeatKey:true)) && batch.pendingDeletion == nil)
        precondition(batch.handle(event(kVK_Delete,[])))
        let cancelled = batch.pendingDeletion!
        let motion = ClipDeletion.transaction(reduceMotion:false)
        let still = ClipDeletion.transaction(reduceMotion:true)
        precondition(motion.animation != nil && !motion.disablesAnimations)
        precondition(still.animation == nil && still.disablesAnimations)
        var changes = 0
        let observe = batch.$library.dropFirst().sink { _ in changes += 1 }
        defer { observe.cancel() }
        precondition(cancelled.ids == [id[3],id[4]])
        let alert = cancelled.alert()
        precondition(alert.messageText == "Delete 2 clips?" && alert.buttons[0].title == "Cancel" && alert.buttons[1].hasDestructiveAction)
        precondition(alert.buttons[0].keyEquivalent == "\u{1b}" && alert.buttons[1].keyEquivalent.isEmpty)
        precondition(!batch.handle(event(kVK_RightArrow,[])))
        batch.resolveDeletion(cancelled,confirm:false)
        precondition(changes == 0)
        expect([3,4])
        precondition(batch.library == initial)
        batch.requestDeletion(of:id[7])
        let single = batch.pendingDeletion!
        precondition(single.ids == [id[7]] && single.alert().messageText == "Delete 1 clip?")
        batch.resolveDeletion(single,confirm:false)
        batch.tab = "Pinned"
        batch.boardFilter = "Blue"
        choose(0); choose(6,.shift); expect([0,3,6])
        batch.boardFilter = "Red"
        precondition(batchPanel.performKeyEquivalent(with:event(kVK_ANSI_A,.command,characters:"a")))
        expect([2,4,8])
        batch.tab = "Stack"
        choose(1); choose(3,.shift); expect([1,6,3])
        batch.tab = "History"
        batch.query = "East"
        precondition(batch.handle(event(kVK_ANSI_A,.command,characters:"a")))
        expect([0,2,4,6,8])
        choose(2); choose(6,.shift); expect([2,4,6])
        batch.requestDeletion(of:id[1])
        precondition(batch.pendingDeletion == nil)
        batch.requestDeletion(of:id[4])
        let stale = batch.pendingDeletion!
        batch.query = "West"
        batch.resolveDeletion(stale,confirm:true)
        precondition(changes == 0)
        precondition(batch.library == initial)
        batch.query = ""
        choose(1); choose(5,.command); choose(6,.command); expect([1,5,6])
        precondition(batchPanel.performKeyEquivalent(with:event(kVK_Delete,.command)))
        let plan = batch.pendingDeletion!
        precondition(plan.ids == [id[1],id[5],id[6]])
        let new = Clip(text:"new copy",source:"Test")
        batch.library.add(new)
        let beforeDeletion = changes
        batch.resolveDeletion(plan,confirm:true)
        precondition(changes == beforeDeletion + 1)
        print("Passed deletion motion policy, no edits on cancel or stale plans and one batch mutation")
        precondition(batch.library.clips == [new,clips[0],clips[2],clips[3],clips[4],clips[7],clips[8]])
        precondition(batch.library.stack == [id[3]])
        expect([])
        batch.query = "East"
        precondition(batch.handle(event(kVK_ANSI_A,.command,characters:"a")))
        precondition(batch.handle(event(kVK_ForwardDelete,[])))
        batch.resolveDeletion(batch.pendingDeletion!,confirm:true)
        precondition(batch.library.clips == [new,clips[3],clips[7]] && batch.library.stack == [id[3]])
        precondition(batch.mockBoard.writes == 0 && !batchPanel.isVisible)
        print("Passed range, toggle, keyboard, scoped selection, alert, cancel, stale plans, new arrival and exact deletion")
        precondition(!panel.isVisible)
    }

    @MainActor static func checkDrags() async throws {
        // No NSApplication, window, dragging session or system pasteboard needed.
        let shelf = Shelf()
        precondition(shelf.demo)
        shelf.open = true
        let now = Date()
        let text = Clip(text: String(repeating: "🚲 café\n", count: 100), source: "Synthetic", date: now)
        let rich = Clip(text: "Bold", rich: Data(#"{\rtf1\ansi\b Bold}"#.utf8), source: "Synthetic",
                        date: now, title: "Private name", board: "Examples")
        let link = Clip(text: "https://fixture.invalid/a%2Fb?code=1+2&b=%3D#part", source: "Synthetic", date: now)
        let expired = Clip(text: "Expired", source: "Synthetic", date: now.addingTimeInterval(-86400))
        shelf.library = Library(clips: [text, rich, link, expired], stack: [link.id, rich.id, text.id])
        shelf.tab = "Stack"
        shelf.query = "Synthetic"
        shelf.selection.selectAll(shelf.selectionOrder)
        let initial = shelf.library
        let selected = shelf.selectedIDs
        let focus = shelf.selected
        func unchanged() {
            precondition(shelf.library == initial && shelf.selectedIDs == selected && shelf.selected == focus)
            precondition(shelf.open && shelf.tab == "Stack" && shelf.query == "Synthetic")
            precondition(shelf.mockBoard.writes == 0 && shelf.mockBoard.pasteRequests == 0)
        }
        // Abandon a lift without requesting any data, as for a cancelled drag.
        precondition(shelf.dragPayload(for: rich.id, now: now)?.id == rich.id)
        unchanged()

        func verify(_ drag: ClipDrag, _ expected: [(UTType, Data)]) async throws {
            let provider = NSItemProvider()
            provider.register(drag)
            precondition(provider.registeredTypeIdentifiers == expected.map { $0.0.identifier })
            // The same public provider must also satisfy a collection tab.
            let _: HistoryCardDrop = try await withCheckedThrowingContinuation { reply in
                _ = provider.loadTransferable(type: HistoryCardDrop.self) { reply.resume(with: $0) }
            }
            for (type, bytes) in expected {
                let exported: Data = try await withCheckedThrowingContinuation { reply in
                    _ = provider.loadDataRepresentation(for: type) { data, error in
                        if let data { reply.resume(returning: data) }
                        else { reply.resume(throwing: error ?? CocoaError(.coderValueNotFound)) }
                    }
                }
                precondition(exported == bytes)
                if type == .url {
                    let received = try await URL(importing: exported, contentType: .url)
                    precondition(Data(received.absoluteString.utf8) == bytes)
                }
            }
        }
        try await verify(shelf.dragPayload(for: text.id, now: now)!, [(.utf8PlainText, Data(text.text.utf8))])
        try await verify(shelf.dragPayload(for: rich.id, now: now)!,
                         [(.rtf, rich.rich!), (.utf8PlainText, Data(rich.text.utf8))])
        let url = Data(link.text.utf8)
        try await verify(shelf.dragPayload(for: link.id, now: now)!, [(.url, url), (.utf8PlainText, url)])
        unchanged()
        let extra = Shelf()
        extra.open = true
        func lift(_ item: Clip) -> ClipDrag? {
            extra.library = Library(clips: [item])
            return extra.dragPayload(for: item.id)
        }
        for value in ["file:///fixture", "https://user@fixture.invalid/", "https://", "https://fixture.invalid/ bad",
                      "https://fixture.invalid/%ZZ"] {
            try await verify(lift(Clip(text: value, source: "Synthetic"))!, [(.utf8PlainText, Data(value.utf8))])
        }
        let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
             samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 8, bitsPerPixel: 32)!
        pixels.bitmapData!.initialize(repeating: 100, count: 16)
        for format in [NSBitmapImageRep.FileType.png, .tiff] {
            let data = pixels.representation(using: format, properties: [:])!
            let image = Clip(text: "", image: data, source: "Synthetic")
            try await verify(lift(image)!, [(format == .png ? .png : .tiff, data)])
        }
        precondition(lift(Clip(text: "", source: "Synthetic")) == nil)
        precondition(lift(Clip(text: "", image: Data("invalid".utf8), source: "Synthetic")) == nil)
        let lifted = lift(rich)!
        extra.storageProblem = "Unavailable"
        precondition((try? lifted.data(for: .rtf)) == nil)
        extra.storageProblem = nil
        extra.library.clips[0].text = "Revised"
        precondition((try? lifted.data(for: .utf8PlainText)) == nil)
        extra.library = Library(clips: [expired])
        let late = extra.dragPayload(for: expired.id, now: expired.date)!
        extra.hours = Retention.unlimited
        precondition((try? late.data(for: .utf8PlainText)) == nil)
        let unlimited = extra.dragPayload(for: expired.id)!
        precondition((try? unlimited.data(for: .utf8PlainText)) != nil)
        extra.hours = 1
        precondition((try? unlimited.data(for: .utf8PlainText)) == nil)
        extra.library.clips[0].date = Date()
        precondition((try? unlimited.data(for: .utf8PlainText)) == nil)
        shelf.tab = "Pinned"
        precondition(shelf.dragPayload(for: rich.id, now: now) != nil)
        precondition(shelf.dragPayload(for: text.id, now: now) == nil)
        shelf.tab = "History"
        precondition(shelf.dragPayload(for: expired.id, now: now) == nil && shelf.library == initial)
        shelf.pendingDeletion = ClipDeletion(ids: [rich.id])
        precondition(shelf.dragPayload(for: rich.id, now: now) == nil)
        shelf.pendingDeletion = nil
        shelf.library.delete(rich.id)
        precondition(shelf.dragPayload(for: rich.id, now: now) == nil)
        print("Passed drag formats, exact bytes, abandoned lift, selection, Stack, scope and expiry checks")
    }

    @MainActor static func checkTabDrops() {
        let shelf = Shelf()
        precondition(shelf.demo)
        shelf.open = true
        let now = Date(timeIntervalSince1970: 1_000_000)
        let card = Clip(text: "Card", rich: Data("RTF".utf8), source: "Example", date: now, title: "Original")
        let travel = Clip(text: "Trip", source: "Example", date: now, board: "Travel")
        let work = Clip(text: "Job", source: "Example", date: now, board: "Work")
        let initial = Library(clips: [travel, card, work], stack: [work.id])
        shelf.library = initial
        shelf.query = "Example"
        shelf.selection.selectAll(shelf.selectionOrder)
        let selected = shelf.selectedIDs
        let focus = shelf.selected
        let ids = [card.id]
        let board = ClipDestination.board("Travel")
        var changes = 0
        let observer = shelf.$library.dropFirst().sink { _ in changes += 1 }
        defer { observer.cancel() }
        // Getting the payload and hovering both targets, then abandoning it.
        precondition(shelf.dragPayload(for: card.id, now: now)?.id == card.id)
        precondition(shelf.dropStatus(for: ids, into: board, now: now) == .add)
        precondition(shelf.dropStatus(for: ids, into: .stack, now: now) == .add)
        precondition(shelf.library == initial && changes == 0 && shelf.message.isEmpty)
        precondition(shelf.acceptDrop(ids, into: board, now: now))
        var expected = initial
        expected.clips[1].board = "Travel"
        precondition(shelf.library == expected && changes == 1)
        precondition(!shelf.acceptDrop(ids, into: board, now: now) && shelf.message == "Already in Travel")
        precondition(!shelf.acceptDrop(ids, into: .board("Work"), now: now))
        precondition(shelf.library == expected && changes == 1)
        precondition(shelf.acceptDrop(ids, into: .stack, now: now))
        expected.stack.append(card.id)
        precondition(!shelf.acceptDrop(ids, into: .stack, now: now) && shelf.message == "Already in Stack")
        precondition(shelf.library == expected && changes == 2 && shelf.results == expected.clips)
        precondition(shelf.selectedIDs == selected && shelf.selected == focus && shelf.open && shelf.query == "Example")
        precondition(shelf.mockBoard.writes == 0 && shelf.mockBoard.pasteRequests == 0)
        shelf.tab = "Pinned"
        shelf.boardFilter = "Travel"
        precondition(shelf.results.map(\.id) == [travel.id, card.id])
        precondition(!shelf.acceptDrop([travel.id], into: .stack, now: now))
        shelf.tab = "Stack"
        precondition(shelf.results.map(\.id) == [work.id, card.id])
        shelf.tab = "History"
        precondition(!shelf.acceptDrop([], into: .stack, now: now))
        precondition(!shelf.acceptDrop([UUID()], into: .stack, now: now))
        precondition(!shelf.acceptDrop([travel.id, work.id], into: .stack, now: now))
        precondition(!shelf.acceptDrop([travel.id], into: .board("Gone"), now: now))
        precondition(!shelf.acceptDrop([travel.id], into: .stack, now: now.addingTimeInterval(86400)))
        shelf.pendingDeletion = ClipDeletion(ids: [travel.id])
        precondition(!shelf.acceptDrop([travel.id], into: .stack, now: now))
        shelf.pendingDeletion = nil
        shelf.query = "Job"
        precondition(!shelf.acceptDrop([travel.id], into: .stack, now: now))
        precondition(shelf.library == expected && changes == 2)
        print("Passed named board, Stack, full history equality, duplicate, conflict, cancellation and stale drop checks")
    }
}
