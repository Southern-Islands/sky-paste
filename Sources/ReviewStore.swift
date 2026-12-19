import Foundation
import CryptoKit
import Darwin

enum ReviewStop: Error, Equatable {
    case missingKey, unsafe, busy, unreadable, ambiguous, changed, invalidChoice, output, pausedRequired, memory, disk
}

struct ReviewCounts: Hashable, Sendable {
    let clips, pins, stack, hours, expiring: Int
    init(_ s: Snapshot, at date: Date) throws {
        let l = s.library
        guard Capacity.fits(l.estimatedBytes()) else { throw ReviewStop.memory }
        let ids = Set(l.clips.map(\.id))
        guard ids.count == l.clips.count,
              Set(l.stack).count == l.stack.count, Set(l.stack).isSubset(of: ids),
              l.clips.allSatisfy({ ($0.bytes > 0 && $0.bytes < Int.max) && $0.date.timeIntervalSince1970.isFinite }) else { throw ReviewStop.unreadable }
        clips = l.clips.count
        pins = l.clips.count(where: \.pinned)
        stack = l.stack.count
        hours = s.hours
        expiring = l.expiringCount(hours:hours, now:date)
    }
}

struct VersionRow: Identifiable, Sendable {
    let id = UUID()
    let label: String
    let counts: ReviewCounts
    let copies: Int
}

// Authenticated versions are selectable. Unverified staging artifacts are only listed:
// they stay in place, take part in every change check, and are never prepared.
struct ReviewChoices: Sendable {
    let rows: [VersionRow]
    let unverified: [String]
}

private struct Stamp: Equatable {
    let device: dev_t, inode: ino_t, size: off_t, mode: mode_t
    let m, mn, c, cn: Int
    init(_ s: stat, folder: Bool) throws {
        guard s.st_uid == getuid(), s.st_mode & 0o077 == 0,
              s.st_mode & S_IFMT == (folder ? S_IFDIR : S_IFREG),
              folder || (s.st_nlink == 1 && s.st_size >= 0) else { throw ReviewStop.unsafe }
        device=s.st_dev; inode=s.st_ino; size=s.st_size; mode=s.st_mode
        m=s.st_mtimespec.tv_sec; mn=s.st_mtimespec.tv_nsec
        c=s.st_ctimespec.tv_sec; cn=s.st_ctimespec.tv_nsec
    }
    init(_ url: URL, folder: Bool = false) throws {
        var st = stat()
        guard lstat(url.path,&st) == 0 else { throw ReviewStop.changed }
        try self.init(st,folder:folder)
    }
}

private struct Entry: Equatable {
    let stamp: Stamp
    let digest: SHA256.Digest
    // Nil only for a top-level staging file that did not authenticate.
    let summary: ReviewCounts?
}

// Only metadata and hashes survive a scan. Compare both names and file identities,
// including empty marker directories and the locked file. Never open a source for writing.
private struct Inventory: Equatable {
    var layout: [String:Stamp] = [:]
    var entries: [String:Entry] = [:]
    // Only staging files written directly in the history folder qualify.
    static func isStaging(_ path: String) -> Bool { !path.contains("/") && path.hasSuffix(".tmp") }
    static func inspect(_ dir: URL, lock: Stamp, key: SymmetricKey, now: Date,
                        memory: () -> Int) throws -> Self {
        var result = Self()
        let fm = FileManager.default
        let top = try Stamp(dir,folder:true)
        let lockURL = dir.appendingPathComponent(".lock")
        guard try Stamp(lockURL) == lock else { throw ReviewStop.changed }
        result.layout["."] = top
        result.layout[".lock"] = lock
        let names = try fm.contentsOfDirectory(atPath:dir.path)
        var metadata = 0
        func account(_ name: String) throws {
            metadata = Capacity.sum(metadata, Capacity.sum(name.utf8.count, MemoryLayout<Entry>.stride))
            guard Capacity.fits(metadata, available: memory()) else { throw ReviewStop.memory }
        }
        var paths = [String]()
        for name in names where name != ".lock" {
            try account(name)
            if name == "History.recovery" || name.hasPrefix("History.done-") {
                let folder = dir.appendingPathComponent(name)
                result.layout[name] = try Stamp(folder,folder:true)
                let leaves = try fm.contentsOfDirectory(atPath:folder.path)
                for leaf in leaves {
                    guard ["Prior.sealed","Proposed.sealed","Displaced.sealed"].contains(leaf)
                        else { throw ReviewStop.unsafe }
                    try account(leaf)
                    paths.append(name + "/" + leaf)
                }
            } else if name == "History.sealed" || name == "History.exchange" || name.hasSuffix(".tmp") {
                paths.append(name)
            } else { throw ReviewStop.unsafe }
        }
        guard !paths.isEmpty, names.contains(where:{ $0 != ".lock" && $0 != "History.sealed" })
            else { throw ReviewStop.unsafe }
        var failed = false
        for path in paths.sorted() {
            try autoreleasepool {
                let file = dir.appendingPathComponent(path)
                let stamp = try Stamp(file)
                let data = try HistoryStore.readSealed(file, available: memory())
                guard try Stamp(file) == stamp else { throw ReviewStop.changed }
                // Each path authenticates independently, even a byte-identical duplicate.
                let digest = SHA256.hash(data:data)
                do {
                    let snapshot = try HistoryStore.authenticate(data, with:key)
                    let summary = try ReviewCounts(snapshot, at:now)
                    result.entries[path] = Entry(stamp:stamp,digest:digest,summary:summary)
                } catch HistoryError.memory { throw ReviewStop.memory }
                  catch ReviewStop.memory { throw ReviewStop.memory }
                  catch {
                      // An interrupted save can leave a short or empty staging file.
                      // Keep its identity and digest so any change still stops review.
                      // Every other unverifiable file still blocks the whole review.
                      if isStaging(path) { result.entries[path] = Entry(stamp:stamp,digest:digest,summary:nil) }
                      else { failed = true }
                  }
            }
        }
        guard !failed, result.entries.values.contains(where: { $0.summary != nil }) else { throw ReviewStop.unreadable }
        for (path,expected) in result.layout {
            guard try Stamp(dir.appendingPathComponent(path),folder:path != ".lock") == expected
                else { throw ReviewStop.changed }
        }
        for (path,entry) in result.entries {
            guard try Stamp(dir.appendingPathComponent(path)) == entry.stamp else { throw ReviewStop.changed }
        }
        return result
    }
}

