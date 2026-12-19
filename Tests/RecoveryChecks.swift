import Foundation
import CryptoKit

@main
enum RecoveryChecks {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Recovery-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let key = SymmetricKey(data: Data(repeating: 0xca, count: 32))
        func store(_ directory: URL) throws -> HistoryStore {
            try HistoryStore(directory: directory) { _ in key }
        }
        var failures = 0
        func check(_ ok: Bool, _ name: String) {
            if !ok { failures += 1 }
            print(ok ? "PASS" : "FAIL", name)
        }
        func rejected(_ action: () throws -> Void) -> Bool {
            do { try action(); return false } catch { return true }
        }
        var library = Library()
        let item = Clip(text: "Synthetic recovery item", source: "Test", board: "Test")
        library.add(item)
        library.stack = [item.id]
        let first = Snapshot(library: library, hours: 24)
        let second = Snapshot(library: library, hours: 168)
        let third = Snapshot(library: library, hours: 720)
        let other = root.appendingPathComponent("other")
        try store(other).save(third)
        let replacement = try Data(contentsOf: other.appendingPathComponent("History.sealed"))
        for scenario in ["restored", "missing", "appeared", "invalid interval", "retry"] {
            let dir = root.appendingPathComponent(scenario)
            let file = dir.appendingPathComponent("History.sealed")
            do {
                let active = try store(dir)
                if scenario != "appeared" { try active.save(first) }
                let previous = active.saved
                switch scenario {
                case "restored", "appeared":
                    try replacement.write(to: file, options: .atomic)
                case "missing": try fm.removeItem(at: file)
                case "retry": try fm.moveItem(at: dir, to: root.appendingPathComponent("moved"))
                default: break
                }
                let before = try? Data(contentsOf: file)
                let next = scenario == "invalid interval" ? Snapshot(library: library, hours: 0) : second
                let refused = rejected { try active.save(next) }
                check(refused && previous == active.saved && before == (try? Data(contentsOf: file)),
                      "preserve on " + scenario)
                if scenario == "retry" {
                    try fm.moveItem(at: root.appendingPathComponent("moved"), to: dir)
                    try active.save(second)
                    check(active.saved == second, "explicit retry")
                }
                let files = try fm.contentsOfDirectory(atPath: dir.path)
                check(!files.contains { $0.hasSuffix(".tmp") }, "no temporary residue " + scenario)
            }
            if scenario != "missing" {
                let expected = scenario == "retry" ? second : scenario == "invalid interval" ? first : third
                check((try? store(dir).saved) == expected, "reopen " + scenario)
            }
        }
        #if RECOVERY_TEST
        // Force exact interleavings, without timing assumptions or real concurrent writers.
        let extra = root.appendingPathComponent("extra")
        try store(extra).save(second)
        let later = try Data(contentsOf: extra.appendingPathComponent("History.sealed"))
        for scenario in ["replace", "remove", "after exchange", "during revert", "interrupt"] {
            let dir = root.appendingPathComponent(scenario)
            let file = dir.appendingPathComponent("History.sealed")
            let exchange = dir.appendingPathComponent("History.exchange")
            do {
                let active = try store(dir)
                try active.save(first)
                let prior = try Data(contentsOf: file)
                active.interleave = { step in
                    switch (step, scenario) {
                    case (.beforeExchange, "replace"), (.beforeExchange, "during revert"):
                        try replacement.write(to: file, options: .atomic)
                    case (.beforeExchange, "remove"):
                        try fm.removeItem(at: file)
                    case (.afterExchange, "after exchange"), (.beforeRevert, "during revert"):
                        try later.write(to: file, options: .atomic)
                    case (.afterExchange, "interrupt"):
                        throw HistoryError.interrupted
                    default: break
                    }
                }
                var correctError = false
                do { try active.save(second) }
                catch HistoryError.interrupted { correctError = true }
                check(correctError && active.saved == first, "reject race " + scenario)
                active.interleave = nil
                let main = try? Data(contentsOf: file)
                let side = try? Data(contentsOf: exchange)
                switch scenario {
                case "replace": check(main == replacement && side != nil, "restore exact external ciphertext")
                case "remove": check(main == nil && side != nil, "leave raced removal absent")
                case "after exchange": check(main == later && side == prior, "preserve late replacement and old file")
                case "during revert": check(main == replacement && side == later, "preserve both competing replacements")
                default: check(main != nil && main != prior && side == prior, "preserve interrupted exchange")
                }
                check(rejected { try active.save(first) } && rejected { try active.save(second) }
                      && main == (try? Data(contentsOf: file)) && side == (try? Data(contentsOf: exchange)),
                      "unchanged and changed retries preserve files " + scenario)
            }
            var requestedKey = false
            do {
                _ = try HistoryStore(directory: dir) { _ in requestedKey = true; return key }
                check(false, "ambiguous reopen " + scenario)
            } catch HistoryError.interrupted {
                check(!requestedKey, "ambiguous reopen stops before key access " + scenario)
            }
        }
        #endif
        if failures != 0 { exit(1) }
    }
}
