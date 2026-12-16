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
            let store = try HistoryStore(directory: folder, now: start + 601) { create in
                precondition(!create)
                return fixture
            }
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
                do {
                    _ = try HistoryStore(directory: folder, now: start) { create in
                        precondition(!create)
                        guard let key else { throw HistoryError.unavailable }
                        return key
                    }
                    fatalError("Invalid history accepted")
                } catch {}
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
