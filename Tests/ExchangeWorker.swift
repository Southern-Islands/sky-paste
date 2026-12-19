import Foundation
import CryptoKit

// Only compiled for the synthetic subprocess suite. No application or system key.
@main enum ExchangeWorker {
    static func main() {
        let args = CommandLine.arguments
        let dir = URL(fileURLWithPath: args[1])
        guard dir.lastPathComponent == "store" || ["later", "restore"].contains(dir.lastPathComponent),
              dir.deletingLastPathComponent().lastPathComponent.hasPrefix("exchange-test-") else { exit(2) }
        var requestedKey = false
        do {
            #if REVIEW_CHECKS
            if args[2] == "exerciseAllChoices" {
                let now = Date()
                let key = SymmetricKey(data: Data(repeating: 0xca, count: 32))
                let review = try RecoveryReview(directory: dir, key: key, now: now)
                for (i, option) in review.options.enumerated() {
                    guard option.summary != nil else { exit(5) }
                    let copy = dir.deletingLastPathComponent().appendingPathComponent("copy-" + String(i))
                    guard try review.prepare(choice: option.id, confirmed: true, at: copy, now: now) else { exit(6) }
                    let reopened = try HistoryStore(directory: copy, now: now) { _ in key }
                    guard reopened.saved.library.clips.count == 1 else { exit(7) }
                }
                print("reviewed")
                return
            }
            #endif
            let store = try HistoryStore(directory: dir) { _ in
                requestedKey = true
                return SymmetricKey(data: Data(repeating: 0xca, count: 32))
            }
            if args[2] == "open" { print("open"); return }
            if args[2] == "save" {
                store.interleave = { step in
                    FileHandle.standardOutput.write(Data((String(describing: step) + "\n").utf8))
                    guard readLine() == "continue" else { exit(3) }
                }
            }
            var lib = Library()
            lib.add(Clip(text: "Synthetic " + args[2], source: "Fixture"))
            #if DISTINCT_REVIEW
            let hours = ["old":1,"save":24,"restore":168,"later":720][args[2]]!
            #else
            let hours = 168
            #endif
            try store.save(Snapshot(library: lib, hours: hours))
            print("saved")
        } catch HistoryError.busy { print("busy") }
          catch HistoryError.interrupted { print(requestedKey ? "interrupted" : "blocked before key") }
          catch HistoryError.changed { print("changed") }
          catch { print("unexpected failure"); exit(1) }
    }
}
