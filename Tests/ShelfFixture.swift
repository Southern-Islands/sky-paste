import SwiftUI
import CryptoKit

#if !SHELF_TEST || !SHELF_GUI_FIXTURE
#error("The focused fixture requires both test flags")
#endif

struct MockPasteboard {
    mutating func write(_ clip: Clip, plain: Bool, paste: Bool) -> Bool {
        preconditionFailure("Unexpected clipboard command")
    }
}

final class FixtureChooser {
    var response: NSApplication.ModalResponse = .cancel
    var duringModal: () -> Void = {}
    var selection = ["org.example.Fictional_helper"]
    private(set) var calls = 0
    private(set) var reads = 0
    var urls: [String] {
        reads += 1
        return selection
    }
    func runModal() -> NSApplication.ModalResponse {
        calls += 1
        duringModal()
        return response
    }
}

final class FixturePreferences: PreferenceStore {
    private(set) var value = ""
    private(set) var writes = 0
    func string(forKey key: String) -> String? {
        precondition(key == "ignored")
        return value
    }
    func set(_ newValue: Any?, forKey key: String) {
        guard key == "ignored", let next = newValue as? String else { preconditionFailure() }
        writes += 1
        value = next
    }
    func bool(forKey key: String) -> Bool { preconditionFailure() }
    func removeObject(forKey key: String) { preconditionFailure() }
}

@MainActor final class ShelfFixture {
    let shelf = Shelf()
    let preferences = FixturePreferences()
    let writer: HistoryWriter
    let directory: URL
    let key = SymmetricKey(size: .bits256)

    init(space: @escaping (URL) throws -> Int = HistoryStore.freeBytes) throws {
        var path = Array("/private/tmp/SkyShelf.XXXXXXXX".utf8CString)
        guard mkdtemp(&path) != nil else { throw HistoryError.unavailable }
        directory = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        let testKey = key
        writer = try HistoryWriter(HistoryStore(directory: directory, space: space) { create in
            precondition(create)
            return testKey
        })
        shelf.attachFixture(writer)
        shelf.loadExclusions(from: preferences)
    }

    func chooser(loseWriteAccess: Bool) {
        let picker = shelf.fixtureChooser
        precondition(shelf.canEditExclusions)
        shelf.chooseExcludedApps() // cancel
        precondition(picker.calls == 1 && picker.reads == 0 && preferences.writes == 0)
        picker.response = .OK
        picker.duringModal = { [shelf] in
            if loseWriteAccess { shelf.enterReadOnlyFixture(.disk) }
        }
        shelf.chooseExcludedApps()
        picker.duringModal = {}
        precondition(picker.calls == 2)
        if loseWriteAccess {
            shelf.chooseExcludedApps() // already read-only
            precondition(picker.calls == 2 && picker.reads == 0 && preferences.writes == 0)
            precondition(shelf.ignored.isEmpty)
        } else {
            precondition(picker.reads == 1 && preferences.writes == 1)
            precondition(preferences.value == "org.example.Fictional_helper" && shelf.ignored == preferences.value)
            precondition(shelf.exclusionAdditions.map(\.identifier) == [preferences.value])
        }
    }

    func seed(at now: Date) {
        let kept = Clip(text: "Kept", source: "Fixture", date: now)
        let edge = Clip(text: "Boundary", source: "Fixture", date: now - 3595, board: "Pin")
        let old = Clip(text: "Older", source: "Fixture", date: now - 7200)
        shelf.library = Library(clips: [kept, edge, old], stack: [old.id, edge.id, kept.id])
    }

    func drain() async throws {
        for _ in 0..<500 where writer.saving { try await Task.sleep(for: .milliseconds(10)) }
        precondition(!writer.saving)
    }

    func verifyDisk() async throws {
        try await drain()
        let expected = Snapshot(library: shelf.library, hours: shelf.hours)
        precondition(!writer.saving && shelf.storageProblem == nil && writer.committed == expected)
        let bytes = try HistoryStore.readSealed(directory.appendingPathComponent("History.sealed"))
        let actual = try HistoryStore.authenticate(bytes, with: key)
        precondition(actual == expected)
    }
}

