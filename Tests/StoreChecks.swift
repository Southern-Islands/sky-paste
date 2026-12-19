import Foundation
import CryptoKit

// Test-only deterministic fixture, compiled solely into the standalone check executable.
@main enum StoreChecks {
    static let fixture = SymmetricKey(data: Data(repeating: 0xCA, count: 32))
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static let month = TimeInterval(720 * 3600)
    static let sample = "Synthetic private clip 4FA9"
    static let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    static let file = folder.appendingPathComponent("History.sealed")
    static func main() {
        do { try run() }
        catch { print("History fixture failed"); exit(1) }
    }

    // Specify the v1 layout independently of today's Codable writer. This is
    // synthetic compatibility data, not a snapshot from a released binary.
    static func restoreV1Copy() throws {
        let kept = UUID(), expired = UUID()
        let clips: [[String: Any]] = [
            ["id": kept.uuidString, "text": sample, "source": "Fixture", "date": start,
             "title": "Retained", "board": "Board"],
            ["id": expired.uuidString, "text": "Expired", "source": "Fixture", "date": start - 3600,
             "title": "", "board": "Board"]
        ]
        let library: [String: Any] = ["clips": clips, "stack": [expired.uuidString, kept.uuidString]]
        let snapshot: [String: Any] = ["library": library, "hours": 1]
        let data = try PropertyListSerialization.data(fromPropertyList: snapshot, format: .binary, options: 0)
        let header = Data("OfflineClipboard/v1".utf8)
        let box = try AES.GCM.seal(data, using: fixture, authenticating: header)
        guard let combined = box.combined else { fatalError("Missing v1 ciphertext") }
        let bytes = header + combined

        let fm = FileManager.default
        let root = folder.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let restored = root.appendingPathComponent("restored")
        let backup = root.appendingPathComponent("History.sealed")
        let copy = restored.appendingPathComponent("History.sealed")
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: restored, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try HistoryStore.writeExclusive(bytes, to: backup)
        try fm.copyItem(at: backup, to: copy)
        let store = try HistoryStore(directory: restored, now: start) { create in
            precondition(!create)
            return fixture
        }
        let clip = Clip(id: kept, text: sample, source: "Fixture", date: start, title: "Retained", board: "Board")
        let expected = Snapshot(library: Library(clips: [clip], stack: [kept]), hours: 1)
        let persisted = try HistoryStore.authenticate(Data(contentsOf: copy), with: fixture)
        let original = try Data(contentsOf: backup)
        precondition(store.saved == expected && persisted == expected && original == bytes)
        print("Passed v1 copy restore, expiry and original preservation")
    }

