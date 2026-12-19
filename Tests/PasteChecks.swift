import AppKit
import CryptoKit

// In-memory board, unbound items, scripted permission and inert event closures.
// Drive the real Shelf.use, asynchronous preparation, writer and compensation.
private final class Board: CopyDestination {
    var changeCount = 11
    var clears = 0, writes = 0, inspections = 0
    var item: NSPasteboardItem?
    var beforeClear: (() -> Void)?
    var afterClear: (() -> Void)?
    var onWrite: (() -> Void)?
    var inspect: ((Int) -> Void)?
    var refuse = false, wrongIndex = false

    func compete() {
        changeCount += 1
        item = NSPasteboardItem()
    }
    func prepareForNewContents(with options: NSPasteboard.ContentsOptions) -> Int {
        precondition(options == .currentHostOnly)
        beforeClear?()
        item = nil
        clears += 1
        changeCount += 1
        let issued = changeCount
        afterClear?()
        return issued
    }
    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool {
        precondition(objects.count == 1 && clears == writes + 1)
        writes += 1
        guard !refuse else { return false }
        item = objects[0] as? NSPasteboardItem
        onWrite?()
        return true
    }
    func isFirst(_ candidate: NSPasteboardItem) -> Bool {
        inspections += 1
        inspect?(inspections)
        return !wrongIndex && item === candidate
    }
}

private final class Destination {
    var pid: pid_t = 9
    var alive = true, front = true, grant = true
    var failedEvent: Bool?
    var made = [Bool](), attempts = [Bool]()
    var ignoresShortcut = false
    var actions = 0
    var constructed: (() -> Void)?
    var afterDown: (() -> Void)?
    var atPreflight: (() -> Void)?
    var queued = [() -> Void]()
    var notices = [PasteNotice]()
    func target() -> PasteTarget {
        PasteTarget(pid: pid, ownPID: 7, livePID: { self.alive ? self.pid : nil },
                    frontmost: { self.front }, permitted: { self.atPreflight?(); return self.grant }, make: { down, captured in
            guard down != self.failedEvent else { return nil }
            self.made.append(down)
            if !down { self.constructed?() }
            return {
                precondition(self.made.suffix(2) == [true,false])
                precondition(self.pid == captured && captured == 9 && self.front && self.alive && self.grant)
                self.attempts.append(down)
                if !down && !self.ignoresShortcut { self.actions += 1 }
                if down { self.afterDown?() }
            }
        })
    }
    func fire() {
        let pending = queued
        queued = []
        for action in pending { action() }
    }
}

// A completed save does not imply that the queue has released its closure.
// Measure fixture teardown separately. Never retry an open or unlock a live store.
@MainActor enum FixtureRelease {
    private static weak var store: HistoryStore?
    private static weak var writer: HistoryWriter?
    private static weak var lock: FileHandle?
    private static weak var shelf: Shelf?

    static func track(_ owner: HistoryStore, _ worker: HistoryWriter, _ model: Shelf) {
        store = owner
        writer = worker
        lock = worker.reviewLock
        shelf = model
    }

    static func drain(_ name: String) {
        let finished = DispatchSemaphore(value: 0)
        HistoryWriter.queue.async { finished.signal() }
        precondition(finished.wait(timeout: .now() + 5) == .success, "Writer stalled in " + name)
        precondition(store == nil && writer == nil && lock == nil && shelf == nil,
                     "Fixture still retained in " + name)
    }

    static func directory() -> URL {
        let path = ProcessInfo.processInfo.environment["TMPDIR"]!
        return URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(UUID().uuidString)
    }
}

@MainActor enum PasteChecks {
    private static let key = SymmetricKey(data: Data(repeating: 0x65, count: 32))

