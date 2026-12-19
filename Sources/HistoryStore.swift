import Foundation
import CryptoKit
import Security

enum HistoryError: Error { case unavailable, invalid, busy, changed, interrupted, memory, disk, length, unpairedKey }

enum HistoryKey {
    // The item this process just added, so a failed first save can remove exactly that one.
    private static var added: CFTypeRef?
    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "local.offlineclipboard.Shelf.history",
        kSecAttrAccount: "history-v1"
    ]

    // Use the user's local file-based macOS Keychain (normally login).
    // No sync or data-protection access group is requested by this ad hoc build.
    static func local(create: Bool) throws -> SymmetricKey {
        // With no history file, an existing item has no provenance, so never adopt it.
        // This can't stop a process running as this user from planting both key and file.
        if create {
            // Later launches search every keychain in the user's list, so check them all.
            // Request attributes only, never the key bytes.
            var search = item
            search[kSecReturnAttributes] = true
            search[kSecMatchLimit] = kSecMatchLimitOne
            var match: CFTypeRef?
            switch SecItemCopyMatching(search as CFDictionary, &match) {
            case errSecItemNotFound: break
            case errSecSuccess: throw HistoryError.unpairedKey
            default: throw HistoryError.unavailable
            }
            let key = SymmetricKey(size: .bits256)
            var attributes = item
            attributes[kSecAttrLabel] = "Sky Paste History"
            attributes[kSecValueData] = key.withUnsafeBytes { Data($0) }
            attributes[kSecReturnPersistentRef] = true
            added = nil
            let status = SecItemAdd(attributes as CFDictionary, &added)
            if status == errSecDuplicateItem { throw HistoryError.unpairedKey }
            guard status == errSecSuccess else { throw HistoryError.unavailable }
            return key
        }
        var query = item
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let bytes = result as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        throw HistoryError.unavailable
    }

    static func discardAdded() {
        guard let reference = added else { return }
        added = nil
        // Keep the service and account in the query so it can never match another app's item.
        var query = item
        query[kSecMatchItemList] = [reference]
        SecItemDelete(query as CFDictionary)
    }
}

struct Snapshot: Codable, Equatable {
    var library: Library
    var hours: Int

    // Scan once per immutable proposal, before taking the clock samples.
    var oldest: Date? { library.clips.lazy.map(\.date).min() }
}

// No publication took place. Only the owner of the current library can rebuild.
struct ExpiredProposal: Error {
    static let maxRebuilds = 2
}

// One writer per history directory. Authenticate before decoding or showing any data.
final class HistoryStore {
    private static let header = Data("OfflineClipboard/v1".utf8)
    private static let allowedHours = Retention.stops
    // One GCM message per v1 snapshot. SP 800-38D limits plaintext to 2^39 - 256 bits.
    static let maxPlaintext = (1 << 36) - 32
    private static let overhead = header.count + 12 + 16
    static func sealedLength(_ length: Int) throws -> Int {
        guard length > 0, length <= maxPlaintext else { throw HistoryError.length }
        return length + overhead
    }

    private let memory: () -> Int
    private let space: (URL) throws -> Int
    static func freeBytes(_ directory: URL) throws -> Int {
        let attrs = try FileManager.default.attributesOfFileSystem(forPath: directory.path)
        guard let size = attrs[.systemFreeSize] as? Int else { throw HistoryError.disk }
        return size
    }

    // First publication stages one proposal. Replacement additionally preserves
    // independent prior and proposed ciphertext until verification completes.
    static func stagingBytes(proposed: Int, prior: Int?) throws -> Int {
        guard proposed > 0, proposed <= maxPlaintext + overhead else { throw HistoryError.length }
        guard let prior else { return proposed }
        guard prior > 0, prior <= maxPlaintext + overhead else { throw HistoryError.length }
        let total = Capacity.sum(prior, Capacity.sum(proposed, proposed))
        guard total < Int.max else { throw HistoryError.length }
        return total
    }