#if FIXTURE_HEADLESS
@main enum FixtureChecks {
    @MainActor static func checkChooserUndo(_ shelf: Shelf) {
        let picker = shelf.fixtureChooser
        let warning = "Fictional capacity warning"
        guard let added = shelf.exclusionAdditions.first else { preconditionFailure() }
        shelf.undoExclusionAdd(added)
        precondition(shelf.ignored.isEmpty && shelf.chooserFeedback == nil && shelf.message.isEmpty)

        // A mixed chooser result can include a duplicate with different casing.
        shelf.addExclusions(["org.example.Other", added.identifier])
        picker.selection = [added.identifier.uppercased(), "org.example.other", "invalid id"]
        shelf.capacityNotice = warning
        shelf.chooseExcludedApps()
        precondition(shelf.inlineChooserFeedback == "Not added: Fixture is already excluded; Fixture is already excluded; Fixture has no usable bundle ID.")
        guard let other = shelf.exclusionAdditions.first,
              let latest = shelf.exclusionAdditions.last else { preconditionFailure() }
        shelf.undoExclusionAdd(latest)
        let remaining = "Not added: Fixture is already excluded; Fixture has no usable bundle ID."
        precondition(shelf.ignored == other.identifier && shelf.inlineChooserFeedback == remaining)
        precondition(shelf.message == remaining && shelf.capacityNotice == warning)
        shelf.message = "Unrelated status"
        shelf.undoExclusionAdd(other)
        precondition(shelf.ignored.isEmpty && shelf.capacityNotice == warning)
        precondition(shelf.inlineChooserFeedback == "Not added: Fixture has no usable bundle ID.")
        shelf.capacityNotice = nil
        precondition(shelf.message == "Unrelated status")
        picker.selection = [added.identifier]
    }

    @MainActor static func continuity() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // Change the injected capacity only while the serial writer is idle.
        final class Space { var bytes = 1 << 24 }
        let space = Space()
        let test = try ShelfFixture(space: { _ in space.bytes })
        test.seed(at: now)
        let later = Clip(text: "During retry", source: "Fixture", date: now - 3594, board: "Pin")
        test.shelf.library.clips.insert(later, at: 1)
        test.shelf.library.stack.append(later.id)
        try await test.verifyDisk()
        let s = test.shelf
        let original = s.library
        let file = test.directory.appendingPathComponent("History.sealed")
        let before = try HistoryStore.readSealed(file)
        var prompt = RetentionPrompt()
        prompt.select(0, on: s, now: now)
        guard let shown = prompt.proposal else { preconditionFailure() }
        space.bytes = 0
        prompt.apply(shown, on: s, now: now)
        try await test.drain()
        let after = try HistoryStore.readSealed(file)
        precondition(s.storageProblem != nil && !s.canEditExclusions && s.paused && before == after)
        precondition(s.terminationReply(saved: test.writer.committed, confirmDiscard: { false }) == .terminateCancel)
        precondition(s.hours == 1 && s.library.clips == Array(original.clips.prefix(3)))
        s.expire(now: now + 5)
        precondition(s.library.stack == [original.clips[0].id, later.id] && !test.writer.saving)
        space.bytes = 1 << 24
        s.retryStorage()
        // No yield: the retry has captured the earlier snapshot, but its
        // main-queue completion cannot have cleared the storage error yet.
        precondition(test.writer.saving && s.storageProblem != nil)
        s.expire(now: now + 6)
        try await test.verifyDisk()
        precondition(s.canEditExclusions && s.paused && s.library.clips == [original.clips[0]])
        precondition(s.library.stack == [original.clips[0].id])
        print("PASS failed retention write preserves bytes, blocks quit without consent and retries latest expiry")

        let guarded = try ShelfFixture()
        guarded.seed(at: now)
        try await guarded.verifyDisk()
        let locked = guarded.shelf
        let saved = guarded.writer.committed
        prompt.select(0, on: locked, now: now)
        guard let pending = prompt.proposal else { preconditionFailure() }
        locked.enterReadOnlyFixture(.disk)
        prompt.apply(pending, on: locked, now: now)
        precondition(prompt.proposal == nil)
        precondition(locked.hours == saved.hours && locked.library == saved.library && !guarded.writer.saving)
        try await guarded.verifyDisk()
        print("PASS read-only transition while retention approval is pending")

