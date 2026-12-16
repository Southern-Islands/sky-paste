import Foundation
import CryptoKit
import Security

enum HistoryError: Error { case unavailable, invalid, busy }

enum HistoryKey {
    // Use the user's local file-based macOS Keychain (normally login).
    // No sync or data-protection access group is requested by this ad hoc build.
    static func local(create: Bool) throws -> SymmetricKey {
        let item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "local.offlineclipboard.Shelf.history",
            kSecAttrAccount: "history-v1"
        ]
        var query = item
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let bytes = result as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        guard create, status == errSecItemNotFound else { throw HistoryError.unavailable }
        let key = SymmetricKey(size: .bits256)
        var attributes = item
        attributes[kSecAttrLabel] = "Offline Clipboard History"
        attributes[kSecValueData] = key.withUnsafeBytes { Data($0) }
        guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else {
            throw HistoryError.unavailable
        }
        return key
    }
}

struct Snapshot: Codable, Equatable {
    var library: Library
    var hours: Int
}

// One writer per history directory. Authenticate before decoding or showing any data.
final class HistoryStore {
    private static let header = Data("OfflineClipboard/v1".utf8)
    private let lock: FileHandle
    private let file: URL
    private let key: SymmetricKey
    private(set) var saved: Snapshot

    static func local() throws -> HistoryStore {
        let root = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        return try HistoryStore(directory: root.appendingPathComponent("local.offlineclipboard.Shelf"),
                                keyProvider: HistoryKey.local)
    }

    init(directory: URL, now: Date = Date(), keyProvider: (Bool) throws -> SymmetricKey) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        let attrs = try fm.attributesOfItem(atPath: directory.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              attrs[.ownerAccountID] as? UInt32 == getuid(),
              let mode = attrs[.posixPermissions] as? Int, mode & 0o077 == 0 else {
            throw HistoryError.unavailable
        }
        let fd = open(directory.appendingPathComponent(".lock").path,
                      O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
        guard fd >= 0 else { throw HistoryError.busy }
        lock = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        file = directory.appendingPathComponent("History.sealed")
        var info = stat()
        if lstat(file.path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG, info.st_size <= 80 * 1024 * 1024 else {
                throw HistoryError.invalid
            }
            key = try keyProvider(false)
            let bytes = try Data(contentsOf: file)
            guard bytes.starts(with: Self.header) else { throw HistoryError.invalid }
            let box = try AES.GCM.SealedBox(combined: bytes.dropFirst(Self.header.count))
            let clear = try AES.GCM.open(box, using: key, authenticating: Self.header)
            saved = try PropertyListDecoder().decode(Snapshot.self, from: clear)
            guard [1, 24, 168, 720].contains(saved.hours) else { throw HistoryError.invalid }
            var fresh = saved
            fresh.library.prune(hours: fresh.hours, now: now)
            try save(fresh)
        } else {
            guard errno == ENOENT else { throw HistoryError.unavailable }
            key = try keyProvider(true)
            saved = Snapshot(library: Library(), hours: 24)
        }
    }

    func save(_ next: Snapshot) throws {
        guard saved != next else { return }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let box = try AES.GCM.seal(encoder.encode(next), using: key, authenticating: Self.header)
        guard let data = box.combined else { throw HistoryError.invalid }

        // Create only ciphertext on disk, then replace the prior file in one rename.
        let tmp = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".tmp")
        let fd = open(tmp.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw HistoryError.unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try handle.write(contentsOf: Self.header + data)
        try handle.synchronize()
        try handle.close()
        guard rename(tmp.path, file.path) == 0 else { throw HistoryError.unavailable }
        saved = next
    }
}