    // Metadata detects common replacements. The displaced ciphertext is
    // independently compared before we declare an uncontested save.
    private struct Revision: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let seconds: time_t
        let nanoseconds: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }
    }
    #if RECOVERY_TEST
    enum Step { case beforeExchange, afterExchange, verified, beforeRevert, afterRevert }
    var interleave: ((Step) throws -> Void)?
    #endif

    // While an exchange is unresolved, neither name is safe to discard.
    private let exchange: URL
    private let recovery: URL
    private var lastSealed: Data?
    private var revision: Revision?
    fileprivate let lock: FileHandle
    private let file: URL
    private let key: SymmetricKey
    private(set) var saved: Snapshot

    // Startup authenticated the saved snapshot, but could not seal its pruned
    // form. Only resource checks made before any file is created qualify.
    // Nothing was written: `saved` is still the file on disk.
    struct UnsavedPrune {
        let snapshot: Snapshot
        let reason: HistoryError
    }
    private(set) var unsavedPrune: UnsavedPrune?

    static func localDirectory(create: Bool) throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: create).appendingPathComponent("local.offlineclipboard.Shelf")
    }

    // With O_EXLOCK | O_NONBLOCK, only EWOULDBLOCK means another opener holds the lock.
    // Any other failure (no access, a directory or symlink at .lock, a read-only volume)
    // is a storage problem, not contention.
    static func lockOpenError(_ code: Int32) -> HistoryError {
        code == EWOULDBLOCK ? .busy : .unavailable
    }

    static func local(requireExisting: Bool = false) throws -> HistoryStore {
        let store = try HistoryStore(directory: localDirectory(create: !requireExisting), requireExisting: requireExisting,
                                     keyProvider: HistoryKey.local)
        try store.establish(discardKey: HistoryKey.discardAdded)
        return store
    }

    // Save an empty history as soon as its key exists. A key without a file blocks
    // the next launch, so drop the new key if nothing was published with it.
    func establish(discardKey: () -> Void) throws {
        guard revision == nil else { return }
        do { try publish(seal(saved), as: saved) {} }
        catch {
            if (try? Self.requireAbsent(file, or: .changed)) != nil { discardKey() }
            throw error
        }
    }

    init(directory: URL, now: Date? = nil, memory: @escaping () -> Int = Capacity.available,
         space: @escaping (URL) throws -> Int = HistoryStore.freeBytes,
         requireExisting: Bool = false, keyProvider: (Bool) throws -> SymmetricKey) throws {
        self.memory = memory
        self.space = space
        let fm = FileManager.default
        if !requireExisting {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        }
        let attrs = try fm.attributesOfItem(atPath: directory.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              attrs[.ownerAccountID] as? UInt32 == getuid(),
              let mode = attrs[.posixPermissions] as? Int, mode & 0o077 == 0 else {
            throw HistoryError.unavailable
        }
        // Do not create a missing lock in a folder already marked for review.
        let lockPath = directory.appendingPathComponent(".lock").path
        var lockInfo = stat()
        if lstat(lockPath, &lockInfo) != 0 && errno == ENOENT {
            let entries = try fm.contentsOfDirectory(atPath: directory.path)
            guard !entries.contains(where: { $0 == "History.recovery" || $0 == "History.exchange" ||
                $0.hasSuffix(".tmp") || $0.hasPrefix("History.done-") }) else { throw HistoryError.interrupted }
        }
        let fd = open(lockPath,
                      O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
        let openError = errno
        guard fd >= 0 else { throw Self.lockOpenError(openError) }
        lock = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        file = directory.appendingPathComponent("History.sealed")
        exchange = directory.appendingPathComponent("History.exchange")
        recovery = directory.appendingPathComponent("History.recovery")
        try Self.requireAbsent(recovery, or: .interrupted)
        try Self.requireAbsent(exchange, or: .interrupted)
        let names = try fm.contentsOfDirectory(atPath: directory.path)
        guard !names.contains(where: { $0.hasSuffix(".tmp") || $0.hasPrefix("History.done-") })
        else { throw HistoryError.interrupted }
        var info = stat()
        if lstat(file.path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG else {
                throw HistoryError.invalid
            }
            key = try keyProvider(false)
            let bytes = try Self.readSealed(file, available: memory())
            guard Self.version(file) == Revision(info) else { throw HistoryError.changed }
            saved = try Self.authenticate(bytes, with: key)
            lastSealed = bytes
            revision = Revision(info)
            var fresh = saved
            fresh.library.prune(hours: fresh.hours, now: now ?? Date())
            // Conflicts and interrupted transactions still stop opening here.
            try checkDestination()
            var rebuilds = ExpiredProposal.maxRebuilds
            while fresh != saved {
                let oldest = fresh.oldest
                let sealed: Data
                do { sealed = try seal(fresh) }
                catch let error as HistoryError where rebuilds == ExpiredProposal.maxRebuilds &&
                        [.memory, .disk, .length].contains(error) {
                    unsavedPrune = UnsavedPrune(snapshot: fresh, reason: error)
                    return
                }
                do {
                    try publish(sealed, as: fresh) {
                        if let oldest, Retention.expired(oldest, hours: fresh.hours, now: now ?? Date()) {
                            throw ExpiredProposal()
                        }
                    }
                    break
                } catch is ExpiredProposal {
                    guard rebuilds > 0 else { throw ExpiredProposal() }
                    rebuilds -= 1
                    try checkDestination()
                    fresh.library.prune(hours: fresh.hours, now: now ?? Date())
                }
            }
        } else {
            guard errno == ENOENT else { throw HistoryError.unavailable }
            guard !requireExisting else { throw HistoryError.changed }
            key = try keyProvider(true)
            saved = Snapshot(library: Library(), hours: 24)
        }
    }

    static func authenticate(_ bytes: Data, with key: SymmetricKey) throws -> Snapshot {
        guard bytes.count > overhead, bytes.count <= maxPlaintext + overhead, bytes.starts(with: header) else { throw HistoryError.invalid }
        guard Capacity.fits(bytes.count) else { throw HistoryError.memory }
        let box = try AES.GCM.SealedBox(combined: bytes.dropFirst(header.count))
        let clear = try AES.GCM.open(box, using: key, authenticating: header)
        let state = try PropertyListDecoder().decode(Snapshot.self, from: clear)
        guard allowedHours.contains(state.hours) else { throw HistoryError.invalid }
        return state
    }

    // Short, incomplete recovery artifacts must remain visible for review.
    static func readSealed(_ url: URL, available: Int = Capacity.available()) throws -> Data {
        try inspect(url) { input, size in
            try read(input, size: size, available: available)
        }
    }

    private static func inspect<T>(_ url: URL, _ body: (FileHandle, Int) throws -> T) throws -> T {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw HistoryError.unavailable }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_uid == getuid(),
              let size = Int(exactly: s.st_size), size >= 0, size <= maxPlaintext + overhead
        else { throw HistoryError.length }
        let result = try body(input, size)
        guard version(url) == Revision(s) else { throw HistoryError.changed }
        return result
    }

    // Bound each request and drain bridged Foundation buffers on every iteration.
    // A short read cannot advance by more than the bytes actually returned.
    private static func chunks(_ handle: FileHandle, size: Int, _ consume: (Data, Int) -> Void) throws {
        var offset = 0
        while offset < size {
            let n = min(1 << 20, size - offset)
            try autoreleasepool {
                guard let part = try handle.read(upToCount: n), !part.isEmpty, part.count <= n else {
                    throw HistoryError.invalid
                }
                consume(part, offset)
                offset += part.count
            }
        }
        guard (try handle.read(upToCount: 1))?.isEmpty != false else { throw HistoryError.changed }
    }

    static func read(_ handle: FileHandle, size: Int, available: Int) throws -> Data {
        guard size >= 0, size <= maxPlaintext + overhead else { throw HistoryError.length }
        guard Capacity.fits(size, available: available) else { throw HistoryError.memory }
        // Repeated growth can retain large allocations across recovery scans.
        // Confirm the extent before reserving. Append only initialized bytes.
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size >= size else { throw HistoryError.invalid }
        guard info.st_size == size else { throw HistoryError.changed }
        guard let bytes = NSMutableData(capacity: size) else { throw HistoryError.memory }
        try chunks(handle, size: size) { part, _ in bytes.append(part) }
        guard bytes.length == size else { throw HistoryError.invalid }
        return Data(referencing: bytes)
    }

    // Do not materialize a full copy for each exchange verification.
    static func matches(_ url: URL, _ expected: Data) throws -> Bool {
        try inspect(url) { input, size in
            guard size == expected.count else { return false }
            var equal = true
            try chunks(input, size: size) { part, offset in
                let start = expected.index(expected.startIndex, offsetBy: offset)
                let end = expected.index(start, offsetBy: part.count)
                if part != expected[start..<end] { equal = false }
            }
            return equal
        }
    }

    static func writeExclusive(_ bytes: Data, to url: URL) throws {
        let fd = open(url.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw HistoryError.unavailable }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try output.write(contentsOf: bytes)
        try output.synchronize()
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_size == bytes.count else { throw HistoryError.unavailable }
        try output.close()
    }

    private static func requireAbsent(_ url: URL, or error: HistoryError) throws {
        var info = stat()
        guard lstat(url.path, &info) != 0 && errno == ENOENT else { throw error }
    }

    private static func version(_ url: URL) -> Revision? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return Revision(info)
    }

    private func checkDestination(staging: URL? = nil) throws {
        try Self.requireAbsent(recovery, or: .interrupted)
        try Self.requireAbsent(exchange, or: .interrupted)
        let names = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        guard !names.contains(where: { $0.hasPrefix("History.done-") ||
            ($0.hasSuffix(".tmp") && $0 != staging?.lastPathComponent) }) else { throw HistoryError.interrupted }
        if let revision {
            guard Self.version(file) == revision else { throw HistoryError.changed }
        } else {
            try Self.requireAbsent(file, or: .changed)
        }
    }

    // The presence of this private directory always blocks normal opening.
    // Independent ciphertext copies survive replacement of either public name.
    private func replace(_ tmp: URL, candidate: Revision, expected: Revision, bytes: Data,
                         validate: () throws -> Void) throws {
        try checkDestination(staging: tmp)
        guard let prior = lastSealed else { throw HistoryError.invalid }
        // Last cancellation point. An active recovery transaction must run its
        // existing verification and interruption protocol without expiry exits.
        try validate()
        guard mkdir(recovery.path, 0o700) == 0 else { throw HistoryError.interrupted }
        do {
            let old = recovery.appendingPathComponent("Prior.sealed")
            let next = recovery.appendingPathComponent("Proposed.sealed")
            let displaced = recovery.appendingPathComponent("Displaced.sealed")
            try Self.writeExclusive(prior, to: old)
            try Self.writeExclusive(bytes, to: next)
            guard renamex_np(tmp.path, exchange.path, UInt32(RENAME_EXCL)) == 0 else {
                throw HistoryError.interrupted
            }
            #if RECOVERY_TEST
            try interleave?(.beforeExchange)
            #endif
            guard renamex_np(exchange.path, file.path, UInt32(RENAME_SWAP)) == 0 else {
                throw HistoryError.interrupted
            }
            #if RECOVERY_TEST
            try interleave?(.afterExchange)
            #endif
            guard Self.version(file) == candidate else { throw HistoryError.interrupted }
            guard Self.version(exchange) == expected, try Self.matches(exchange, prior) else {
                let actual = try Self.readSealed(exchange)
                // Preserve the displaced version independently before reversal.
                // Even a successful reversal requires an explicit recovery decision.
                try Self.writeExclusive(actual, to: displaced)
                guard Self.version(file) == candidate else { throw HistoryError.interrupted }
                #if RECOVERY_TEST
                try interleave?(.beforeRevert)
                #endif
                guard renamex_np(exchange.path, file.path, UInt32(RENAME_SWAP)) == 0 else {
                    throw HistoryError.interrupted
                }
                #if RECOVERY_TEST
                try interleave?(.afterRevert)
                #endif
                throw HistoryError.interrupted
            }
            #if RECOVERY_TEST
            try interleave?(.verified)
            #endif
            // Retire the actual directory entry, never unlink a checked public name.
            guard renamex_np(exchange.path, displaced.path, UInt32(RENAME_EXCL)) == 0,
                  Self.version(displaced) == expected, try Self.matches(displaced, prior),
                  Self.version(file) == candidate, try Self.matches(file, bytes) else {
                throw HistoryError.interrupted
            }
            try Self.requireAbsent(exchange, or: .interrupted)
            let done = recovery.deletingLastPathComponent()
                .appendingPathComponent("History.done-" + UUID().uuidString)
            guard renamex_np(recovery.path, done.path, UInt32(RENAME_EXCL)) == 0 else {
                throw HistoryError.interrupted
            }
            // Only discard verified duplicates in our private completed transaction.
            // Unexpected contents block recovery rather than being recursively removed.
            for (name, content) in [(old, prior), (displaced, prior), (next, bytes)] {
                let duplicate = done.appendingPathComponent(name.lastPathComponent)
                guard try Self.matches(duplicate, content), unlink(duplicate.path) == 0 else {
                    throw HistoryError.interrupted
                }
            }
            guard rmdir(done.path) == 0 else { throw HistoryError.interrupted }
        } catch {
            throw HistoryError.interrupted
        }
    }

    // Raw store fixtures can seed historical versions. Live submissions always
    // come through HistoryWriter, which supplies the same check at each boundary.
    func save(_ next: Snapshot, validate: () throws -> Void = {}) throws {
        guard Self.allowedHours.contains(next.hours) else { throw HistoryError.invalid }
        // A failed Stack dequeue leaves the published snapshot unchanged.
        // Retry must still notice a missing or replaced destination.
        try checkDestination()
        try validate()
        if saved == next { return }
        try publish(seal(next), as: next, validate: validate)
    }

    // Preflight and encrypt only. Creates, renames and removes no file.
    private func seal(_ next: Snapshot) throws -> Data {
        guard Capacity.fits(next.library.estimatedBytes(), available: memory()) else { throw HistoryError.memory }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let plain = try encoder.encode(next)
        let size = try Self.sealedLength(plain.count)
        guard Capacity.fits(size, available: memory()) else { throw HistoryError.memory }
        let needed = try Self.stagingBytes(proposed: size, prior: lastSealed?.count)
        guard try space(file.deletingLastPathComponent()) >= needed else { throw HistoryError.disk }
        let box = try AES.GCM.seal(plain, using: key, authenticating: Self.header)
        guard let data = box.combined, data.count == size - Self.header.count else { throw HistoryError.invalid }
        return Self.header + data
    }

    private func publish(_ bytes: Data, as next: Snapshot, validate: () throws -> Void) throws {
        let size = bytes.count
        // Create only ciphertext on disk, then publish the completed file atomically.
        let tmp = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".tmp")
        try validate()
        let fd = open(tmp.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw HistoryError.unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        // A failed exchange may need the still-staged proposal for review.
        var preserveTemporary = false
        // Never unlink a competing file that appeared at our staging name.
        var created = stat()
        guard fstat(fd, &created) == 0 else { throw HistoryError.unavailable }
        defer {
            if !preserveTemporary, let current = Self.version(tmp),
               current.device == created.st_dev, current.inode == created.st_ino { _ = unlink(tmp.path) }
        }
        try handle.write(contentsOf: bytes)
        try handle.synchronize()
        var written = stat()
        guard fstat(fd, &written) == 0, written.st_size == size else { throw HistoryError.unavailable }
        try handle.close()
        let candidate = Revision(written)
        guard Self.version(tmp) == candidate else { throw HistoryError.interrupted }
        func checkStaged() throws {
            do { try validate() }
            catch is ExpiredProposal {
                // Abandon only our own still-intact, uncommitted proposal.
                preserveTemporary = true
                guard Self.version(tmp) == candidate, (try? Self.matches(tmp, bytes)) == true,
                      Self.version(tmp) == candidate, unlink(tmp.path) == 0 else {
                    throw HistoryError.interrupted
                }
                throw ExpiredProposal()
            }
        }
        if let revision {
            do { try replace(tmp, candidate: candidate, expected: revision, bytes: bytes, validate: checkStaged) }
            catch HistoryError.interrupted {
                preserveTemporary = true
                throw HistoryError.interrupted
            }
        } else {
            try checkDestination(staging: tmp)
            // First save must never replace an unexpected file.
            try checkStaged()
            guard renamex_np(tmp.path, file.path, UInt32(RENAME_EXCL)) == 0 else {
                throw errno == EEXIST ? HistoryError.changed : HistoryError.unavailable
            }
        }
        guard Self.version(file) == candidate else { throw HistoryError.interrupted }
        lastSealed = bytes
        revision = candidate
        saved = next
        unsavedPrune = nil
    }
}

