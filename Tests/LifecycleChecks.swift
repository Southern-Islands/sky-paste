import AppKit
import CryptoKit

// No system board, process lookup, preflight, key events or UI. The writer and
// encrypted files are real. The gate holds the writer until the main-queue edit.
private final class LifecycleBoard: CopyDestination {
    var revision = 9, reads = 0, clears = 0, writes = 0
    var onRead: ((Int) -> Void)?
    var afterClear: (() -> Void)?
    var first: NSPasteboardItem?
    var changeCount: Int {
        reads += 1
        onRead?(reads)
        return revision
    }
    func prepareForNewContents(with options: NSPasteboard.ContentsOptions) -> Int {
        precondition(options == .currentHostOnly)
        clears += 1
        first = nil
        revision += 1
        afterClear?()
        return revision
    }
    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool {
        precondition(objects.count == 1)
        writes += 1
        first = objects[0] as? NSPasteboardItem
        return true
    }
    func isFirst(_ item: NSPasteboardItem) -> Bool { first === item }
}

@MainActor enum LifecycleChecks {
    private static func checkFocusHints() {
        let shelf = Shelf()
        precondition(shelf.demo && !shelf.open)
        let first = Clip(text: "A fictional note", source: "Unknown")
        func admit(_ item: Clip, _ hint: String?) {
            shelf.admit(item, available: 128 << 20, missingMarker: true, focusHint: hint)
        }
        admit(first, "Editor")
        precondition(shelf.focusHints[first.id] == "Editor")
        let reopened = Shelf()
        reopened.library = shelf.library
        precondition(reopened.focusHints.isEmpty && reopened.library.clips.first == first)

        let duplicate = Clip(text: first.text, source: "Unknown")
        admit(duplicate, "Notebook")
        precondition(shelf.library.clips.map(\.id) == [first.id])
        precondition(shelf.focusHints == [first.id: "Notebook"])
        admit(duplicate, nil)
        precondition(shelf.focusHints.isEmpty)
        admit(duplicate, "Editor")
        var report = duplicate
        report.source = "Writer"
        report.reportedAppV1 = "example.writer"
        shelf.admit(report, available: 128 << 20)
        precondition(shelf.focusHints.isEmpty && shelf.library.clips.first?.sourceApp?.name == "Writer")

        admit(duplicate, "Editor")
        let edited = shelf.library.update(first.id, title: "", text: "Edited", board: nil, available: 128 << 20)
        precondition(edited && shelf.focusHints.isEmpty)
        admit(duplicate, "Editor")
        precondition(shelf.focusHints[duplicate.id] == "Editor")
        shelf.library.delete(duplicate.id)
        precondition(shelf.focusHints.isEmpty)
        admit(duplicate, "Editor")
        shelf.library.prune(hours: 1, now: duplicate.date + 3601)
        precondition(shelf.focusHints.isEmpty)

        let clips = (0...64).map { Clip(text: "Fictional note \($0)", source: "Unknown") }
        for clip in clips.prefix(64) { admit(clip, "Editor") }
        precondition(shelf.focusHints.count == 64 && shelf.focusHints[clips[0].id] == "Editor")
        admit(clips[64], "Notebook")
        precondition(shelf.library.clips.count == 65 && shelf.focusHints[clips[0].id] == nil)
        precondition(Set(shelf.focusHints.keys) == Set(clips.dropFirst().map(\.id)))
        precondition(shelf.focusHints[clips[64].id] == "Notebook")
    }

    private static func checkCaptureRecovery() {
        let shelf = Shelf()
        precondition(shelf.demo && shelf.paused)
        precondition(!shelf.captureChanged(reset: true) { fatalError("Read while paused") })
        precondition(!shelf.captureChanged { fatalError("Polled while paused") })
        shelf.paused = false
        precondition(!shelf.captureChanged(reset: true) { 40 })
        precondition(!shelf.captureChanged { 40 })
        precondition(shelf.captureChanged { 41 })
        for invalid in [-1, Int.max] {
            precondition(!shelf.captureChanged(reset: true) { invalid })
            precondition(shelf.capacityNotice?.contains("skip the first item") == true)
            precondition(!shelf.captureChanged { 42 })
            precondition(shelf.capacityNotice?.contains("Copy again") == true)
            precondition(!shelf.captureChanged { 42 })
            precondition(shelf.captureChanged { 43 })
            precondition(shelf.capacityNotice?.contains("Copy again") == true)
            shelf.admit(Clip(text: "Fictional recovery \(invalid)", source: "Unknown"), available: Int.max)
            precondition(shelf.capacityNotice == nil)
            precondition(!shelf.captureChanged { invalid })
            precondition(shelf.capacityNotice?.contains("skip the first item") == true)
            shelf.capacityNotice = nil // Dismiss while the count remains unavailable.
            precondition(!shelf.captureChanged { invalid })
            precondition(shelf.capacityNotice == nil)
            precondition(!shelf.captureChanged { 44 })
            precondition(shelf.capacityNotice?.contains("Copy again") == true)
            precondition(shelf.captureChanged { 45 })
            precondition(!shelf.captureChanged { 1 })
            precondition(shelf.captureChanged { 2 })
        }
        print("LIFECYCLE PASS paused reads, resume and capture counter recovery")
    }

