import Foundation
import CryptoKit

// Synthetic clips, a fixed test key and a private folder under this run's output only.
@main enum PruneChecks {
    static let key = SymmetricKey(data: Data(repeating: 0x5a, count: 32))
    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static let fm = FileManager.default

    final class Box: @unchecked Sendable {
        // Changed only while no save is running.
        var space = 1 << 22
        var memoryCalls = 0
        var memoryLimitAfter = Int.max
        var spaceCalls = 0
    }

    static func names(_ dir: URL) throws -> Set<String> { Set(try fm.contentsOfDirectory(atPath: dir.path)) }

    static func seed(_ dir: URL) throws -> (Snapshot, Data, Clip) {
        let kept = Clip(text: "Synthetic kept", source: "Fixture", date: start)
        let expired = Clip(text: "Synthetic expired", source: "Fixture", date: start - 7200, board: "Fixture")
        let snapshot = Snapshot(library: Library(clips: [kept, expired], stack: [expired.id, kept.id]), hours: 1)
        try HistoryStore(directory: dir, now: start) { _ in key }.save(snapshot)
        return (snapshot, try Data(contentsOf: dir.appendingPathComponent("History.sealed")), kept)
    }

    static func open(_ dir: URL, _ box: Box) throws -> HistoryStore {
        try HistoryStore(directory: dir, now: start, memory: {
            box.memoryCalls += 1
            return box.memoryCalls > box.memoryLimitAfter ? 0 : Capacity.available()
        }, space: { _ in
            box.spaceCalls += 1
            return box.space
        }) { create in
            precondition(!create, "Prune checks never create a key for existing history")
            return key
        }
    }

    static func checkReadOnly(_ root: URL) throws {
        for reason in [HistoryError.disk, .memory] {
            let dir = root.appendingPathComponent("readonly-\(reason)")
            let (original, bytes, kept) = try seed(dir)
            let box = Box()
            if reason == .disk { box.space = 0 } else { box.memoryLimitAfter = 1 } // Allow the read, fail the seal.
            let store = try open(dir, box)
            guard let prune = store.unsavedPrune else { fatalError("Expected a deferred prune for \(reason)") }
            precondition(prune.reason == reason && store.saved == original, "Authenticated original kept")
            precondition(prune.snapshot.library.clips == [kept] && prune.snapshot.library.stack == [kept.id] &&
                         prune.snapshot.hours == 1, "View is already pruned, including Stack")
            let unchanged = try Data(contentsOf: dir.appendingPathComponent("History.sealed"))
            let listing = try names(dir)
            precondition(unchanged == bytes && listing == ["History.sealed", ".lock"], "Nothing published or staged for \(reason)")
            // The read-only store keeps the lock, so no second writer can open.
            do { _ = try open(dir, Box()); fatalError("Second writer opened") } catch HistoryError.busy {}
            // Once resources return, the same store publishes the prune and clears the state.
            box.space = 1 << 22
            box.memoryLimitAfter = .max
            try store.save(prune.snapshot)
            precondition(store.unsavedPrune == nil && store.saved == prune.snapshot)
            let disk = try HistoryStore.authenticate(Data(contentsOf: dir.appendingPathComponent("History.sealed")), with: key)
            let after = try names(dir)
            precondition(disk == prune.snapshot && after == ["History.sealed", ".lock"])
            print("PASS read-only classification and later publish:", reason)
        }

        // Nothing to prune: no seal is attempted, so a full disk does not matter.
        let quiet = root.appendingPathComponent("quiet")
        let (_, _, kept) = try seed(quiet)
        let unchanged = Snapshot(library: Library(clips: [kept], stack: [kept.id]), hours: 1)
        try HistoryStore(directory: quiet, now: start) { _ in key }.save(unchanged)
        let box = Box()
        box.space = 0
        let store = try open(quiet, box)
        precondition(store.unsavedPrune == nil && store.saved == unchanged && box.spaceCalls == 0)
        print("PASS no prune, no seal")

        // Interrupted transactions still stop opening before the key, and stay in place.
        for marker in ["Stray.tmp", "History.exchange"] {
            let dir = root.appendingPathComponent("blocked-" + marker)
            let (_, bytes, _) = try seed(dir)
            try HistoryStore.writeExclusive(Data("partial".utf8), to: dir.appendingPathComponent(marker))
            do {
                _ = try HistoryStore(directory: dir, now: start, space: { _ in 0 }) { _ in fatalError("Key requested") }
                fatalError("Interrupted history opened")
            } catch HistoryError.interrupted {}
            let kept = try Data(contentsOf: dir.appendingPathComponent(marker))
            let main = try Data(contentsOf: dir.appendingPathComponent("History.sealed"))
            precondition(kept == Data("partial".utf8) && main == bytes)
            print("PASS interrupted marker still blocks:", marker)
        }

        // Successful pruning at startup is unchanged.
        let normal = root.appendingPathComponent("normal")
        let (_, _, survivor) = try seed(normal)
        let opened = try open(normal, Box())
        precondition(opened.unsavedPrune == nil && opened.saved.library.clips == [survivor])
        print("PASS startup prune publishes when resources allow")
    }