// A single writer owns the store. Coalesce changes into the latest complete snapshot.
//
// Every request completes exactly once, on the main queue:
// - committed: this request's snapshot was written. A newer request may already
//   be saving, so check `saving` before treating the history as settled.
// - superseded: a newer request replaced this one before it started. It was
//   never written. The newer request reports the result.
// - expired: no publication. A pending request runs first, otherwise the owner
//   must rebuild from current state, including any edits or refreshed dates.
// - failed: this request was not written. A failure also fails a waiting
//   request with the same error, without attempting it.
final class HistoryWriter {
    enum Outcome {
        case committed, superseded, expired, failed(Error)
        var error: Error? {
            switch self {
            case .committed: return nil
            case .superseded: return HistoryError.busy
            case .expired: return ExpiredProposal()
            case .failed(let error): return error
            }
        }
    }
    private let store: HistoryStore
    private let now: () -> Date
    // Only the retention ceiling crosses queues. Never read Shelf on the worker.
    private let limitLock = NSLock()
    private var activeLimit = Retention.unlimited

    func restrictActiveWrite(to hours: Int) {
        dispatchPrecondition(condition: .onQueue(.main))
        if saving { limitLock.withLock { activeLimit = min(activeLimit, hours) } }
    }
    var reviewLock: FileHandle { store.lock }
    private var pending: (snapshot: Snapshot, finished: (Outcome) -> Void)?
    private(set) var saving = false
    private(set) var committed: Snapshot
    static let queue = DispatchQueue(label: "SkyPaste.history", qos: .userInitiated)