    static func run() async throws {
        precondition(NSApp == nil)
        checkFocusHints()
        checkCaptureRecovery()
        for failSave in [false, true] {
            let dir = FixtureRelease.directory()
            let key = SymmetricKey(size: .bits256)
            let selected = Clip(text: "Fictional first card", source: "Unknown")
            let newer = Clip(text: "Fictional second card", source: "Unknown")
            let expected = Snapshot(library: Library(clips: [newer, selected], stack: [selected.id]), hours: 168)
            let file = dir.appendingPathComponent("History.sealed")
            try await copyHistory(dir, key, expected, restart: false, failSave: failSave)
            FixtureRelease.drain("History copy")
            let sealed = try Data(contentsOf: file)
            try await copyHistory(dir, key, expected, restart: true, failSave: false)
            FixtureRelease.drain("History reopen")
            let after = try Data(contentsOf: file)
            precondition(after == sealed && NSApp == nil)
            print("LIFECYCLE PASS History Return and reopen", failSave ? "after retry" : "after save")
        }
        let cases = [
            "settings","inspector","delete","settingsSave","inspectorSave","deleteSave",
            "settingsBack","inspectorBack","deleteCancel","settingsBackSave","inspectorBackSave",
            "deleteCancelSave","deleteOtherSave","deleteRetrySave","deleteRollbackSave",
            "tabBackSave","deleteHistory","settingsCopy","deleteBeforeClear","deleteAfterClear",
            "alreadySettings","alreadyInspecting","alreadyDeleting","closed",
            "negative","max","negativeRetry","maxRetry","normal","copy",
            "foreground","membership","termination","pid","focusUp","membershipUp",
            "settingsDelayed","inspectorDelayed","deleteDelayed"
        ]
        for name in cases {
            let dir = FixtureRelease.directory()
            let key = SymmetricKey(data:Data(repeating:0x73,count:32))
            let result = try await exercise(name,dir:dir,key:key)
            FixtureRelease.drain(name)
            let reopened = try HistoryStore(directory:dir) { create in precondition(!create); return key }
            precondition(reopened.saved == result && NSApp == nil)
            print("LIFECYCLE PASS",name)
        }
    }