        for duration in [168, Retention.year, Retention.unlimited] {
            let boundary = try ShelfFixture()
            let shelf = boundary.shelf
            shelf.hours = 1
            let pin = Clip(text: "Due", source: "Fixture", date: now - 3599, board: "Pin")
            let fresh = Clip(text: "Keep", source: "Fixture", date: now - 3598, board: "Keep")
            shelf.library = Library(clips: [fresh, pin], stack: [pin.id, fresh.id])
            try await boundary.verifyDisk()
            let index = Retention.index(of: duration)
            if Retention.requiresNewReader(duration) {
                prompt.select(index, on: shelf, now: now)
                guard let proposal = prompt.proposal else { preconditionFailure() }
                precondition(proposal.expiring == 0)
                prompt.apply(proposal, on: shelf, now: now + 1)
                precondition(prompt.countChanged && shelf.hours == 1 && !boundary.writer.saving)
                precondition(shelf.library.clips == [fresh, pin])
                prompt.select(index, on: shelf, now: now + 1)
                guard let refreshed = prompt.proposal else { preconditionFailure() }
                precondition(refreshed.expiring == 1)
                prompt.apply(refreshed, on: shelf, now: now + 1)
            } else {
                prompt.select(index, on: shelf, now: now + 1)
                guard let due = prompt.proposal else { preconditionFailure() }
                precondition(due.expiring == 1 && due.hours == duration)
                prompt.cancel(due)
                precondition(shelf.hours == 1 && shelf.library.clips == [fresh, pin] && !boundary.writer.saving)
                prompt.select(index, on: shelf, now: now + 1)
                guard let renewed = prompt.proposal else { preconditionFailure() }
                precondition(renewed.hours == duration && renewed.expiring == 1)
                prompt.apply(renewed, on: shelf, now: now + 1)
            }
            try await boundary.verifyDisk()
            precondition(shelf.hours == duration && shelf.library.clips == [fresh] && shelf.library.stack == [fresh.id])
            print("PASS extension to", Retention.label(duration), "respects old cutoff and preserves younger pin")
        }
    }

    @MainActor static func main() async throws {
        if CommandLine.arguments.dropFirst() == ["--continuity"] {
            try await continuity()
            precondition(NSApp == nil)
            return
        }
        let blocked = try ShelfFixture()
        blocked.shelf.open = true
        blocked.shelf.settings = true
        blocked.chooser(loseWriteAccess: true)
        let test = try ShelfFixture()
        test.shelf.open = true
        test.shelf.settings = true
        test.chooser(loseWriteAccess: false)
        let chooserShelf = test.shelf
        chooserShelf.capacityNotice = "Fictional capacity warning"
        chooserShelf.chooseExcludedApps() // same fictional identifier
        precondition(chooserShelf.inlineChooserFeedback == "Not added: Fixture is already excluded.")
        precondition(chooserShelf.exclusionAdditions.count == 1)
        precondition(chooserShelf.capacityNotice == "Fictional capacity warning" && test.preferences.writes == 1)
        chooserShelf.capacityNotice = nil
        precondition(chooserShelf.inlineChooserFeedback == nil && chooserShelf.message.contains("already excluded"))
        checkChooserUndo(chooserShelf)
        chooserShelf.fixtureChooser.response = .cancel
        chooserShelf.chooseExcludedApps()
        precondition(chooserShelf.chooserFeedback == nil && chooserShelf.message == "Unrelated status")
        chooserShelf.fixtureChooser.response = .OK
        let reads = chooserShelf.fixtureChooser.reads
        let writes = test.preferences.writes
        chooserShelf.fixtureChooser.duringModal = { [weak chooserShelf] in
            chooserShelf?.storageProblem = "Fixture unavailable"
            chooserShelf?.storageProblem = nil
        }
        chooserShelf.chooseExcludedApps()
        precondition(chooserShelf.canEditExclusions && chooserShelf.ignored.isEmpty)
        precondition(chooserShelf.fixtureChooser.reads == reads && test.preferences.writes == writes)
        precondition(chooserShelf.exclusionAdditions.isEmpty && chooserShelf.message == "Unrelated status")
        chooserShelf.fixtureChooser.duringModal = { [weak chooserShelf] in
            chooserShelf?.enterReadOnlyFixture(.disk)
            chooserShelf?.retryStorage()
        }
        chooserShelf.chooseExcludedApps()
        precondition(chooserShelf.canEditExclusions && chooserShelf.ignored.isEmpty)
        precondition(chooserShelf.fixtureChooser.reads == reads && test.preferences.writes == writes)
        precondition(chooserShelf.exclusionAdditions.isEmpty && chooserShelf.message == "Unrelated status")
        chooserShelf.fixtureChooser.duringModal = { [weak chooserShelf] in
            chooserShelf?.settings = false
            chooserShelf?.settings = true
        }
        chooserShelf.chooseExcludedApps()
        precondition(chooserShelf.fixtureChooser.reads == reads && test.preferences.writes == writes)
        precondition(chooserShelf.exclusionAdditions.isEmpty)
        chooserShelf.settings = false
        chooserShelf.open = false
        print("PASS chooser cancel, writable OK, read-only guards and concurrent capacity feedback")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        test.seed(at: now)
        try await test.verifyDisk()
        let s = test.shelf
        let original = s.library
        precondition(Retention.change(from: 24, toIndex: 0, library: original, now: now)
                     == .confirm(1, expiring: 1))
        precondition(original.expiringCount(hours: 1, now: now + 4) == 1)
        precondition(original.expiringCount(hours: 1, now: now + 5) == 2)
        let file = test.directory.appendingPathComponent("History.sealed")
        let before = try HistoryStore.readSealed(file)
        var prompt = RetentionPrompt()
        prompt.select(0, on: s, now: now)
        guard let shown = prompt.proposal else { preconditionFailure() }
        precondition(shown.hours == 1 && shown.expiring == 1)
        prompt.cancel(shown)
        prompt.apply(shown, on: s, now: now)
        precondition(prompt.proposal == nil && !prompt.countChanged)
        precondition(s.hours == 24 && s.library == original && !test.writer.saving)
        let cancelled = try HistoryStore.readSealed(file)
        precondition(cancelled == before)

        prompt.select(0, on: s, now: now)
        guard let first = prompt.proposal else { preconditionFailure() }
        precondition(first.hours == shown.hours && first.expiring == shown.expiring)
        prompt.cancel(shown)
        prompt.apply(shown, on: s, now: now)
        precondition(prompt.proposal == first && s.hours == 24 && s.library == original && !test.writer.saving)
        prompt.apply(first, on: s, now: now + 5)
        precondition(prompt.proposal == nil && prompt.countChanged)
        precondition(s.hours == 24 && s.library == original && !test.writer.saving)
        let rejected = try HistoryStore.readSealed(file)
        precondition(rejected == before)
        try await test.verifyDisk()
        print("PASS Cancel and stale Apply preserve retention, pins, Stack and sealed bytes")

        prompt.select(0, on: s, now: now + 5)
        guard let updated = prompt.proposal else { preconditionFailure() }
        precondition(updated.hours == 1 && updated.expiring == 2 && !prompt.countChanged)
        prompt.apply(updated, on: s, now: now + 5)
        precondition(s.hours == 1 && prompt.proposal == nil && !prompt.countChanged)
        precondition(s.library.clips == [original.clips[0]] && s.library.stack == [original.clips[0].id])
        try await test.verifyDisk()
        print("PASS refreshed confirmation removes two, cleans Stack and publishes encrypted snapshot")

        let stable = try ShelfFixture()
        stable.seed(at: now)
        try await stable.verifyDisk()
        let other = stable.shelf
        let kept = Array(other.library.clips.prefix(2))
        prompt.select(0, on: other, now: now)
        guard let current = prompt.proposal else { preconditionFailure() }
        precondition(current.hours == 1 && current.expiring == 1)
        prompt.apply(current, on: other, now: now + 4)
        precondition(other.hours == 1 && other.library.clips == kept)
        precondition(other.library.stack == [kept[1].id, kept[0].id])
        try await stable.verifyDisk()
        other.expire(now: now + 5)
        precondition(other.library.clips == [kept[0]] && other.library.stack == [kept[0].id])
        try await stable.verifyDisk()
        print("PASS unchanged count applies one, then ordinary expiry removes the boundary pin")

        prompt.select(Retention.index(of: Retention.unlimited), on: other, now: now + 5)
        guard let longer = prompt.proposal else { preconditionFailure() }
        precondition(longer.expiring == 0 && Retention.requiresNewReader(longer.hours))
        prompt.apply(longer, on: other, now: now + 6)
        precondition(other.hours == Retention.unlimited && other.library.clips == [kept[0]])
        try await stable.verifyDisk()
        print("PASS zero-removal warning and retention-only encrypted save")
        precondition(NSApp == nil)
    }
}
#endif

// No user input, Services, contextual menu or drag interaction in this editor.
final class FixtureEditor: NSTextView {
    override func copy(_ sender: Any?) {}
    override func cut(_ sender: Any?) {}
    override func paste(_ sender: Any?) {}
    override func pasteAsPlainText(_ sender: Any?) {}
    override func pasteAsRichText(_ sender: Any?) {}
    override func performKeyEquivalent(with event: NSEvent) -> Bool { true }
    override func keyDown(with event: NSEvent) {}
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func menu(for event: NSEvent) -> NSMenu? { nil }
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool { false }
    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool { false }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        unregisterDraggedTypes()
    }
}