    static func run() async throws {
        precondition(NSApp == nil)
        checkReturnHelp()
        checkAccessCallbacks()
        print("PASS demo guard, rapid reopen, navigation, storage recovery and nested permission callbacks")
        let scenarios = [
            "requestDenied","requestPending","requestEffective","requestFalseAvailable","requestReopen","requestDowngrade",
            "slowDismiss","denyDismiss","reopenDismiss","changeDismiss","revokeDismiss","ineffective",
            "modeReturn","modeDoubleClick","plainMode","modePending",
            "normal","explicitCopy","history","plain","badItem","stale","jump","lostAfterClear",
            "refused","competingWrite","wrongIndex","duringMembership","otherItem","beforeDelay",
            "initialDenial","lateGrant","earlyRevocation","lateRevocation","lostFocus","terminated",
            "pidChanged","self","invalidPID","missingDown","missingUp","permissionDuringMake",
            "revisionDuringMake","permissionDuringMembership","revokeBetween","replaceBetween",
            "switchBetween","terminateBetween","pidBetween","storageBetween","quitBetween",
            "reopenCloseBetween",
            "reopen","reopenClose","overlap","overlapCopy","storage","quitting","saveError",
            "rollbackError","editDuringSave","arrivalDuringSave","deleteDuringSave","capacityHold",
            "plainCopy","png","historyRefused","duringPreflight","unboundDuringDelay",
            "reopenPreparing","reopenDuringSave","retryRefused","overlapDenied"
        ]
        for scenario in scenarios {
            let directory = FixtureRelease.directory()
            let expected = try await exercise(scenario, directory: directory)
            FixtureRelease.drain(scenario)
            let reopened = try HistoryStore(directory: directory) { create in
                precondition(!create)
                return key
            }
            precondition(reopened.saved == expected && NSApp == nil)
            if scenario == "normal" {
                // Teardown synchronization cannot bypass another live owner's lock.
                FixtureRelease.drain(scenario)
                try withExtendedLifetime(reopened) {
                    do {
                        _ = try HistoryStore(directory: directory) { _ in key }
                        fatalError("Concurrent open succeeded")
                    } catch HistoryError.busy {}
                }
                precondition(reopened.saved == expected)
            }
            print("PASS",scenario)
        }
        for count in [-1,Int.max] {
            let board = Board()
            board.changeCount = count
            guard case .failure(.changed) = Clipboard.write(NSPasteboardItem(), to: board, startingAt: count)
            else { fatalError("Invalid counter accepted") }
            precondition(board.clears == 0 && board.writes == 0)
        }
        print("PASS invalid counters")
        // A receiver may act on either edge. Model arbitrary delivery of the
        // attempted halves, without assuming macOS accepted a particular event.
        var models = 0
        for attempts in [[true], [true,false]] {
            for actOnDown in [false,true] {
                for mask in 0..<(1 << attempts.count) {
                    var held = false, actions = 0
                    for (i,down) in attempts.enumerated() where mask & (1 << i) != 0 {
                        if (actOnDown && down) || (!actOnDown && !down && held) { actions += 1 }
                        held = down
                    }
                    precondition(held == (mask == 1))
                    precondition(actions == ((actOnDown ? mask & 1 == 1 : mask == 3) ? 1 : 0))
                    models += 1
                }
            }
        }
        precondition(models == 12)
        print("PASS 12 hypothetical receiver cases")
        try await LifecycleChecks.run()
        print("Passed",scenarios.count,"publication reopens, live lock exclusion and two invalid counters")
    }

    private static func checkReturnHelp() {
        let shelf = Shelf(), dest = Destination()
        var checks = 0
        dest.atPreflight = { checks += 1 }
        dest.front = false
        dest.grant = false
        shelf.openFixture(dest.target())
        precondition(!shelf.canPaste && shelf.returnHelp == "Open the shelf while your destination app is active.")
        precondition(checks == 0)

        dest.front = true
        shelf.openFixture(dest.target())
        dest.grant = true
        precondition(!shelf.canPaste && shelf.returnHelp ==
            "Automatic paste is unavailable for this opening. Copy the clip, then press ⌘V in the destination app.")
        precondition(checks == 1)

        shelf.openFixture(dest.target())
        precondition(shelf.canPaste && shelf.returnHelp.contains("attempts ⌘V"))
        precondition(checks == 2 && dest.made.isEmpty)

        shelf.enableAutomaticPasteFixture(preflight: { fatalError("Outside Settings") }, request: { fatalError() })
        shelf.settings = true
        shelf.enableAutomaticPaste(preflight: { fatalError("Demo preflight") }, request: { fatalError("Demo request") })
        precondition(shelf.demo && shelf.pasteAccessMessage == nil)
        shelf.enableAutomaticPasteFixture(preflight: { dest.grant }, request: { fatalError("Already available") })
        precondition(shelf.canPaste && shelf.pasteAccessMessage != nil)
        dest.grant = false
        shelf.enableAutomaticPasteFixture(preflight: { dest.grant }, request: { false })
        precondition(!shelf.canPaste && dest.made.isEmpty)
        shelf.settings = false
        precondition(shelf.pasteAccessMessage == nil)
    }