    private static func drain(_ writer: HistoryWriter, _ shelf: Shelf) async throws {
        for _ in 0..<3000 {
            if !writer.saving && !shelf.preparingCopy { return }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        fatalError("Timed out draining synthetic history")
    }

    private static func copyHistory(_ dir: URL, _ key: SymmetricKey, _ expected: Snapshot,
                                    restart: Bool, failSave: Bool) async throws {
        var writes = 0
        let store = try HistoryStore(directory: dir, space: { _ in
            writes += 1
            return failSave && writes == 2 ? 0 : 1 << 22
        }) { create in
            precondition(create == !restart)
            return key
        }
        let writer = HistoryWriter(store), shelf = Shelf(), board = LifecycleBoard()
        FixtureRelease.track(store, writer, shelf)
        precondition(shelf.demo && shelf.paused && shelf.tab == "History")
        shelf.library = store.saved.library
        shelf.hours = store.saved.hours
        shelf.attachFixture(writer)
        shelf.testDestination = board
        shelf.testDelay = { _, _ in fatalError("Copy scheduled a shortcut") }
        var notices = [PasteNotice]()
        shelf.testNotice = { notices.append($0) }
        shelf.openFixture(.noDestination)
        precondition(!shelf.canPaste && shelf.returnAction == "Return · Copy only")
        let selected = expected.library.clips[1]
        if !restart {
            // Queue the second arrival and Stack edit before the first save can reply.
            shelf.paused = false
            shelf.hours = expected.hours
            shelf.admit(selected)
            shelf.admit(expected.library.clips[0])
            shelf.library.stack = [selected.id]
            shelf.paused = true
            precondition(writer.saving)
            precondition(shelf.terminationReply(saved: writer.committed, busy: writer.saving) {
                fatalError()
            } == .terminateLater)
            try await drain(writer, shelf)
            if failSave {
                precondition(shelf.storageProblem != nil && shelf.paused)
                precondition(writer.committed.library.clips == [selected])
                precondition(shelf.terminationReply(saved: writer.committed) { false } == .terminateCancel)
                shelf.selected = selected.id
                _ = shelf.handleReturn()
                precondition(!shelf.preparingCopy && board.reads == 0 && notices.isEmpty)
                shelf.retryStorage()
                try await drain(writer, shelf)
            }
        }
        precondition(shelf.storageProblem == nil && writer.committed == expected)
        precondition(shelf.library == expected.library && shelf.hours == expected.hours)
        shelf.selected = selected.id
        precondition(shelf.handleReturn())
        try await drain(writer, shelf)
        precondition(!shelf.open && shelf.paused && shelf.copyFailure == nil && notices == [.copyOnly])
        precondition(board.clears == 1 && board.writes == 1 && shelf.revision == board.revision)
        precondition(board.first?.string(forType: .string) == selected.text)
        precondition(writer.committed == expected && writes == (restart ? 0 : failSave ? 3 : 2))
        precondition(shelf.terminationReply(saved: writer.committed) { false } == .terminateNow)
    }

    private static func exercise(_ name:String, dir:URL, key:SymmetricKey) async throws -> Snapshot {
        let x = Clip(text:"A",source:"Unknown")
        let y = Clip(text:"B",source:"Unknown")
        let all = Library(clips:[x,y],stack:[y.id,x.id])
        let shelf = Shelf(), board = LifecycleBoard()
        precondition(shelf.demo)
        var saveCalls = 0, sawDequeue = false
        let store = try HistoryStore(directory:dir,space:{ url in
            saveCalls += 1
            if saveCalls == 3 {
                // Inspect the sealed version BEFORE its compensating replacement.
                let sealed = try HistoryStore.readSealed(url.appendingPathComponent("History.sealed"))
                let previous = try HistoryStore.authenticate(sealed,with:key)
                sawDequeue = previous.library.stack == [x.id] && previous.library.clips == all.clips
                if name == "deleteRollbackSave" { return 0 }
            }
            return 1 << 22
        }) { _ in key }
        let initial = Snapshot(library:all,hours:24)
        try store.save(initial)
        let writer = HistoryWriter(store)
        FixtureRelease.track(store, writer, shelf)
        shelf.library = all
        shelf.tab = name == "deleteHistory" ? "History" : "Stack"
        shelf.attachFixture(writer)
        shelf.testDestination = board
        var delay: (() -> Void)?
        shelf.testDelay = { _, action in delay = action }
        var notices = [PasteNotice]()
        shelf.testNotice = { notices.append($0) }
        var front = true, pid: pid_t? = 9, armed = false, polls = 0, posts = [Bool]()
        let target = PasteTarget(pid:9,ownPID:4,livePID:{pid},frontmost:{front},permitted:{
            if armed {
                polls += 1
                // Count only permission samples inside dispatch. Two per half.
                if polls == 2 {
                    if name == "foreground" { front = false }
                    if name == "membership" { board.first = nil }
                    if name == "termination" { pid = nil }
                    if name == "pid" { pid = 10 }
                }
                if polls == 4 {
                    if name == "focusUp" { front = false }
                    if name == "membershipUp" { board.first = nil }
                }
            }
            return true
        },make:{ down,captured in
            precondition(captured == 9)
            return {
                precondition(front && pid == captured && board.first != nil)
                posts.append(down)
            }
        })
        shelf.openFixture(target)
        let plan = ClipDeletion(ids:[name == "deleteOtherSave" ? x.id : y.id])
        let invalid = name.hasPrefix("negative") || name.hasPrefix("max")
        if invalid { board.revision = name.hasPrefix("negative") ? -1 : Int.max }
        if name == "alreadySettings" { shelf.settings = true }
        if name == "alreadyInspecting" { shelf.inspecting = y.id }
        if name == "alreadyDeleting" { shelf.pendingDeletion = plan }
        if name == "closed" { shelf.hide() }
        if name == "deleteBeforeClear" {
            // Original sample, pre-dequeue check, then publisher's first check.
            board.onRead = { [unowned shelf] n in if n == 3 { shelf.pendingDeletion = plan } }
        }
        if name == "deleteAfterClear" {
            board.afterClear = { [unowned shelf] in shelf.pendingDeletion = plan }
        }
        let duringSave = name.hasSuffix("Save")
        let gate = DispatchSemaphore(value:0)
        if duringSave {
            HistoryWriter.queue.async { precondition(gate.wait(timeout:.now()+8) == .success) }
        }
        shelf.use(y,paste:name != "copy" && name != "settingsCopy")
        if duringSave {
            for _ in 0..<3000 {
                if writer.saving { break }
                try await Task.sleep(nanoseconds:1_000_000)
            }
            precondition(shelf.preparingCopy && writer.saving)
        }
        func changeContext() {
            if name.hasPrefix("settings") { shelf.settings = true }
            if name.hasPrefix("inspector") { shelf.inspecting = x.id }
            if name.hasPrefix("delete") { shelf.pendingDeletion = plan }
            if name.hasPrefix("tabBack") { shelf.tab = "History"; shelf.tab = "Stack" }
            if name.contains("Back") { shelf.settings = false; shelf.inspecting = nil }
            if name.hasPrefix("deleteCancel") { shelf.resolveDeletion(plan,confirm:false) }
            if name == "deleteOtherSave" {
                // Apply a concurrent explicit edit without querying system motion preferences.
                shelf.pendingDeletion = nil
                shelf.library.delete(x.id)
            }
        }
        let delayed = name.hasSuffix("Delayed")
        let inPublisher = name.hasSuffix("Clear")
        if !delayed && !inPublisher { changeContext() }
        if duringSave { gate.signal() }
        try await drain(writer, shelf)
        if delayed { changeContext() }
        armed = true
        let scheduled = delay != nil
        delay?()
        delay = nil
        let postCommit = ["normal","copy","foreground","membership","termination","pid","focusUp","membershipUp"]
        var expected = all
        if postCommit.contains(name) || delayed {
            precondition(board.writes == 1 && shelf.revision == 10 && saveCalls == 2)
            expected.stack = [x.id]
            precondition(scheduled == (name != "copy"))
            if delayed || name == "copy" {
                precondition(posts.isEmpty && notices == (delayed ? [] : [.copyOnly]) && polls == 0)
            } else if name == "normal" {
                precondition(posts == [true,false] && notices == [.attempted] && polls == 4)
            } else if name.hasSuffix("Up") {
                precondition(posts == [true] && notices == [.interrupted] && polls == 4)
            } else {
                precondition(posts.isEmpty && polls == 2)
                precondition(notices == (name == "membership" ? [.unverified] : [.canceled]))
            }
        } else {
            precondition(posts.isEmpty && !scheduled && notices.isEmpty && board.writes == 0)
            precondition(board.clears == (name == "deleteAfterClear" ? 1 : 0) && shelf.revision == 0)
            precondition(shelf.open == (name != "closed"))
            if name == "deleteOtherSave" { expected.delete(x.id) }
            precondition(shelf.library == expected)
            if invalid { precondition(shelf.copyFailure == .changed) }
            else if name == "deleteAfterClear" { precondition(shelf.copyFailure == .interrupted) }
            else { precondition(shelf.copyFailure == nil) }
            if duringSave || inPublisher {
                precondition(saveCalls == 3 && sawDequeue)
            } else {
                precondition(saveCalls == 1 && !sawDequeue)
            }
            if name == "deleteRollbackSave" {
                precondition(shelf.paused && shelf.storageProblem != nil && writer.committed.library.stack == [x.id])
                precondition(shelf.terminationReply(saved:writer.committed) { false } == .terminateCancel)
                shelf.resolveDeletion(plan,confirm:false)
                shelf.retryStorage()
                try await drain(writer, shelf)
                precondition(saveCalls == 4 && board.writes == 0)
            }
            precondition(writer.committed.library == expected && shelf.storageProblem == nil)
            if name.contains("Retry") {
                if invalid { board.revision = 9; shelf.copyFailure = nil }
                else { shelf.resolveDeletion(plan,confirm:false) }
                shelf.use(y,paste:false)
                try await drain(writer, shelf)
                expected.stack = [x.id]
                precondition(!shelf.open && board.writes == 1 && delay == nil && posts.isEmpty)
            }
        }
        precondition(shelf.library == expected && writer.committed.library == expected && NSApp == nil)
        return writer.committed
    }
}
