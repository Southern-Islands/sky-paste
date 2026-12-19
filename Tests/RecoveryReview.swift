import Foundation
import CryptoKit

// Headless review prototype. No default choice, automatic activation, live path or key lookup.
final class RecoveryReview {
    enum Failure: Error { case unsafe, changed, unverified, destinationExists }
    struct Summary: Equatable {
        let count, pins, stack, hours, expiring: Int
        init(_ s: Snapshot, now: Date) {
            count = s.library.clips.count
            pins = s.library.clips.filter(\.pinned).count
            stack = s.library.stack.count
            hours = s.hours
            expiring = s.library.expiringCount(hours: s.hours, now: now)
        }
    }
    struct Option {
        let id = UUID()
        let label: String
        let summary: Summary?
        fileprivate let name: String
    }
    private let directory: URL
    private let key: SymmetricKey
    private let lock: FileHandle
    private let inventory: [String: SHA256.Digest]
    let options: [Option]

    private static func checkDirectory(_ dir: URL) throws {
        var s = stat()
        guard lstat(dir.path, &s) == 0, s.st_mode & S_IFMT == S_IFDIR, s.st_uid == getuid(),
              s.st_mode & 0o077 == 0 else { throw Failure.unsafe }
    }

    // Bounded inventory of regular files. Stop on unfamiliar layouts and unsafe paths.
    private static func scan(_ dir: URL) throws -> [String: SHA256.Digest] {
        try checkDirectory(dir)
        let fm = FileManager.default
        var names = [String]()
        for name in try fm.contentsOfDirectory(atPath: dir.path) where name != ".lock" {
            if name == "History.recovery" || name.hasPrefix("History.done-") {
                let path = dir.appendingPathComponent(name)
                try checkDirectory(path)
                for leaf in try fm.contentsOfDirectory(atPath: path.path) {
                    guard ["Prior.sealed","Proposed.sealed","Displaced.sealed"].contains(leaf) else {
                        throw Failure.unsafe
                    }
                    names.append(name + "/" + leaf)
                }
            } else if name == "History.sealed" || name == "History.exchange" || name.hasSuffix(".tmp") {
                names.append(name)
            } else { throw Failure.unsafe }
        }
        guard (1...16).contains(names.count) else { throw Failure.unsafe }
        var digests = [String: SHA256.Digest]()
        for name in names {
            let bytes = try HistoryStore.readSealed(dir.appendingPathComponent(name))
            digests[name] = SHA256.hash(data: bytes)
        }
        return digests
    }

    init(directory: URL, key: SymmetricKey, now: Date) throws {
        try Self.checkDirectory(directory)
        let fd = open(directory.appendingPathComponent(".lock").path,
                      O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK | O_NONBLOCK)
        guard fd >= 0 else { throw HistoryError.busy }
        lock = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_uid == getuid() else {
            throw Failure.unsafe
        }
        self.directory = directory
        self.key = key
        inventory = try Self.scan(directory)
        var rows = [Option]()
        for name in inventory.keys.sorted() {
            let bytes = try HistoryStore.readSealed(directory.appendingPathComponent(name))
            guard SHA256.hash(data: bytes) == inventory[name] else { throw Failure.changed }
            let state = try? HistoryStore.authenticate(bytes, with: key)
            let label: String
            switch name {
            case "History.sealed": label = "Main file"
            case "History.exchange": label = "Exchange file"
            case "History.recovery/Prior.sealed": label = "Prior save"
            case "History.recovery/Proposed.sealed": label = "Proposed save"
            case "History.recovery/Displaced.sealed": label = "Displaced file"
            default: label = "Other retained file"
            }
            rows.append(Option(label: label, summary: state.map { Summary($0, now: now) }, name: name))
        }
        options = rows
    }

    // Content-free presentation for a future native sheet. No path, digest or clip text.
    var instructions: String {
        var lines = [
            "History needs review",
            "Capture is paused. Files can disagree even when their counts match.",
            "No version is selected. Choose only a version you recognize. Pinned clips also expire."
        ]
        for (index, row) in options.enumerated() {
            let prefix = String(index + 1) + ". " + row.label
            if let s = row.summary {
                let clips = String(s.count) + (s.count == 1 ? " clip" : " clips")
                let retention = Retention.label(s.hours)
                let expiry = String(s.expiring) + (s.expiring == 1 ? " clip expires" : " clips expire")
                lines.append(prefix + " — " + clips + ", " + String(s.pins) + " pinned, " +
                    String(s.stack) + " in Stack. Keep for " + retention + ". " + expiry + " on first open.")
            } else {
                lines.append(prefix + " — Cannot verify with this key. Kept unchanged.")
            }
        }
        lines.append("Confirm to prepare a separate encrypted copy. The original folder stays unchanged.")
        lines.append("If unsure, cancel and keep the entire folder.  [Cancel]  [Prepare Separate Copy…]")
        return lines.joined(separator: "\n")
    }

    // Only an explicitly chosen, authenticated snapshot can become a separate copy.
    // The original folder and every candidate stay put. Never adopt a copy in place.
    func prepare(choice: UUID?, confirmed: Bool, at destination: URL, now: Date) throws -> Bool {
        guard confirmed, let choice else { return false }
        guard let option = options.first(where: { $0.id == choice }), let summary = option.summary else {
            throw Failure.unverified
        }
        guard try Self.scan(directory) == inventory else { throw Failure.changed }
        let bytes = try HistoryStore.readSealed(directory.appendingPathComponent(option.name))
        let snapshot = try HistoryStore.authenticate(bytes, with: key)
        guard SHA256.hash(data: bytes) == inventory[option.name], Summary(snapshot, now: now) == summary else {
            throw Failure.changed
        }
        let parent = directory.deletingLastPathComponent().standardizedFileURL
        guard destination.deletingLastPathComponent().standardizedFileURL == parent else { throw Failure.unsafe }
        try Self.checkDirectory(parent)
        guard mkdir(destination.path, 0o700) == 0 else { throw Failure.destinationExists }
        let pending = destination.appendingPathComponent("Selected.tmp")
        try HistoryStore.writeExclusive(bytes, to: pending)
        guard try HistoryStore.readSealed(pending) == bytes, try Self.scan(directory) == inventory else {
            throw Failure.changed
        }
        let copy = destination.appendingPathComponent("History.sealed")
        guard renamex_np(pending.path, copy.path, UInt32(RENAME_EXCL)) == 0 else {
            throw Failure.destinationExists
        }
        guard try HistoryStore.readSealed(copy) == bytes, try Self.scan(directory) == inventory else {
            throw Failure.changed
        }
        return true
    }
}
