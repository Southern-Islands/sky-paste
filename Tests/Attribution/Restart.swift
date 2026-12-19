import AppKit
import CryptoKit

// Compile once with the untouched baseline and again with the candidate.
// Each mode runs in a separate process against a new temporary synthetic store.
@main enum RestartChecks {
    static let key = SymmetricKey(data: Data(repeating: 0x61, count: 32))
    static let anchor = Date(timeIntervalSince1970: 1_800_000_000)
    static let legacy = UUID(uuidString: "F0000000-0000-4000-8000-000000000001")!
    @MainActor static func main() async throws {
        precondition(NSApp == nil)
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let phase = CommandLine.arguments[2]
        let store = try HistoryStore(directory:root, now:anchor+60) { create in
            precondition(create == (phase == "legacy"))
            return key
        }
        var state = store.saved
        #if PRIOR_READER
        if phase == "legacy" {
            let sample = Clip(id:legacy,text:"Old fixture",source:"Safari",date:anchor,title:"Legacy",board:"Board")
            state.library.add(sample); state.library.toggleStack(legacy)
            state.hours = 168
            try store.save(state)
        } else {
            precondition(phase == "downgrade" && state.hours == 168 && state.library.clips.count == 9)
            precondition(state.library.queued.map(\.text) == ["Old fixture","New fixture","Dynamic fixture"])
            precondition(state.library.queued[1].sourceApp == .safari)
            let dynamic = state.library.queued[2]
            precondition(dynamic.sourceApp == nil && dynamic.reportedAppV1 == "dev.fixture.writer-42")
            precondition(dynamic.source == "Atelier 夜" && dynamic.board == "Studio" && dynamic.rich == Data([9,8,7]))
            state.hours = 720
            try store.save(state)
        }
        #else
        let cache = SourceArtwork(resolve: { app in
            guard [.safari, .arbitrary].contains(app) else { return nil }
            return { phase == "missing" ? nil : Fixture.bytes }
        })
        func presentation(_ clip: Clip) async -> SourcePresentation {
            await cache.load(cache.request(for:clip))
            return SourcePresentation(clip,cache.badge(for:clip))
        }
        let old = state.library.queued[0]
        precondition(old.id == legacy && old.sourceApp == nil && old.source == "Safari" && old.board == "Board")
        let oldPresentation = await presentation(old)
        precondition(oldPresentation.badge == nil && oldPresentation.tag == .gray)
        switch phase {
        case "upgrade":
            precondition(state.hours == 168 && state.library.clips.count == 1)
            var new = Fixture.sample(.safari,"New fixture")
            new.board = "Reading"
            state.library.add(new)
            state.library.toggleStack(new.id)
            var dynamic = Fixture.sample(.arbitrary,"Dynamic fixture")
            dynamic.board = "Studio"
            dynamic.rich = Data([9,8,7])
            state.library.add(dynamic)
            state.library.toggleStack(dynamic.id)
            state.library.add(Fixture.run(Fixture.identity(.safari),nil,text:"Unknown fixture")!)
            let sender = Fixture.identity(.safari)
            state.library.add(Fixture.run(sender,"org.fixture.unknown_sender",text:"Ambiguous marker")!)
            for step in [1,2] {
                var sample = 0
                let result = Clipboard.capture(ignored:"",revision:42,previous:Fixture.prior,ownPID:99,
                    identity:{
                        defer { sample += 1 }
                        return CaptureIdentity(pid:sender.pid,launched:sender.launched,id:sender.id,name:sender.name,
                                               path:sender.path,unique:sample < step)
                    },count:{42},items:{[Fixture.item(step == 1 ? nil : sender.id,"Ambiguous instance \(step)")]},
                    now:{anchor+0.6},verify:Fixture.verify)
                precondition(result?.source == "Unknown" && result?.reportedAppV1 == nil)
                state.library.add(result!)
            }
            state.library.add(Clip(text:"Mismatched fixture",source:"Finder",reportedAppV1:"com.apple.Safari",date:anchor))
            state.library.add(Clip(text:"Future fixture",source:"Safari",reportedAppV1:"future.mock",date:anchor))
            try store.save(state)
            let encrypted = try Data(contentsOf: root.appendingPathComponent("History.sealed"))
            precondition(encrypted.starts(with:Data("OfflineClipboard/v1".utf8)))
            for value in ["Dynamic fixture","dev.fixture.writer-42","Atelier 夜","New fixture","Safari","com.apple.Safari","reportedAppV1","Reading"] {
                precondition(encrypted.range(of: Data(value.utf8)) == nil)
            }
        case "reopen","missing","return","rollback":
            precondition(state.library.clips.count == 9 && state.library.queued.map(\.text) == ["Old fixture","New fixture","Dynamic fixture"])
            let new = state.library.queued[1]
            precondition(new.board == "Reading" && new.date == anchor + 0.6)
            let p = await presentation(new)
            let dynamic = state.library.queued[2]
            precondition(dynamic.sourceApp == .arbitrary && dynamic.board == "Studio" && dynamic.rich == Data([9,8,7]))
            let d = await presentation(dynamic)
            precondition(new.sourceApp == .safari && state.hours == (phase == "rollback" ? 720 : 168))
            if phase == "missing" {
                precondition(p.badge == nil && p.tag == .gray && p.spoken == "Reported source Safari")
                precondition(d.badge == nil && d.tag == .gray && d.spoken == "Reported source Atelier 夜")
            } else {
                precondition(p.badge != nil && p.tag == .blue && p.spoken == "Reported source Safari")
                precondition(d.badge != nil && d.spoken == "Reported source Atelier 夜")
            }
            let retained = state.library.clips.filter { $0.text.hasPrefix("Ambiguous ") }
            precondition(Set(retained.map(\.text)) == ["Ambiguous marker","Ambiguous instance 1","Ambiguous instance 2"])
            precondition(retained.allSatisfy { $0.source == "Unknown" && $0.reportedAppV1 == nil })
            for c in state.library.clips where c.id != new.id && c.id != dynamic.id {
                let unresolved = await presentation(c)
                precondition(unresolved.tag == .gray && unresolved.badge == nil && unresolved.spoken == "Unknown source")
            }
        default: fatalError("Unexpected phase")
        }
        #endif
        precondition(NSApp == nil)
        print("Isolated restart passed",phase)
    }
}