actor ReviewStore {
    enum Checkpoint { case staged, beforePublish, afterPublish, finalCheck, verified }
    typealias Supply = @Sendable () -> SymmetricKey?
    private let source: URL
    private let writerLock: FileHandle?
    private let memory: @Sendable () -> Int
    private let space: @Sendable (URL) throws -> Int
    private let provide: Supply
    private let clock: @Sendable () -> Date
    private let checkpoint: @Sendable (Checkpoint, URL) throws -> Void
    private var lock: FileHandle?
    private var lockStamp: Stamp?
    private var original: Inventory?
    private var choices = [UUID:String]()
    private var started = false

    init(source:URL, key: @escaping Supply, now: @escaping @Sendable () -> Date = {Date()},
         writerLock: FileHandle? = nil,
         memory: @escaping @Sendable () -> Int = { Capacity.available() },
         space: @escaping @Sendable (URL) throws -> Int = { try HistoryStore.freeBytes($0) },
         checkpoint: @escaping @Sendable (Checkpoint,URL) throws -> Void = {_,_ in}) {
        self.writerLock=writerLock; self.memory=memory; self.space=space
        self.source=source; provide=key; clock=now; self.checkpoint=checkpoint
    }
    func close() {
        choices.removeAll(); original=nil
        if writerLock == nil { try? lock?.close() }
        lock=nil; lockStamp=nil
    }
    private func key() throws -> SymmetricKey {
        guard let value=provide(), value.bitCount == 256 else { throw ReviewStop.missingKey }
        return value
    }
    private func scan() throws -> Inventory {
        var info = stat()
        guard let stamp=lockStamp, let lock, fstat(lock.fileDescriptor, &info) == 0,
              try Stamp(info, folder:false) == stamp else { throw ReviewStop.changed }
        return try Inventory.inspect(source,lock:stamp,key:key(),now:clock(),memory:memory)
    }
    // Application Support may be readable by others. Its private children must not be.
    private func checkParent() throws {
        var st = stat()
        guard lstat(source.deletingLastPathComponent().path, &st) == 0,
              st.st_mode & S_IFMT == S_IFDIR, st.st_uid == getuid(), st.st_mode & 0o022 == 0
        else { throw ReviewStop.unsafe }
    }
    private func validate() throws {
        try checkParent()
        guard let original, try scan() == original else { throw ReviewStop.changed }
    }
    func begin() throws -> ReviewChoices {
        guard !started else { throw ReviewStop.invalidChoice }
        started=true
        do {
            guard source.isFileURL, source.path == source.resolvingSymlinksInPath().path else {
                throw ReviewStop.unsafe
            }
            try checkParent()
            _ = try Stamp(source,folder:true)
            let file=source.appendingPathComponent(".lock")
            let named=try Stamp(file)
            if let writerLock {
                // The shelf retains the failed, quiescent writer and its unsaved snapshot.
                lock = writerLock
            } else {
                let fd=open(file.path,O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK)
                // Only a held lock means another writer. Any other failure still stops the review.
                let openError=errno
                guard fd >= 0 else { throw openError == EWOULDBLOCK ? ReviewStop.busy : ReviewStop.unsafe }
                lock=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
            }
            var info=stat()
            guard let lock, fstat(lock.fileDescriptor,&info)==0, try Stamp(info,folder:false)==named,
                  named.size==0 else { throw ReviewStop.unsafe }
            lockStamp=named
            let inventory=try scan()
            var seen=Set<ReviewCounts>(), rows=[VersionRow](), unverified=[String]()
            let groups=Dictionary(grouping:inventory.entries.keys,by:{ inventory.entries[$0]!.digest })
            for paths in groups.values.map({$0.sorted()}).sorted(by:{$0[0] < $1[0]}) {
                let path=paths[0]
                guard let counts=inventory.entries[path]!.summary else {
                    unverified.append("Unverified staging file" + (paths.count>1 ? " · \(paths.count) identical files" : ""))
                    continue
                }
                guard seen.insert(counts).inserted else { throw ReviewStop.ambiguous }
                let label: String
                switch path {
                case "History.sealed": label="Main file"
                case "History.exchange": label="Exchange file"
                case "History.recovery/Prior.sealed": label="Prior save"
                case "History.recovery/Proposed.sealed": label="Proposed save"
                case "History.recovery/Displaced.sealed": label="Displaced file"
                default: label="Retained file"
                }
                let row=VersionRow(label:label,counts:counts,copies:paths.count)
                rows.append(row); choices[row.id]=path
            }
            original=inventory
            return ReviewChoices(rows:rows,unverified:unverified)
        } catch { close(); throw error }
    }

    // Never promote a candidate into the source. Failed outputs remain quarantined.
    func prepare(_ consent: ConfirmedVersion) throws -> URL {
        let id=consent.id
        defer { close() }
        guard let path=choices[id], let entry=original?.entries[path], let summary=entry.summary else {
            throw ReviewStop.invalidChoice
        }
        try validate()
        let parent=source.deletingLastPathComponent()
        let name="Prepared-" + UUID().uuidString
        let stage=parent.appendingPathComponent("." + name + ".pending")
        let output=parent.appendingPathComponent(name)
        let selected=source.appendingPathComponent(path)
        func requireSpace() throws {
            guard let size = Int(exactly: entry.stamp.size), size > 0,
                  let free = try? space(parent), free >= size else { throw ReviewStop.disk }
        }
        try requireSpace()
        guard mkdir(stage.path,0o700)==0 else { throw ReviewStop.output }
        let file=stage.appendingPathComponent("Selected.tmp")
        try autoreleasepool {
            let bytes=try HistoryStore.readSealed(selected,available:memory())
            guard SHA256.hash(data:bytes)==entry.digest, try Stamp(selected)==entry.stamp else {
                throw ReviewStop.changed
            }
            try requireSpace()
            try HistoryStore.writeExclusive(bytes,to:file)
        }
        let folderStamp=try Stamp(stage,folder:true), fileStamp=try Stamp(file)
        func verify(_ folder:URL, final:Bool = false) throws {
            let dir=try Stamp(folder,folder:true)
            let names = Set(try FileManager.default.contentsOfDirectory(atPath:folder.path))
            guard dir.device==folderStamp.device, dir.inode==folderStamp.inode,
                  names == (final ? ["History.sealed","History.recovery"] : ["Selected.tmp"]) else {
                throw ReviewStop.output
            }
            let url=folder.appendingPathComponent(final ? "History.sealed" : "Selected.tmp")
            let before=try Stamp(url)
            guard before.device == fileStamp.device, before.inode == fileStamp.inode,
                  final || before == fileStamp else { throw ReviewStop.output }
            try autoreleasepool {
                let data=try HistoryStore.readSealed(url,available:memory())
                guard SHA256.hash(data:data)==entry.digest, try HistoryStore.matches(selected,data),
                      try ReviewCounts(HistoryStore.authenticate(data,with:key()),at:clock())==summary,
                      try Stamp(url)==before else { throw ReviewStop.changed }
            }
        }
        try checkpoint(.staged,stage)
        try verify(stage)
        try checkpoint(.beforePublish,output)
        try validate()
        try verify(stage)
        guard renamex_np(stage.path,output.path,UInt32(RENAME_EXCL))==0 else { throw ReviewStop.output }
        try checkpoint(.afterPublish,output)
        try validate()
        try verify(output)
        // Even a crash after the final file rename must block ordinary startup.
        let marker=output.appendingPathComponent("History.recovery")
        let temporary=output.appendingPathComponent("Selected.tmp")
        let completed=output.appendingPathComponent("History.sealed")
        guard mkdir(marker.path,0o700)==0 else { throw ReviewStop.output }
        let markerStamp = try Stamp(marker,folder:true)
        guard renamex_np(temporary.path,completed.path,UInt32(RENAME_EXCL))==0 else { throw ReviewStop.output }
        try checkpoint(.finalCheck,output)
        try validate()
        let completedStamp = try Stamp(completed)
        let outputStamp = try Stamp(output,folder:true)
        try verify(output,final:true)
        try checkpoint(.verified,output)
        try validate()
        guard try Stamp(output,folder:true) == outputStamp, try Stamp(completed) == completedStamp,
              try Stamp(marker,folder:true)==markerStamp, rmdir(marker.path)==0 else { throw ReviewStop.output }
        return output
    }
}