    init(_ store: HistoryStore, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.now = now
        committed = store.saved
    }

    func save(_ next: Snapshot, finished: @escaping (Outcome) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        if saving {
            restrictActiveWrite(to: next.hours)
            let replaced = pending?.finished
            pending = (next, finished)
            replaced?(.superseded)
            return
        }
        limitLock.withLock { activeLimit = next.hours }
        saving = true
        Self.queue.async { [self] in
            let result = autoreleasepool {
                Result {
                    let oldest = next.oldest
                    try store.save(next) {
                        let limit = limitLock.withLock { activeLimit }
                        if let oldest, Retention.expired(oldest, hours: limit, now: now()) {
                            throw ExpiredProposal()
                        }
                    }
                }
            }
            DispatchQueue.main.async { [self] in
                saving = false
                let latest = pending
                pending = nil
                switch result {
                case .success:
                    committed = next
                    // Start the newer request first, so `saving` stays true while it runs.
                    if let latest { save(latest.snapshot, finished: latest.finished) }
                    finished(.committed)
                case .failure(is ExpiredProposal):
                    if let latest { save(latest.snapshot, finished: latest.finished) }
                    finished(.expired)
                case .failure(let error):
                    finished(.failed(error))
                    latest?.finished(.failed(error))
                }
            }
        }
    }
}