    private static func checkAccessCallbacks() {
        let shelf = Shelf()
        shelf.openFixture(.permissionRequired)
        shelf.settings = true
        func nested() {
            shelf.enableAutomaticPasteFixture(preflight: { fatalError("Nested preflight") },
                                              request: { fatalError("Nested request") })
        }
        var checks = 0
        shelf.enableAutomaticPasteFixture(preflight: {
            nested()
            checks += 1
            return false
        }, request: { nested(); return false })
        precondition(checks == 2 && shelf.pasteAccessMessage != nil)
        var finish: (() -> Void)?
        shelf.testDismiss = { finish = $0 }
        shelf.hide()
        precondition(finish != nil && shelf.pasteAccessMessage == nil)
        shelf.openFixture(.permissionRequired)
        finish?()
        precondition(shelf.settings && shelf.pasteAccessMessage == nil)

        func navigate() {
            shelf.settings = false
            shelf.settings = true
        }
        shelf.enableAutomaticPasteFixture(preflight: { navigate(); return false },
                                          request: { fatalError("Request after navigation") })
        shelf.enableAutomaticPasteFixture(preflight: { false }, request: { navigate(); return true })
        precondition(shelf.pasteAccessMessage == nil)
        shelf.enableAutomaticPasteFixture(preflight: { false }, request: {
            shelf.hide()
            shelf.openFixture(.permissionRequired)
            nested()
            return true
        })
        precondition(!shelf.canPaste && shelf.pasteAccessMessage == nil)
        shelf.enableAutomaticPasteFixture(preflight: { true }, request: { fatalError() })
        precondition(!shelf.canPaste && shelf.pasteAccessMessage != nil)
        shelf.storageProblem = "Test failure"
        precondition(shelf.pasteAccessMessage == nil)
        nested() // Settings is hidden even though its flag remains set.
        shelf.storageProblem = nil
        precondition(shelf.settings && shelf.pasteAccessMessage == nil)

        var interruptions = 0
        func interrupt() {
            interruptions += 1
            shelf.storageProblem = "Test failure"
            shelf.storageProblem = nil
        }
        shelf.enableAutomaticPasteFixture(preflight: { interrupt(); return false },
                                          request: { fatalError("Request after storage failure") })
        precondition(interruptions == 1 && shelf.pasteAccessMessage == nil)
        var polls = 0
        shelf.enableAutomaticPasteFixture(preflight: { polls += 1; return false },
                                          request: { interrupt(); return true })
        precondition(interruptions == 2 && polls == 1 && shelf.pasteAccessMessage == nil)
        polls = 0
        shelf.enableAutomaticPasteFixture(preflight: {
            polls += 1
            if polls == 2 { interrupt(); return true }
            return false
        }, request: { true })
        precondition(interruptions == 3 && polls == 2 && shelf.pasteAccessMessage == nil)
        shelf.enableAutomaticPasteFixture(preflight: { true }, request: { fatalError() })
        precondition(!shelf.canPaste && shelf.pasteAccessMessage != nil)
        shelf.openFixture(.permissionRequired)
        precondition(shelf.pasteAccessMessage == nil)
    }