    static func describe(_ outcome: HistoryWriter.Outcome) -> String {
        switch outcome {
        case .committed: return "committed"
        case .expired: return "expired"
        case .superseded: return "superseded"
        case .failed(let error): return "failed(\(error))"
        }
    }

    @MainActor static func checkWriter(_ root: URL) async throws {
        let dir = root.appendingPathComponent("writer")
        let box = Box()
        let store = try HistoryStore(directory: dir, now: start, space: { _ in
            box.spaceCalls += 1
            return box.space
        }) { _ in key }
        let writer = HistoryWriter(store, now: { start })
        func snapshot(_ text: String) -> Snapshot {
            Snapshot(library: Library(clips: [Clip(text: text, source: "Fixture", date: start)]), hours: 24)
        }
        var log = [String]()
        func request(_ name: String, _ state: Snapshot) {
            writer.save(state) { [unowned writer] outcome in
                log.append(name + ":" + describe(outcome) + (writer.saving ? "+saving" : ""))
            }
        }
        func drain(_ count: Int) async throws {
            for _ in 0..<5000 where writer.saving || log.count < count {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            precondition(!writer.saving && log.count == count, "Writer did not settle: \(log)")
        }
        let file = dir.appendingPathComponent("History.sealed")
        let (a, b, c) = (snapshot("A"), snapshot("B"), snapshot("C"))
        let gate = DispatchSemaphore(value: 0)
        HistoryWriter.queue.async { precondition(gate.wait(timeout: .now() + 8) == .success) }
        request("A", a)
        request("B", b)
        precondition(log.isEmpty && writer.saving)
        request("C", c)
        precondition(log == ["B:superseded+saving"], "Replaced request reported without a write: \(log)")
        gate.signal()
        try await drain(3)
        precondition(log == ["B:superseded+saving", "A:committed+saving", "C:committed"], "\(log)")
        let written = try HistoryStore.authenticate(Data(contentsOf: file), with: key)
        precondition(writer.committed == c && store.saved == c && written == c && box.spaceCalls == 2)
        print("PASS coalesced requests: superseded, committed while newer saves, committed")

        box.space = 0
        let calls = box.spaceCalls
        HistoryWriter.queue.async { precondition(gate.wait(timeout: .now() + 8) == .success) }
        request("D", snapshot("D"))
        request("E", snapshot("E"))
        gate.signal()
        try await drain(5)
        precondition(Array(log.suffix(2)) == ["D:failed(disk)", "E:failed(disk)"], "\(log)")
        precondition(box.spaceCalls == calls + 1, "A waiting request is not attempted after a failure")
        let still = try HistoryStore.authenticate(Data(contentsOf: file), with: key)
        precondition(writer.committed == c && still == c)
        print("PASS failure fails the waiting request without writing it")
    }

    @MainActor static func checkProposalExpiry(_ root: URL) async throws {
        let dir = root.appendingPathComponent("proposal")
        let store = try HistoryStore(directory: dir, now: start) { _ in key }
        let clip = Clip(text: "Fixture", source: "Test", date: start)
        let next = Snapshot(library: Library(clips: [clip]), hours: 1)
        let baseline = store.saved
        var checks = 0
        var dueAt = 3
        let writer = HistoryWriter(store) {
            checks += 1
            return checks >= dueAt ? start + 3600 : start
        }
        func submit(_ snapshot: Snapshot) async -> String {
            await withCheckedContinuation { reply in
                writer.save(snapshot) { reply.resume(returning: describe($0)) }
            }
        }
        // The staging file is complete, but the first exclusive rename has not run.
        let first = await submit(next)
        let empty = try names(dir)
        precondition(first == "expired" && empty == [".lock"] && writer.committed == baseline && store.saved == baseline)

        var prior = next
        prior.hours = 24
        let accepted = await submit(prior)
        precondition(accepted == "committed" && writer.committed == prior)
        let file = dir.appendingPathComponent("History.sealed")
        let before = try Data(contentsOf: file)
        // Reject after sealing, then after staging but before recovery creation.
        dueAt = checks + 2
        let sealed = await submit(next)
        precondition(sealed == "expired" && writer.committed == prior && store.saved == prior)
        dueAt = checks + 3
        let staged = await submit(next)
        let after = try Data(contentsOf: file)
        let remaining = try names(dir)
        precondition(staged == "expired" && after == before && remaining == [".lock", "History.sealed"])
        precondition(writer.committed == prior && store.saved == prior)

        // Restrict an older queued proposal, then preserve the refreshed pending edit.
        var refreshed = next
        refreshed.library.clips[0].date = start + 3600
        refreshed.library.clips[0].title = "New edit"
        let gate = DispatchSemaphore(value: 0)
        HistoryWriter.queue.async { precondition(gate.wait(timeout: .now() + 8) == .success) }
        var results = [String]()
        writer.save(prior) { outcome in
            precondition(writer.saving && writer.committed == prior)
            results.append(describe(outcome))
        }
        writer.save(next) { results.append(describe($0)) }
        writer.save(refreshed) { results.append(describe($0)) }
        gate.signal()
        for _ in 0..<5000 where writer.saving { try await Task.sleep(nanoseconds: 1_000_000) }
        precondition(results == ["superseded", "expired", "committed"] && !writer.saving)
        let disk = try HistoryStore.authenticate(Data(contentsOf: file), with: key)
        precondition(writer.committed == refreshed && store.saved == refreshed && disk == refreshed)
    }

    @MainActor static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("prune-" + UUID().uuidString)
        guard mkdir(root.path, 0o700) == 0 else { fatalError("Fixture folder") }
        defer { try? fm.removeItem(at: root) }
        try checkReadOnly(root)
        try await checkWriter(root)
        try await checkProposalExpiry(root)
        try checkRetention(root)
    }

