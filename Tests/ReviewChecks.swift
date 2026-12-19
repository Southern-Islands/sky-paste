import Foundation
import CryptoKit

@main enum ReviewChecks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard mkdir(root.path, 0o700) == 0 else { exit(1) }
        defer { try? fm.removeItem(at: root) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let key = SymmetricKey(data: Data(repeating: 0xca, count: 32))
        let other = SymmetricKey(data: Data(repeating: 0xb1, count: 32))
        let dir = root.appendingPathComponent("source")
        let file = dir.appendingPathComponent("History.sealed")
        let side = dir.appendingPathComponent("History.exchange")
        let junk = dir.appendingPathComponent("Unknown.tmp")
        let dest = root.appendingPathComponent("result")
        func openStore(_ d: URL) throws -> HistoryStore {
            try HistoryStore(directory: d, now: now) { _ in key }
        }
        func review() throws -> RecoveryReview {
            try RecoveryReview(directory: dir, key: key, now: now)
        }
        func check(_ result: @autoclosure () throws -> Bool, _ title: String) throws {
            guard try result() else { print("FAIL",title); exit(1) }
            print("PASS", title)
        }
        func refused(_ body: () throws -> Void) -> Bool {
            do { try body(); return false } catch { return true }
        }
        let old = Clip(text:"Synthetic expired",source:"Test",date:now - 7200,board:"Test")
        let fresh = Clip(text:"Synthetic current",source:"Test",date:now)
        let first = Snapshot(library: Library(clips:[fresh],stack:[fresh.id]),hours:24)
        let second = Snapshot(library: Library(clips:[fresh,old],stack:[old.id,fresh.id]),hours:1)
        try openStore(dir).save(first)
        let another = root.appendingPathComponent("second")
        try openStore(another).save(second)
        let mainBytes = try Data(contentsOf:file)
        let secondBytes = try Data(contentsOf:another.appendingPathComponent("History.sealed"))
        try HistoryStore.writeExclusive(secondBytes,to:side)
        try HistoryStore.writeExclusive(Data(secondBytes.prefix(20)),to:junk)
        func intact() throws -> Bool {
            try Data(contentsOf:file) == mainBytes && Data(contentsOf:side) == secondBytes &&
                Data(contentsOf:junk) == Data(secondBytes.prefix(20))
        }
        do {
            let session = try RecoveryReview(directory:dir,key:other,now:now)
            try check(session.options.allSatisfy { $0.summary == nil } && intact(), "wrong key selects nothing")
        }
        do {
            let session = try review()
            try check(refused { _ = try review() } && refused { _ = try openStore(dir) }, "review lock excludes other readers and writers")
            try check(session.options.count == 3 && session.options.filter { $0.summary != nil }.count == 2, "two authenticated and one unavailable candidate")
            if CommandLine.arguments.contains("--sample") {
                print(session.instructions)
            }
            let choice = session.options.first { $0.summary?.count == 2 }!
            let invalid = session.options.first { $0.summary == nil }!
            try check(choice.summary?.expiring == 1 && choice.summary?.pins == 1, "expiry and pins disclosed before choosing")
            func prepare(_ id: UUID?, _ confirmed: Bool = true, when: Date? = nil) throws -> Bool {
                try session.prepare(choice:id,confirmed:confirmed,at:dest,now:when ?? now)
            }
            try check(!prepare(nil) && !prepare(choice.id,false) && !fm.fileExists(atPath:dest.path), "no default and cancel make no output")
            try check(refused { _ = try prepare(invalid.id) } && refused { _ = try prepare(UUID()) }, "bad or unknown selection rejected")
            try check(refused { _ = try prepare(choice.id,when:now + 3601) }, "changed expiry requires new review")
            try check(try prepare(choice.id) && intact(), "explicit selection leaves all originals intact")
            let output = dest.appendingPathComponent("History.sealed")
            try check(try Data(contentsOf:output) == secondBytes, "selected ciphertext byte-identical")
            try check(refused { _ = try prepare(choice.id) } && Data(contentsOf:output) == secondBytes, "existing destination never replaced")
            let opened = try openStore(dest)
            try check(opened.saved.library.clips == [fresh] && opened.saved.library.stack == [fresh.id] && intact(), "reopen expires pin and Stack entry in copy only")
            try secondBytes.write(to:file,options:.atomic)
            let stale = root.appendingPathComponent("stale")
            try check(refused { _ = try session.prepare(choice:choice.id,confirmed:true,at:stale,now:now) } &&
                      !fm.fileExists(atPath:stale.path), "unselected candidate change invalidates decision")
        }
        try fm.createSymbolicLink(at:dir.appendingPathComponent("Link.tmp"),withDestinationURL:file)
        try check(refused { _ = try review() }, "symlink blocked")
    }
}