    private static func exercise(_ name: String, directory: URL) async throws -> Snapshot {
        let shelf = Shelf(), board = Board(), dest = Destination()
        precondition(shelf.demo && NSApp == nil)
        let a = Clip(text:"First",source:"Unknown")
        var b = Clip(text:"Second",rich:name == "badItem" ? Data() : Data("{\\rtf1 Second}".utf8),
                     source:"Mock",reportedAppV1:"org.fixture.mock",board:"Fiction")
        if name == "png" {
            let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:2,pixelsHigh:2,bitsPerSample:8,
                samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:8,bitsPerPixel:32)!
            rep.bitmapData!.initialize(repeating:100,count:16)
            b.image = rep.representation(using:.png,properties:[:])!
            b.text = ""
            b.rich = nil
        }
        let c = Clip(text:"Third",source:"Unknown")
        let initial = Library(clips:[a,b,c],stack:[c.id,b.id,a.id])
        var expected = initial
        var calls = 0
        let store = try HistoryStore(directory:directory,space:{ _ in
            calls += 1
            return (name == "saveError" && calls == 2 || name == "rollbackError" && calls == 3) ? 0 : 1 << 20
        }) { _ in key }
        try store.save(Snapshot(library:initial,hours:24))
        let writer = HistoryWriter(store)
        FixtureRelease.track(store, writer, shelf)
        shelf.library = initial
        shelf.tab = name.hasPrefix("history") ? "History" : "Stack"
        shelf.attachFixture(writer)
        shelf.testDestination = board
        let start = DispatchTime.now()
        var clock = start
        var dismissal: (() -> Void)?
        var decisions = [PasteNotice]()
        shelf.testDecision = { decisions.append($0) }
        shelf.testNow = { clock }
        if name.hasSuffix("Dismiss") { shelf.testDismiss = { dismissal = $0 } }
        shelf.testDelay = { deadline, action in
            precondition(deadline == (name.hasSuffix("Dismiss") ? clock + 0.05 : start + 0.22))
            dest.queued.append(action)
        }
        dest.ignoresShortcut = name == "ineffective"
        shelf.testNotice = { dest.notices.append($0) }
        shelf.paused = false
        let requesting = name.hasPrefix("request")
        let downgrade = name == "requestDowngrade"
        if (requesting && !downgrade) || ["initialDenial","lateGrant","denyDismiss"].contains(name) { dest.grant = false }
        if name == "invalidPID" { dest.pid = -1 }
        if name == "self" { dest.pid = 7 }
        let manual = ["modeReturn","modeDoubleClick","plainMode"].contains(name)
        if name == "modeReturn" {
            shelf.copyOnly = true
            dest.atPreflight = { fatalError("Copy Only checked access on opening") }
        }
        shelf.openFixture(dest.target())
        if manual {
            if name != "modeReturn" { precondition(shelf.canPaste) }
            dest.atPreflight = { fatalError("Copy Only checked destination access") }
            shelf.settings = true
            shelf.copyOnly = true
            shelf.enableAutomaticPasteFixture(preflight: { fatalError("Copy Only preflight") },
                                              request: { fatalError("Copy Only request") })
            precondition(!shelf.canPaste && shelf.returnHelp.contains("Copy Only is on"))
            precondition(shelf.pasteAccessMessage == nil)
            shelf.settings = false
        }
        var requests = 0
        if requesting {
            shelf.settings = true
            precondition(shelf.canPaste == downgrade)
            dest.grant = false
            var checks = 0
            shelf.enableAutomaticPasteFixture(preflight: {
                checks += 1
                return dest.grant
            }, request: {
                precondition(checks == 1)
                requests += 1
                dest.grant = downgrade || name == "requestEffective" || name == "requestFalseAvailable"
                return name != "requestDenied" && name != "requestFalseAvailable"
            })
            precondition(checks == 2 && requests == 1 && !shelf.canPaste)
            precondition(shelf.returnHelp == PasteTarget.permissionRequired.help)
            if !dest.grant { precondition(shelf.pasteAccessMessage == shelf.returnHelp) }
            precondition(shelf.pasteAccessMessage?.contains("⌘V") == !dest.grant)
            precondition(board.clears == 0 && dest.queued.isEmpty && dest.made.isEmpty)
            shelf.settings = false
            if name == "requestReopen" {
                dest.grant = true
                shelf.openFixture(dest.target())
                precondition(dest.made.isEmpty && dest.queued.isEmpty && board.clears == 0)
            }
        }
        let copyOnly = manual || (requesting && name != "requestReopen") ||
            ["initialDenial","lateGrant","denyDismiss","self","invalidPID"].contains(name)
        precondition(shelf.returnAction == (copyOnly ? "Return · Copy only" : "Return · Attempt paste"))
        if name == "lateGrant" { dest.grant = true }
        if name == "earlyRevocation" { dest.grant = false }
        if name == "capacityHold" {
            shelf.admit(Clip(text:"Fiction",source:"Unknown"),available:0)
            precondition(shelf.paused && shelf.capacityNotice != nil)
        }
        func drain() async throws {
            for _ in 0..<3000 {
                if !shelf.preparingCopy && !writer.saving { return }
                try await Task.sleep(nanoseconds:1_000_000)
            }
            fatalError("Writer timed out")
        }
        var checkpoint: Data?
        switch name {
        case "jump": board.beforeClear = { [unowned board] in board.compete() }
        case "lostAfterClear": board.afterClear = { [unowned board] in board.compete() }
        case "refused","rollbackError","historyRefused","retryRefused":
            board.refuse = true
            if name == "refused" {
                board.beforeClear = {
                    checkpoint = try? HistoryStore.readSealed(directory.appendingPathComponent("History.sealed"))
                }
            }
        case "competingWrite": board.onWrite = { [unowned board] in board.compete() }
        case "wrongIndex": board.wrongIndex = true
        case "duringMembership": board.inspect = { [unowned board] _ in board.compete() }
        case "otherItem": board.onWrite = { [unowned board] in board.item = NSPasteboardItem() }
        default: break
        }
        // Hold only this test writer until the edit has occurred, before completion.
        let concurrent = name.hasSuffix("DuringSave")
        let gate = DispatchSemaphore(value:0)
        if concurrent {
            HistoryWriter.queue.async { precondition(gate.wait(timeout:.now()+8) == .success) }
        }
        let useReturn = name == "modeReturn" || requesting || ["initialDenial","lateGrant","normal","slowDismiss","ineffective"].contains(name)
        if useReturn {
            shelf.selected = b.id
            let handled = shelf.handleReturn()
            precondition(handled)
        } else {
            shelf.use(b,paste:!["explicitCopy","plainCopy"].contains(name),plain:name.hasPrefix("plain"))
        }
        if name == "reopenPreparing" {
            shelf.openFixture(dest.target())
            shelf.message = "New request"
        }
        if name == "stale" { board.compete() }
        if concurrent {
            for _ in 0..<3000 {
                if writer.saving { break }
                try await Task.sleep(nanoseconds:1_000_000)
            }
            precondition(writer.saving && shelf.preparingCopy)
            switch name {
            case "reopenDuringSave":
                shelf.openFixture(dest.target())
                shelf.message = "New request"
            case "editDuringSave": expected.clips[1].title = "Fictional edit"
            case "arrivalDuringSave": expected.add(Clip(text:"Arrival",source:"Unknown"))
            default: expected.delete(a.id)
            }
            shelf.library = expected
            gate.signal()
        }
        try await drain()
        let early = ["badItem","stale","saveError","reopenPreparing"]
        let interrupted = ["jump","lostAfterClear","competingWrite","wrongIndex","duringMembership","otherItem"]
        let refused = ["refused","rollbackError","historyRefused","retryRefused"]
        if concurrent || early.contains(name) || interrupted.contains(name) || refused.contains(name) {
            precondition(shelf.open && dest.queued.isEmpty && dest.attempts.isEmpty && dest.notices.isEmpty)
            precondition(shelf.library == expected && shelf.revision == 0)
            if concurrent || early.contains(name) { precondition(board.clears == 0 && board.writes == 0) }
            if name == "jump" || name == "lostAfterClear" { precondition(board.clears == 1 && board.writes == 0) }
            if name == "badItem" { precondition(shelf.copyFailure == .invalid) }
            if name == "stale" { precondition(shelf.copyFailure == .changed) }
            if interrupted.contains(name) {
                precondition(shelf.copyFailure == .interrupted && shelf.copyFailure!.explanation.contains("lost"))
                if !["jump","lostAfterClear"].contains(name) { precondition(board.writes == 1) }
            }
            if refused.contains(name) {
                precondition(shelf.copyFailure == .writeFailed && shelf.copyFailure!.explanation.contains("lost"))
                precondition(board.writes == 1 && board.item == nil)
            }
            if name == "refused" {
                // Probe the encrypted state between durable dequeue and failed publication.
                let probe = directory.appendingPathComponent("checkpoint")
                try FileManager.default.createDirectory(at:probe,withIntermediateDirectories:false,
                                                       attributes:[.posixPermissions:0o700])
                try HistoryStore.writeExclusive(checkpoint!,to:probe.appendingPathComponent("History.sealed"))
                let replay = try HistoryStore(directory:probe) { create in precondition(!create); return key }
                precondition(replay.saved.library.stack == [c.id,a.id] && replay.saved.library.clips == initial.clips)
            }
            if name == "retryRefused" {
                board.refuse = false
                shelf.use(b,paste:false)
                precondition(!shelf.preparingCopy && board.clears == 1)
                shelf.copyFailure = nil
                shelf.use(b,paste:false)
                try await drain()
                expected.stack.removeAll { $0 == b.id }
                precondition(!shelf.open && board.clears == 2 && board.writes == 2 && dest.queued.isEmpty)
            }
            if name == "reopenPreparing" || name == "reopenDuringSave" {
                precondition(shelf.message == "New request")
            }
            if name == "rollbackError" || name == "saveError" {
                precondition(shelf.paused && shelf.storageProblem != nil)
                precondition(writer.committed.library.stack == (name == "rollbackError" ? [c.id,a.id] : initial.stack))
                shelf.retryStorage()
                try await drain()
            }
        } else {
            if name != "history" { expected.stack.removeAll { $0 == b.id } }
            precondition(shelf.library == expected && !shelf.open && shelf.copyFailure == nil)
            precondition(board.writes == 1 && shelf.revision == 12)
            if name == "png" {
                precondition(board.item?.data(forType:.png) == b.image && board.item?.types == [.png])
            } else {
                precondition(board.item?.string(forType:.string) == b.text)
            }
            precondition(board.item?.data(forType:.rtf) == (name.hasPrefix("plain") ? nil : b.rich))
            if name.hasSuffix("Dismiss") {
                precondition(dismissal != nil && dest.queued.isEmpty && dest.made.isEmpty && decisions.isEmpty)
                precondition(dest.notices.isEmpty && !shelf.open && board.writes == 1)
                clock = start + 0.7
                if name == "reopenDismiss" { shelf.openFixture(dest.target()) }
                if name == "changeDismiss" { board.compete() }
                if name == "revokeDismiss" { dest.grant = false }
                dismissal?()
                dismissal?()
                dismissal = nil
                shelf.testDismiss = nil
            }
            let prior = dest.queued.count
            switch name {
            case "modePending":
                dest.atPreflight = { fatalError("Canceled paste checked access") }
                shelf.copyOnly = true
            case "beforeDelay": board.compete()
            case "lateRevocation": dest.grant = false
            case "duringPreflight": dest.atPreflight = { [unowned board] in board.compete() }
            case "unboundDuringDelay": board.wrongIndex = true
            case "lostFocus": dest.front = false
            case "terminated": dest.alive = false
            case "pidChanged": dest.pid = 12
            case "missingDown": dest.failedEvent = true
            case "missingUp": dest.failedEvent = false
            case "permissionDuringMake": dest.constructed = { [unowned dest] in dest.grant = false }
            case "revisionDuringMake": dest.constructed = { board.compete() }
            case "permissionDuringMembership":
                board.inspect = { n in if n == 3 { dest.grant = false } }
            case "revokeBetween": dest.afterDown = { [unowned dest] in dest.grant = false }
            case "replaceBetween": dest.afterDown = { board.compete() }
            case "switchBetween": dest.afterDown = { [unowned dest] in dest.front = false }
            case "terminateBetween": dest.afterDown = { [unowned dest] in dest.alive = false }
            case "pidBetween": dest.afterDown = { [unowned dest] in dest.pid = 12 }
            case "storageBetween": dest.afterDown = { [unowned shelf] in shelf.storageProblem = "Test" }
            case "quitBetween": dest.afterDown = { [unowned shelf] in shelf.setQuittingForTest(true) }
            case "reopenCloseBetween":
                dest.afterDown = { [unowned shelf, unowned dest] in
                    shelf.openFixture(dest.target())
                    shelf.hide()
                    precondition(!shelf.open)
                }
            case "reopen","reopenClose","overlap","overlapCopy","overlapDenied":
                if name == "overlapDenied" { dest.grant = false }
                shelf.openFixture(dest.target())
                if name == "reopenClose" { shelf.hide() }
                if name.hasPrefix("overlap") {
                    shelf.use(a,paste:name != "overlapCopy")
                    try await drain()
                    expected.stack.removeAll { $0 == a.id }
                    precondition(shelf.revision == 13 && board.writes == 2)
                }
            case "storage": shelf.storageProblem = "Test"
            case "quitting": shelf.setQuittingForTest(true)
            default: break
            }
            let duplicate = name == "slowDismiss" ? dest.queued.first : nil
            dest.fire()
            duplicate?()
            let denied = copyOnly || ["earlyRevocation","revokeDismiss","reopenDismiss"].contains(name)
            precondition(prior == (denied || ["explicitCopy","plainCopy"].contains(name) ? 0 : 1))
            if name.hasSuffix("Between") {
                precondition(dest.attempts == [true] && dest.made == [true,false])
                precondition(decisions == [.interrupted])
                let suppress = name == "quitBetween" || name == "reopenCloseBetween"
                precondition(dest.notices == (suppress ? [] : [.interrupted]))
                precondition(dest.queued.isEmpty)
            } else if ["normal","history","plain","overlap","capacityHold","png","slowDismiss","ineffective","requestReopen"].contains(name) {
                precondition(dest.attempts == [true,false] && dest.notices == [.attempted])
                precondition(dest.actions == (name == "ineffective" ? 0 : 1))
                precondition(decisions == (name == "overlap" ? [.canceled,.attempted] : [.attempted]))
            } else {
                precondition(dest.attempts.isEmpty)
                if ["modePending","reopen","reopenClose","reopenDismiss","quitting"].contains(name) {
                    precondition(decisions == [.canceled] && dest.notices.isEmpty && dest.made.isEmpty)
                } else if copyOnly || ["explicitCopy","plainCopy","overlapCopy","overlapDenied"].contains(name) {
                    precondition(dest.notices == [.copyOnly] && dest.made.isEmpty)
                    precondition(decisions == (name.hasPrefix("overlap") ? [.copyOnly,.canceled] : [.copyOnly]))
                } else {
                    let changed = ["beforeDelay","revisionDuringMake","duringPreflight","unboundDuringDelay","changeDismiss"]
                    precondition(dest.notices == (changed.contains(name) ? [.unverified] : [.canceled]))
                    precondition(decisions == dest.notices)
                }
            }
            if manual {
                shelf.copyOnly = false
                precondition(!shelf.canPaste)
                dest.atPreflight = nil
                shelf.openFixture(dest.target())
                precondition(shelf.canPaste)
            }
            if name == "capacityHold" { precondition(shelf.paused && shelf.capacityNotice != nil) }
            shelf.storageProblem = nil
            shelf.setQuittingForTest(false)
        }
        precondition(shelf.storageProblem == nil && shelf.library == expected && writer.committed.library == expected)
        precondition(!shelf.preparingCopy && !writer.saving && NSApp == nil)
        return Snapshot(library:expected,hours:24)
    }
}