    // The new stops persist, reopen and expire as chosen. Unknown values stay invalid.
    static func checkRetention(_ root: URL) throws {
        let old = Clip(text: "Synthetic three years", source: "Fixture", date: start - 3 * 365 * 86400, board: "Fixture")
        let months = Clip(text: "Synthetic 200 days", source: "Fixture", date: start - 200 * 86400)
        let library = Library(clips: [months, old], stack: [old.id, months.id])
        for hours in [Retention.year, Retention.unlimited] {
            let dir = root.appendingPathComponent("retention-\(hours == Retention.year ? "year" : "unlimited")")
            try HistoryStore(directory: dir, now: start) { _ in key }.save(Snapshot(library: library, hours: hours))
            let store = try open(dir, Box())
            precondition(store.saved.hours == hours, "Retention persisted")
            let expected = hours == Retention.unlimited ? library : Library(clips: [months], stack: [months.id])
            precondition(store.saved.library == expected && store.unsavedPrune == nil, "Startup expiry for \(hours)")
            let disk = try HistoryStore.authenticate(Data(contentsOf: dir.appendingPathComponent("History.sealed")), with: key)
            precondition(disk == Snapshot(library: expected, hours: hours), "Pruned state published")
        }
        let dir = root.appendingPathComponent("retention-invalid")
        let store = try HistoryStore(directory: dir, now: start) { _ in key }
        for hours in [0, 2, 8759, -1, Int.max - 1] {
            do { try store.save(Snapshot(library: library, hours: hours)); fatalError("Saved invalid retention \(hours)") }
            catch HistoryError.invalid {}
        }
        print("PASS retention: one year and no age limit persist, reopen and expire; other values rejected")
    }
}