    static func restoreCurrentCopy() throws {
        let fm = FileManager.default
        let root = folder.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let original = root.appendingPathComponent("original")
        let backup = root.appendingPathComponent("History.sealed")
        let restored = root.appendingPathComponent("restored")
        let source = original.appendingPathComponent("History.sealed")
        let copy = restored.appendingPathComponent("History.sealed")
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: restored, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])

        let expired = Clip(text: "Old pin", source: "Fixture", date: start, board: "Notes")
        let image = Clip(text: "", image: Data("Synthetic image".utf8), source: "Fixture", date: start + 60)
        let text = Clip(text: sample, rich: Data("Synthetic RTF".utf8), source: "Writer",
                        reportedAppV1: "dev.fixture.writer", date: start + 120, title: "Draft", board: "Notes")
        let note = Clip(text: "Middle date", source: "Fixture", date: start + 90)
        // Both surviving orders differ from each other and from either date sort.
        let a = Snapshot(library: Library(clips: [text, image, note, expired],
                                          stack: [image.id, expired.id, text.id, note.id]), hours: 1)
        let newer = Clip(text: "Only in B", source: "Fixture", date: start + 180)
        let b = Snapshot(library: Library(clips: [newer, image], stack: [newer.id]), hours: 24)
        let bytesA: Data
        do {
            let store = try HistoryStore(directory: original, now: start + 120) { create in
                precondition(create)
                return fixture
            }
            try store.save(a)
            bytesA = try Data(contentsOf: source)
            try fm.copyItem(at: source, to: backup)
            try store.save(b)
        }
        let bytesB = try Data(contentsOf: source)
        try fm.copyItem(at: backup, to: copy)
        let initial = try Data(contentsOf: copy)
        let unpruned = try HistoryStore.authenticate(initial, with: fixture)
        precondition(initial == bytesA && unpruned == a)

        let now = start + 3600
        for key: SymmetricKey? in [nil, SymmetricKey(data: Data(repeating: 0xCB, count: 32))] {
            var requests = 0
            do {
                _ = try HistoryStore(directory: restored, now: now) { create in
                    requests += 1
                    precondition(!create)
                    guard let key else { throw HistoryError.unavailable }
                    return key
                }
                fatalError("Restore accepted a missing or incorrect key")
            } catch HistoryError.unavailable {
                precondition(key == nil)
            } catch CryptoKitError.authenticationFailure {
                precondition(key != nil)
            }
            let unchanged = try Data(contentsOf: copy)
            precondition(requests == 1 && unchanged == bytesA)
        }

        func openCopy() throws -> HistoryStore {
            try HistoryStore(directory: restored, now: now) { create in
                precondition(!create)
                return fixture
            }
        }
        let expected = Snapshot(library: Library(clips: [text, image, note],
                                                 stack: [image.id, text.id, note.id]), hours: 1)
        let added = Clip(text: "After restore", source: "Fixture", date: now)
        var updated = expected
        updated.library.clips.insert(added, at: 0)
        do {
            let store = try openCopy()
            let persisted = try HistoryStore.authenticate(Data(contentsOf: copy), with: fixture)
            precondition(store.saved == expected && persisted == expected)
            try store.save(updated)
        }
        let reopened = try openCopy()
        precondition(reopened.saved == updated)
        let preserved = try Data(contentsOf: backup)
        let current = try Data(contentsOf: source)
        let decoded = try HistoryStore.authenticate(current, with: fixture)
        precondition(preserved == bytesA && current == bytesB && decoded == b)
        print("Passed current backup restore, key rejection, expiry, save, reopen and original preservation")
    }

    static func boardColors() throws {
        struct Legacy: Codable {
            let clips: [Clip]
            let stack: [UUID]
        }
        let a = Clip(text: "First", rich: Data([1, 2]), source: "Fixture", date: start, board: "Studio")
        let b = Clip(text: "Second", source: "Fixture", date: start, board: "Atlas")
        let c = Clip(text: "Third", source: "Fixture", date: start, board: "Studio")
        let pin = Clip(text: "Fourth", source: "Fixture", date: start, board: "Pinned")
        let legacy = Legacy(clips: [a, b, c, pin], stack: [c.id, a.id])
        let encoder = PropertyListEncoder(), decoder = PropertyListDecoder()
        var library = try decoder.decode(Library.self, from: encoder.encode(legacy))
        precondition(library.clips == legacy.clips && library.stack == legacy.stack)
        precondition(library.boardColors == ["Atlas": .red, "Studio": .orange])
        precondition(Library(clips: legacy.clips.reversed()).boardColors == library.boardColors)
        library.setColor(.blue, for: "Studio")
        library.setColor(.green, for: "Pinned")
        precondition(!library.renameBoard("Studio", to: "Atlas") && !library.renameBoard("Studio", to: "Pinned"))
        precondition(!library.renameBoard("Studio", to: "Space", available: 0))
        precondition(library.renameBoard("Studio", to: "  Art  "))
        precondition(library.boardColors == ["Atlas": .red, "Art": .blue])
        precondition(library.clips.map(\.board) == ["Art", "Atlas", "Art", "Pinned"])
        precondition(library.clips.map(\.id) == legacy.clips.map(\.id) && library.stack == legacy.stack)
        precondition(library.update(a.id, title: "", text: a.text, board: "Books"))
        precondition(library.boardColors["Art"] == .blue && library.boardColors["Books"] == .orange)
        precondition(library.update(c.id, title: "", text: c.text, board: "Gallery"))
        precondition(library.boardColors["Gallery"] == .blue && library.boardColors["Art"] == nil)
        precondition(library.clips[0].rich == a.rich)
        for i in 1...5 {
            let name = "Extra \(i)"
            precondition(library.add(Clip(text: name, source: "Fixture", date: start, board: name)) == .added)
        }
        precondition(Set(library.boardColors.values) == Set(BoardColor.allCases))
        precondition(library.boardColors["Extra 5"] == .unset)
        library.delete(b.id)
        precondition(library.boardColors["Atlas"] == nil && library.boardColors["Extra 5"] == .unset)
        precondition(library.update(pin.id, title: "", text: pin.text, board: "Maps"))
        precondition(library.boardColors["Maps"] == .red)
        library.setColor(.blue, for: "Maps")
        library.setColor(.unset, for: "Books")
        let encoded = try encoder.encode(library)
        let oldReader = try decoder.decode(Legacy.self, from: encoded)
        precondition(oldReader.clips == library.clips && oldReader.stack == library.stack)
        let state = Snapshot(library: library, hours: 24)
        let directory = folder.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            let store = try HistoryStore(directory: directory, now: start) { _ in fixture }
            try store.save(state)
        }
        let reopened = try HistoryStore(directory: directory, now: start) { _ in fixture }
        precondition(reopened.saved == state)
        library.togglePin(at: library.clips.firstIndex { $0.id == pin.id }!)
        precondition(library.boardColors["Maps"] == nil && library.boardColors["Gallery"] == .blue)
        library.prune(hours: 1, now: start + 3601)
        precondition(library == Library())
    }

    static func firstRun() throws {
        let directory = folder.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let sealed = directory.appendingPathComponent("History.sealed")
        defer { try? FileManager.default.removeItem(at: directory) }
        var discarded = 0
        do {
            let full = try HistoryStore(directory: directory, space: { _ in 0 }) { _ in fixture }
            try full.establish { discarded += 1 }
            fatalError("Setup succeeded without space")
        } catch HistoryError.disk {}
        precondition(discarded == 1 && !FileManager.default.fileExists(atPath: sealed.path))
        do {
            let store = try HistoryStore(directory: directory) { create in
                precondition(create)
                return fixture
            }
            try store.establish { discarded += 1 }
        }
        let first = try Data(contentsOf: sealed)
        // Reopening without a saved clip must use the existing key and leave the file alone.
        let reopened = try HistoryStore(directory: directory) { create in
            precondition(!create)
            return fixture
        }
        try reopened.establish { discarded += 1 }
        let second = try Data(contentsOf: sealed)
        precondition(discarded == 1 && first == second && reopened.saved == Snapshot(library: Library(), hours: 24))
    }

    static func run() throws {
        switch CommandLine.arguments[2] {
        case "seed":
            let store = try HistoryStore(directory: folder, now: start) { create in
                precondition(create)
                return fixture
            }
            let old = Clip(text: "Old", source: "Old", date: start, board: "Pin")
            let recent = Clip(text: sample, rich: Data("Synthetic RTF".utf8), source: "Fictional source",
                              date: start + 600, title: "Test heading", board: "Test board")
            let image = Clip(text: "", image: Data("Synthetic image".utf8), source: "Test", date: start + 60)
            var state = Snapshot(library: Library(clips: [recent,image,old], stack: [old.id,recent.id]), hours: 720)
            try store.save(state)
            let first = try Data(contentsOf: file)
            state.hours = 24
            try store.save(state)
            state.hours = 720
            try store.save(state)
            let second = try Data(contentsOf: file)
            let n = "OfflineClipboard/v1".utf8.count
            precondition(first[n..<n+12] != second[n..<n+12])
            for value in [sample, recent.source, recent.board!, recent.title, "Synthetic RTF", "Synthetic image"] {
                precondition(second.range(of: Data(value.utf8)) == nil)
            }
            for (path, expected) in [(folder, 0o700), (file, 0o600)] {
                let attrs = try FileManager.default.attributesOfItem(atPath: path.path)
                precondition(attrs[.posixPermissions] as? Int == expected)
            }
            try withExtendedLifetime(store) {
                do {
                    _ = try HistoryStore(directory: folder) { _ in fixture }
                    fatalError("Concurrent writer allowed")
                } catch HistoryError.busy {}
            }
        case "restore":
            try firstRun()
            try boardColors()
            try restoreV1Copy()
            try restoreCurrentCopy()
            var requests = 0
            let store = try HistoryStore(directory: folder, now: start + 601) { create in
                requests += 1
                precondition(!create)
                return fixture
            }
            precondition(requests == 1)
            let state = store.saved
            let clips = state.library.clips
            precondition(state.hours == 720 && clips.count == 3 && clips[0].text == sample)
            precondition(clips[0].rich == Data("Synthetic RTF".utf8) && clips[0].board == "Test board")
            precondition(clips[0].title == "Test heading" && clips[0].source == "Fictional source")
            precondition(clips[1].image == Data("Synthetic image".utf8))
            precondition(state.library.queued == [clips[2],clips[0]])
        case "failures":
            let original = try Data(contentsOf: file)
            func reject(_ key: SymmetricKey?) throws {
                let before = try Data(contentsOf: file)
                var requests = 0
                do {
                    _ = try HistoryStore(directory: folder, now: start) { create in
                        requests += 1
                        precondition(!create)
                        guard let key else { throw HistoryError.unavailable }
                        return key
                    }
                    fatalError("Invalid history accepted")
                } catch HistoryError.unavailable {
                    precondition(key == nil)
                } catch {
                    precondition(key != nil)
                }
                precondition(requests == 1)
                let after = try Data(contentsOf: file)
                precondition(before == after)
            }
            try reject(nil)
            try reject(SymmetricKey(size: .bits256))
            for index in [0, 20, original.count / 2, original.count - 1] {
                var bytes = original
                bytes[index] ^= 1
                try bytes.write(to: file)
                try reject(fixture)
            }
            try original.prefix(25).write(to: file)
            try reject(fixture)
            try original.write(to: file)
        case "batch", "batchReopen":
            let store = try HistoryStore(directory: folder, now: start) { _ in fixture }
            let clips = (0..<8).map { i in
                Clip(id:UUID(uuidString:String(format:"00000000-0000-4000-8000-%012x",i))!,
                     text:"Fixture \(i)",source:"Test",date:start,board:i % 2 == 0 ? "Blue" : nil)
            }
            let initial = Library(clips:clips,stack:[clips[3].id,clips[6].id,clips[1].id,clips[4].id])
            let expected = Snapshot(library:Library(clips:[clips[0],clips[1],clips[4],clips[5],clips[7]],
                                                     stack:[clips[1].id,clips[4].id]),hours:168)
            if CommandLine.arguments[2] == "batch" {
                var state = Snapshot(library:initial,hours:168)
                try store.save(state)
                state.library.delete([clips[2].id,clips[3].id,clips[6].id])
                try store.save(state)
            }
            precondition(store.saved == expected)
        case "expire", "reopen", "clear", "empty":
            let later = CommandLine.arguments[2] == "expire"
            let store = try HistoryStore(directory: folder, now: later ? start + month : start + 601) { _ in fixture }
            let state = store.saved
            if CommandLine.arguments[2] == "empty" {
                precondition(state.library == Library())
            } else {
                precondition(state.library.clips.count == 2 && state.library.queued.map(\.text) == [sample])
                if CommandLine.arguments[2] == "clear" {
                    try store.save(Snapshot(library: Library(), hours: 720))
                }
            }
        default: fatalError("Unexpected test mode")
        }
        print("Passed history phase", CommandLine.arguments[2])
    }
}
