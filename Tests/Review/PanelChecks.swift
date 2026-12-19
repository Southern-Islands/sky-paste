import SwiftUI
import CryptoKit
import Foundation

@MainActor final class SyntheticHost: CaptureHold {
    var paused=false
    var storageProblem:String?
}

final class Inputs: @unchecked Sendable {
    // Tests change these inputs only between awaited calls.
    var memory = Capacity.available()
    var space = Int.max
    var now=Date(timeIntervalSince1970:1_800_000_000)
    var key:SymmetricKey?=SymmetricKey(data:Data(repeating:0xca,count:32))
}

@main enum PanelChecks {
    static let fm=FileManager.default
    static let key=SymmetricKey(data:Data(repeating:0xca,count:32))
    static let date=Date(timeIntervalSince1970:1_800_000_000)
    static func root() throws -> URL {
        let url=URL(fileURLWithPath:CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("exchange-test-"+UUID().uuidString)
        try fm.createDirectory(at:url,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        return url
    }
    static func seed(_ dir:URL,_ count:Int,_ hours:Int=24) throws -> Data {
        let store=try HistoryStore(directory:dir,now:date) {_ in key}
        let items=(0..<count).map { i in Clip(text:"FICTION-\(i)",source:"Example",date:date-Double(i*1800),board:i==0 ? "Example":nil) }
        try store.save(Snapshot(library:Library(clips:items,stack:[items[0].id]),hours:hours))
        return try HistoryStore.readSealed(dir.appendingPathComponent("History.sealed"))
    }
    static func inventory(_ url:URL) throws -> [String:Data] {
        var result=[String:Data]()
        for case let file as URL in fm.enumerator(at:url,includingPropertiesForKeys:nil)! {
            var st=stat()
            precondition(lstat(file.path,&st)==0)
            result[file.path]=(st.st_mode & S_IFMT == S_IFREG) ? try Data(contentsOf:file) : Data()
        }
        return result
    }
    @MainActor static func scenario(_ name:String) async throws {
        let root=try root()
        defer {try? fm.removeItem(at:root)}
        let dir=root.appendingPathComponent("store")
        let first=try seed(dir,3)
        let second=try seed(root.appendingPathComponent("alternate"),name=="ambiguous" ? 3:5,name=="ambiguous" ? 24:1)
        let main=dir.appendingPathComponent("History.sealed")
        let side=dir.appendingPathComponent("History.exchange")
        let other=dir.appendingPathComponent("History.recovery")
        try fm.createDirectory(at:other,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        try HistoryStore.writeExclusive(second,to:side)
        try HistoryStore.writeExclusive(first,to:other.appendingPathComponent("Prior.sealed"))
        try HistoryStore.writeExclusive(second,to:other.appendingPathComponent("Proposed.sealed"))
        let inputs=Inputs()
        let host=SyntheticHost()
        var blocker:FileHandle?
        switch name {
        case "no-memory": inputs.memory=0
        case "missing-lock": try fm.removeItem(at:dir.appendingPathComponent(".lock"))
        case "no-key": inputs.key=nil
        case "wrong-key": inputs.key=SymmetricKey(data:Data(repeating:0xbb,count:32))
        case "corrupt","corrupt-changed": try HistoryStore.writeExclusive(Data(first.prefix(22)),to:dir.appendingPathComponent("Partial.tmp"))
        case "empty-staging": try HistoryStore.writeExclusive(Data(),to:dir.appendingPathComponent("Empty.tmp"))
        case "corrupt-recovery": try HistoryStore.writeExclusive(Data(first.prefix(22)),to:other.appendingPathComponent("Displaced.sealed"))
        case "staging-wrong-key":
            try HistoryStore.writeExclusive(Data(first.prefix(22)),to:dir.appendingPathComponent("Partial.tmp"))
            inputs.key=SymmetricKey(data:Data(repeating:0xbb,count:32))
        case "v2": try HistoryStore.writeExclusive(Data("Fixture".utf8),to:dir.appendingPathComponent("index.gcm"))
        case "symlink": try fm.createSymbolicLink(at:dir.appendingPathComponent("Link.tmp"),withDestinationURL:main)
        case "hardlink": try fm.linkItem(at:main,to:dir.appendingPathComponent("Hard.tmp"))
        case "busy":
            let fd=open(dir.appendingPathComponent(".lock").path,O_RDWR | O_NONBLOCK | O_EXLOCK)
            precondition(fd>=0); blocker=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        case "many","seventeen-files":
            for i in 0..<(name=="many" ? 3:13) {
                let data=try seed(root.appendingPathComponent("more-\(i)"),i+6)
                try HistoryStore.writeExclusive(data,to:dir.appendingPathComponent("More-\(i).tmp"))
            }
        default: break
        }
        defer {try? blocker?.close()}
        let original=try inventory(dir)
        // Not contention: the lock exists but this reader cannot open it.
        let lockPath=dir.appendingPathComponent(".lock").path
        if name=="lock-access" { precondition(chmod(lockPath,0)==0) }
        if name == "missing-lock" {
            do { _ = try HistoryStore(directory:dir) { _ in fatalError("Unexpected key lookup") }; fatalError() }
            catch HistoryError.interrupted {}
            precondition(!fm.fileExists(atPath:dir.appendingPathComponent(".lock").path))
        }
        let storage=ReviewStore(source:dir,key:{inputs.key},now:{inputs.now},memory:{inputs.memory},
            space:{ _ in
                if name=="unknown-space" { throw HistoryError.disk }
                if name=="space-race" { defer { inputs.space=0 }; return inputs.space }
                return inputs.space
            }) { step,url in
            if name=="final-key" && step == .verified { inputs.key=nil }
            if name=="final-replacement" && step == .verified {
                try first.write(to:main,options:.atomic)
            }
            if name=="final-change" && step == .finalCheck {
                try HistoryStore.writeExclusive(first,to:dir.appendingPathComponent("External.tmp"))
            }
            if name=="final-damage" && step == .finalCheck {
                try Data([0]).write(to:url.appendingPathComponent("History.sealed"))
            }
            if name=="write-error" && step == .staged { throw POSIXError(.ENOSPC) }
            if name=="stage-damage" && step == .staged {
                try Data("bad".utf8).write(to:url.appendingPathComponent("Selected.tmp"))
            }
            if name=="collision" && step == .beforePublish {
                try HistoryStore.writeExclusive(Data("occupied".utf8),to:url)
            }
            if (name=="late-change" && step == .beforePublish) || (name=="post-change" && step == .afterPublish) {
                try HistoryStore.writeExclusive(first,to:dir.appendingPathComponent("External.tmp"))
            }
        }
        let flow=ReviewFlow(host:host,storage:storage)
        precondition(host.paused && host.storageProblem != nil)
        await flow.start()
        precondition(flow.selected == nil && flow.result == nil)
        let blocked:[String:ReviewStop]=["no-key":.missingKey,"wrong-key":.unreadable,"ambiguous":.ambiguous,
            "corrupt-recovery":.unreadable,"staging-wrong-key":.unreadable,"symlink":.unsafe,"hardlink":.unsafe,"busy":.busy,"lock-access":.unsafe,"v2":.unsafe,"no-memory":.memory,"missing-lock":.changed]
        if let reason=blocked[name] {
            precondition(flow.phase == .blocked(reason) && flow.rows.isEmpty,"\(name) \(flow.phase)")
            flow.pick(UUID()); flow.advance(); await flow.confirm(UUID())
            precondition(flow.phase == .blocked(reason))
        } else {
            precondition(flow.phase == .choosing,"\(name) \(flow.phase)")
            let staging=["corrupt","corrupt-changed","empty-staging"].contains(name)
            // A partial staging file is listed, never offered, and never hides authenticated versions.
            precondition(flow.unverified.count == (staging ? 1 : 0) && (!staging || flow.rows.count == 2),"\(name) \(flow.rows.count)")
            flow.advance()
            precondition(flow.phase == .choosing)
            if name=="seventeen-files" {
                precondition(flow.rows.count==15 && flow.pages==5)
                flow.turn(.max)
                precondition(flow.page==0)
                flow.turn(1)
                flow.pick(flow.rows[0].id)
                precondition(flow.selected==nil)
                flow.turn(-1)
            }
            if name=="many" {
                flow.pick(flow.rows[0].id); flow.turn(1)
                precondition(flow.selected == nil && flow.visible.count==2)
                flow.turn(-1)
            }
            let row=flow.rows.first{$0.counts.hours==1}!
            precondition(row.copies==2 && row.counts.expiring==3 && row.counts.clips==5)
            flow.pick(row.id); flow.pick(UUID())
            precondition(flow.selected==nil)
            flow.pick(row.id)
            await flow.confirm(row.id)
            precondition(flow.phase == .choosing && flow.result == nil)
            if name=="cancel" { await flow.cancel() }
            else {
                flow.advance(); precondition(flow.phase == .confirm(row.id))
                await flow.confirm(UUID()); precondition(flow.phase == .confirm(row.id))
                flow.back(); precondition(flow.selected == nil)
                flow.pick(row.id); flow.advance()
                switch name {
                case "cancel-final","many","seventeen-files": await flow.cancel()
                case "expiry": inputs.now += 1801
                case "lost-key": inputs.key=nil
                case "lost-memory": inputs.memory=0
                case "low-space": inputs.space=second.count-1
                case "prepare": inputs.space=second.count
                case "changed-key": inputs.key=SymmetricKey(data:Data(repeating:0x54,count:32))
                case "changed-chosen": try second.write(to:side,options:.atomic)
                case "lost-pause": host.paused=false
                case "new-marker": try fm.createDirectory(at:dir.appendingPathComponent("History.done-test"),withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                case "replace-unselected": try first.write(to:main,options:.atomic)
                case "replace-lock": try Data().write(to:dir.appendingPathComponent(".lock"),options:.atomic)
                case "corrupt-changed": try Data(first.prefix(23)).write(to:dir.appendingPathComponent("Partial.tmp"),options:.atomic)
                case "corrupt","empty-staging": inputs.space=second.count
                default: break
                }
                await flow.confirm(row.id)
            }
            await flow.confirm(row.id)
            if name=="prepare" || name=="corrupt" || name=="empty-staging" {
                guard flow.phase == .prepared, let file=flow.result?.appendingPathComponent("History.sealed") else {fatalError("no output \(flow.phase)")}
                let result=try HistoryStore.readSealed(file)
                precondition(result==second)
                let reopened=try HistoryStore(directory:file.deletingLastPathComponent(),now:date){_ in key}
                precondition(reopened.saved.library.clips.count==2 && reopened.saved.library.stack.count==1)
            } else if ["cancel","cancel-final","many","seventeen-files"].contains(name) {
                precondition(flow.phase == .cancelled)
            } else {
                guard case .blocked = flow.phase else { fatalError(name+" \(flow.phase)") }
                precondition(flow.result==nil)
                if ["low-space","unknown-space","space-race","write-error"].contains(name) {
                    precondition(flow.phase == .blocked(.disk))
                }
                if name=="lost-memory" { precondition(flow.phase == .blocked(.memory)) }
                if name=="corrupt-changed" { precondition(flow.phase == .blocked(.changed)) }
            }
        }
        if name=="lock-access" { precondition(chmod(lockPath,0o600)==0) }
        let remaining=try inventory(dir)
        for (path,data) in original where !(name=="corrupt-changed" && path.hasSuffix("/Partial.tmp")) {
            precondition(remaining[path]==data,"\(name) changed \(path)")
        }
        let names=try fm.contentsOfDirectory(atPath:root.path)
        if ["post-change","late-change","stage-damage","write-error"].contains(name) {
            let folder=root.appendingPathComponent(names.first{$0.contains("Prepared-")}!)
            let only=try fm.contentsOfDirectory(atPath:folder.path)
            precondition(only==["Selected.tmp"])
        }
        if name.hasPrefix("final-") {
            let output=root.appendingPathComponent(names.first{$0.hasPrefix("Prepared-")}!)
            do {
                _ = try HistoryStore(directory:output,now:date){ _ in fatalError("unconfirmed output opened") }
                fatalError("quarantine missing")
            } catch HistoryError.interrupted {}
        }
        if name=="collision" {
            let file=root.appendingPathComponent(names.first{$0.hasPrefix("Prepared-")}!)
            let occupied=try Data(contentsOf:file)
            precondition(occupied==Data("occupied".utf8))
        }
        if !["prepare","corrupt","empty-staging","collision","post-change","final-change","final-damage","final-replacement","final-key"].contains(name) {
            precondition(!names.contains{$0.hasPrefix("Prepared-")})
        }
        if !["prepare","corrupt","empty-staging","late-change","post-change","collision","stage-damage","space-race","write-error","final-change","final-damage","final-replacement","final-key"].contains(name) {
            precondition(!names.contains{$0.contains("Prepared-")})
        }
        precondition(host.paused && host.storageProblem != nil && NSApp == nil)
        print("PASS",name)
    }
    @MainActor static func main() async throws {
        precondition(NSApp == nil)
        for name in ["prepare","cancel","cancel-final","no-key","wrong-key","ambiguous","corrupt","busy","lock-access","symlink","hardlink",
                     "corrupt-changed","empty-staging","corrupt-recovery","staging-wrong-key",
                     "seventeen-files","many","v2","lost-pause","lost-key","expiry","new-marker","replace-lock","replace-unselected",
                     "collision","stage-damage","late-change","post-change","changed-key","changed-chosen",
                     "missing-lock","no-memory","lost-memory","low-space","space-race","unknown-space",
                     "write-error","final-change","final-damage","final-replacement","final-key"] { try await scenario(name) }
    }
}
