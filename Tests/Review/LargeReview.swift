import AppKit
import CryptoKit

@MainActor private final class LargeHost: CaptureHold {
    var paused = false
    var storageProblem: String?
}

@main enum LargeReview {
    static let key = SymmetricKey(data: Data(repeating: 0x91, count: 32))
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let bytes = 96 << 20
    static func ms() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }

    @MainActor static func main() async throws {
        precondition(NSApp == nil && Capacity.available() > 2 << 30)
        let fm = FileManager.default
        let base = URL(fileURLWithPath:CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
        let root = base.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:root) }
        let dir = root.appendingPathComponent("store")
        let side = dir.appendingPathComponent("History.exchange")
        let main = dir.appendingPathComponent("History.sealed")
        let prior = try autoreleasepool {
            let store = try HistoryStore(directory:dir, now:now) { _ in key }
            var lib = Library()
            for i in 0...100 {
                precondition(lib.add(Clip(text:"Fiction \(i)",source:"Unknown",date:now)) == .added)
            }
            try store.save(Snapshot(library:lib,hours:168))
            let small = try HistoryStore.readSealed(main)
            let big = Clip(text:String(repeating:"Q",count:bytes),rich:Data("Fixture RTF".utf8),
                           source:"Safari",reportedAppV1:"com.apple.Safari",date:now,board:"Travel")
            precondition(lib.add(big) == .added)
            lib.toggleStack(big.id)
            try store.save(Snapshot(library:lib,hours:168))
            return small
        }
        try HistoryStore.writeExclusive(prior,to:side)
        let digest = try autoreleasepool { SHA256.hash(data:try HistoryStore.readSealed(main)) }
        let host = LargeHost()
        let storage = ReviewStore(source:dir,key:{key},now:{now})
        let model = ReviewFlow(host:host,storage:storage)
        let start = ms()
        await model.start()
        let scanned = ms()
        precondition(host.paused && model.phase == .choosing && model.rows.count == 2 && model.selected == nil)
        let row = model.rows.first { $0.counts.clips == 102 }!
        precondition(row.counts.pins == 1 && row.counts.stack == 1 && row.counts.expiring == 0)
        model.pick(row.id)
        model.advance()
        await model.confirm(row.id)
        let copied = ms()
        guard model.phase == .prepared, let out = model.result else { fatalError("Copy not verified") }
        let result = out.appendingPathComponent("History.sealed")
        let output = try autoreleasepool { SHA256.hash(data:try HistoryStore.readSealed(result)) }
        let original = try autoreleasepool { SHA256.hash(data:try HistoryStore.readSealed(main)) }
        let other = try HistoryStore.readSealed(side)
        precondition(digest == original && original == output && prior == other && out != dir)
        let reopened = try HistoryStore(directory:out,now:now) { create in precondition(!create);return key }
        let lib = reopened.saved.library
        let clip = lib.queued[0]
        precondition(lib.clips.count == 102 && clip.sourceApp?.rawValue == "com.apple.Safari" && clip.sourceApp?.name == "Safari" && clip.board == "Travel")
        precondition(clip.text.utf8.count == bytes && clip.text.utf8.allSatisfy { $0 == 81 })
        precondition(clip.rich == Data("Fixture RTF".utf8) && host.paused && NSApp == nil)
        var usage = rusage()
        precondition(getrusage(RUSAGE_SELF,&usage) == 0)
        print("PASS 96 MiB, 102 clips, exact ciphertext, originals, badge, rich data, Stack, pin, independent reopen",
              "scan_ms",Int(scanned-start),"prepare_ms",Int(copied-scanned),"peak_RSS_MiB",usage.ru_maxrss >> 20)
    }
}
