import Foundation
import CryptoKit

// Run with bash Tests/CapacityChecks.sh. Each phase starts in a new process.
// The small reason file stands in for an app preference. No live services.
@main enum CapacityChecks {
    static let now = Date(timeIntervalSince1970:1_800_000_000)
    static let key = SymmetricKey(data: Data(repeating:0xCA, count:32))
    static func main() {
        do { try run() } catch { print("Capacity fixture failed"); exit(1) }
    }
    static func run() throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1])
        let phase = CommandLine.arguments[2]
        let folder = root.appendingPathComponent("history")
        let file = folder.appendingPathComponent("History.sealed")
        let marker = root.appendingPathComponent("reason")
        var memory = Capacity.available()
        var space = Int.max
        let store = try HistoryStore(directory:folder, now:now, memory:{ memory }, space:{ _ in space }) { _ in key }
        var library = store.saved.library
        var warnings = CapacityWarnings()
        let reason = try? String(contentsOf:marker, encoding:.utf8)
        warnings.restore(reason)
        func save() throws { try store.save(Snapshot(library:library,hours:24)) }
        func remember() throws {
            try warnings.pause!.rawValue.write(to:marker,atomically:true,encoding:.utf8)
        }
        func item(_ i:Int) -> Clip {
            Clip(id:UUID(uuidString:String(format:"00000000-0000-4000-8000-%012x",i))!,
                 text:"Fixture \(i)",source:"Test",date:now,board:i == 0 ? "Pin" : nil)
        }
        func admit(_ clip:Clip) {
            let result = library.add(clip)
            warnings.record(result)
        }
        func fails(_ error: HistoryError, _ action: () throws -> Void) {
            do { try action(); preconditionFailure("Unexpected success") }
            catch let actual as HistoryError { precondition(actual == error) }
            catch { preconditionFailure("Unexpected error") }
        }
        switch phase {
        case "seed":
            for i in 0...100 { admit(item(i)) }
            library.stack = [item(0).id,item(1).id]
            try save()
            precondition(library.clips.count == 101 && warnings.notice == nil)
            let before = try Data(contentsOf:file)
            warnings.record(library.add(item(101), available: 0))
            try save()
            let after = try Data(contentsOf:file)
            precondition(before == after && warnings.pause == .memory)
            try remember()
        case "restore":
            precondition(warnings.notice?.contains("memory") == true)
            precondition(library.clips == (0...100).reversed().map(item))
            precondition(library.queued == [item(0),item(1)])
            warnings.notice = nil
            try remember()
        case "dismissed":
            precondition(warnings.notice == nil && warnings.pause == .dismissed)
            for old in ["count", "budget"] {
                warnings.restore(old)
                precondition(warnings.notice?.contains("Resume") == true)
            }
            library.clips[0].date = now - 86400
            try save()
        case "resume":
            precondition(library.clips == (0..<100).reversed().map(item))
            admit(item(101))
            admit(item(101))
            precondition(library.clips.count == 101 && library.queued == [item(0),item(1)])
            try save()
        case "pressure":
            let before = try Data(contentsOf:file)
            let committed = store.saved
            admit(item(102))
            memory = 0
            fails(.memory) { try save() }
            memory = Capacity.available()
            space = 0
            fails(.disk) { try save() }
            let after = try Data(contentsOf:file)
            precondition(before == after && store.saved == committed)
            space = Int.max
            try save()
            precondition(store.saved.library == library)
        case "bounds":
            precondition(library.clips.first == item(102) && library.clips.count == 102)
            precondition(Capacity.sum(Int.max, 1) == .max && Capacity.sum(-1, 1) == .max)
            precondition(!Capacity.fits(.max, available: .max) && !Capacity.fits(-1, available: .max))
            precondition(Capacity.fits(10, available: 80) && !Capacity.fits(10, available: 79))
            let max = HistoryStore.maxPlaintext
            let sealed = try HistoryStore.sealedLength(max)
            precondition(sealed == max + 47)
            for n in [Int.min, -1, 0, max+1, Int.max] {
                fails(.length) { _ = try HistoryStore.sealedLength(n) }
            }
            let first = try HistoryStore.stagingBytes(proposed: 5, prior: nil)
            let exchange = try HistoryStore.stagingBytes(proposed: 5, prior: 7)
            precondition(first == 5 && exchange == 17)
            fails(.length) { _ = try HistoryStore.stagingBytes(proposed: .max, prior: 7) }
            fails(.length) { _ = try HistoryStore.stagingBytes(proposed: 1, prior: -1) }
            let input = try FileHandle(forReadingFrom:file)
            defer { try? input.close() }
            for n in [Int.min, -1, sealed+1, Int.max] {
                fails(.length) { _ = try HistoryStore.read(input, size:n, available:.max) }
            }
            let before = try Data(contentsOf:file)
            fails(.memory) { _ = try HistoryStore.read(input, size:sealed, available:0) }
            fails(.invalid) { _ = try HistoryStore.read(input, size:before.count+1, available:.max) }
            try input.seek(toOffset:0)
            fails(.changed) { _ = try HistoryStore.read(input, size:before.count-1, available:.max) }
            let after = try Data(contentsOf:file)
            precondition(before == after)
        default: preconditionFailure("Unknown fixture phase")
        }
        print("Passed capacity phase",phase)
    }
}
