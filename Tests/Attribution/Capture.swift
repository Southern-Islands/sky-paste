import AppKit

@main enum CaptureChecks {
    static func focusEvidence() {
        let editor = SourceApp.textEditor
        let app = Fixture.identity(editor)
        let focus = FocusSample(pid: app.pid, launched: Fixture.origin - 10, id: editor.rawValue)
        let prior = RevisionSample(count: 41, time: Fixture.origin, focus: focus)
        func capture(_ marker: String?, previous: RevisionSample?, age: Double = 0.6,
                     ignored: String = "", verified: Bool = true) -> (clip: Clip?, hint: String?) {
            var hint: String?
            let clip = Clipboard.capture(ignored: ignored, revision: 42, previous: previous, ownPID: 99,
                identity: { app }, count: { 42 }, items: { [Fixture.item(marker)] },
                now: { Fixture.origin + age }, verify: { verified && Fixture.verify($0, $1) },
                memory: { 128 << 20 }, onMissingMarker: { hint = $0 })
            return (clip, hint)
        }
        func unknown(_ result: (clip: Clip?, hint: String?)) {
            precondition(result.clip?.text == "Synthetic note" && result.clip?.source == "Unknown")
            precondition(result.clip?.reportedAppV1 == nil && result.hint == nil)
        }
        let estimate = capture(nil, previous: prior)
        precondition(estimate.hint == editor.name && estimate.clip?.source == "Unknown")
        precondition(estimate.clip?.reportedAppV1 == nil && estimate.clip?.matches(editor.name) == false)
        var switched = prior
        switched.focus = FocusSample(pid: 101, launched: focus.launched, id: focus.id)
        unknown(capture(nil, previous: switched))
        unknown(capture(nil, previous: Fixture.prior))
        let missed = RevisionSample(count: 40, time: prior.time, focus: focus)
        unknown(capture(nil, previous: missed))
        unknown(capture(nil, previous: prior, age: 1.3))
        unknown(capture(nil, previous: prior, verified: false))
        unknown(capture(editor.rawValue, previous: prior, verified: false))
        unknown(capture(SourceApp.mail.rawValue, previous: prior))
        let report = capture(editor.rawValue, previous: switched)
        precondition(report.clip?.sourceApp == editor && report.hint == nil)
        let excluded = capture(nil, previous: prior, ignored: editor.rawValue)
        precondition(excluded.clip == nil && excluded.hint == nil)
        precondition(capture(SourceApp.mail.rawValue, previous: prior, ignored: SourceApp.mail.rawValue).clip == nil)

        // The reader saw a switch on revision 41, but the editor is back at completion.
        let other = Fixture.identity(.notes)
        var identities = [app, app, other]
        var interrupted = false
        let rejected = Clipboard.capture(ignored: "", revision: 41, previous: nil, ownPID: 99,
            identity: { identities.removeFirst() }, count: { 41 }, items: { [Fixture.item(nil)] },
            now: { Fixture.origin }, verify: Fixture.verify, memory: { 128 << 20 },
            onForegroundInterruption: { interrupted = true })
        precondition(rejected == nil && interrupted)
        var sample: RevisionSample? = prior
        let returned = app.finishObservation(&sample, interrupted: interrupted, sameRevision: true, current: { app })
        precondition(returned != nil && sample?.focus == nil)
        unknown(capture(nil, previous: sample))
        precondition(capture(editor.rawValue, previous: sample).clip?.sourceApp == editor)

        // A switch first seen on the main queue must also invalidate the sample.
        sample = prior
        let changed = app.finishObservation(&sample, interrupted: false, sameRevision: true, current: { other })
        precondition(changed == nil && sample?.focus == nil && sample?.isTimely(42, now: Fixture.origin + 0.6) == true)
        unknown(capture(nil, previous: sample))
        sample = prior
        let stable = app.finishObservation(&sample, interrupted: false, sameRevision: true, current: { app })
        precondition(stable != nil && capture(nil, previous: sample).hint == editor.name)
    }

    static func main() {
        precondition(NSApp == nil)
        focusEvidence()
        var n = 0
        func check(_ result: Bool, _ name: String) {
            precondition(result,name)
            n += 1
        }
        let app = Fixture.identity(.safari)
        let id = SourceApp.safari.rawValue
        let t = Fixture.origin
        func neutral(_ clip: Clip?, _ reason: String) {
            check(clip != nil && clip?.sourceApp == nil && clip?.reportedAppV1 == nil && clip?.source == "Unknown",reason)
        }
        func identity(_ pid: Int32 = 100, _ launch: Date? = Fixture.origin - 10, _ name: String? = "Safari",
                      _ path: String? = "/Applications/Safari.app", _ unique: Bool = true, _ owner: String? = "com.apple.Safari") -> CaptureIdentity {
            .init(pid:pid, launched:launch, id:owner, name:name, path:path, unique:unique)
        }
        for a in SourceApp.samples {
            let c = Fixture.sample(a)
            check(c.sourceApp == a && c.source == a.name, "stable fixture")
            neutral(Fixture.run(Fixture.identity(a),nil),"no marker")
            let out = Clipboard.output(c,plain:false)!
            check(out.types == [.string] && out.string(forType:.string) == c.text, "no metadata on output")
        }
        check(Fixture.run(app,"") == nil,"empty declared source")
        for bad in ["  ",",","org.fixture.unknown_sender", ".", ".trick", "com..apple", "com.apple.Safari.", " \(id)", "\(id)\n", "\(id),com.apple.mail", String(repeating:"a",count:256)] {
            neutral(Fixture.run(app,bad),"unknown or malformed marker")
        }
        for other in ["com.apple.mail",id.lowercased(),"com.apple.Safari.extra","test.unsupported"] {
            neutral(Fixture.run(app,other),"conflict or spoof")
        }
        neutral(Fixture.run(identity(100,t-1,"Safari","/Applications/Safari.app",true,"test.other"),"test.other"),"same name different ID")
        neutral(Fixture.run(identity(100,t-1,"Mail"),id),"name conflict")
        neutral(Fixture.run(identity(100,t-1,nil),id),"missing name")
        neutral(Fixture.run(identity(100,nil),id),"unknown launch")
        neutral(Fixture.run(identity(100,t+0.1),id),"launch after prior sample")
        neutral(Fixture.run(identity(100,t-1,"Safari",nil),id),"missing bundle location")
        neutral(Fixture.run(identity(100,t-1,"Safari","/Other/Safari.app"),id),"wrong location")
        neutral(Fixture.run(identity(100,t-1,"Safari",app.path,false),id),"multiple app candidates")
        check(Fixture.run(identity(100,t-1,"Safari","/System/Cryptexes/App/System/Applications/Safari.app"),id)?.sourceApp == nil,"unconfirmed alternate path")
        check(Fixture.run(identity(100,t-1,"Safari","/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"),id)?.sourceApp == nil,"unconfirmed resolved path")
        let padded = identity(100,t-1,"Safari",app.path,true," com.apple.Safari")
        neutral(Fixture.run(padded,id),"unrecognized foreground ID")
        check(Fixture.run(padded,id,ignored:id) == nil,"padded ignored app")
        for raw in ["org.fixture.unknown_sender", " ORG.fixture.unknown_sender ", "other,org.fixture.unknown_sender"] {
            check(Fixture.run(app,raw,ignored:"org.fixture.unknown_sender") == nil,"ignored reported source")
        }
        neutral(Fixture.run(app,id,prior:.init(count:Int.max,time:t)),"wrapped counter")
        neutral(Fixture.run(app,id,prior:nil),"no baseline after restart or resume")
        neutral(Fixture.run(app,id,prior:.init(count:40,time:t)),"missed changes")
        neutral(Fixture.run(app,id,prior:.init(count:42,time:t)),"same revision")
        neutral(Fixture.run(app,id,age:1.21),"stale")
        neutral(Fixture.run(app,id,age:-0.01),"clock reversed")
        check(Fixture.run(app,id,age:1.19)?.sourceApp == .safari,"fresh")
        for a in [nil, identity(99), identity(0), identity(100,t-1,"Safari",nil,true,nil)] {
            check(Fixture.run(a,id) == nil, "missing identity, own app or missing ID")
        }
        check(Fixture.run(app,id,ignored:"COM.APPLE.SAFARI") == nil,"active ignored")
        check(Fixture.run(app,"com.apple.mail",ignored:"com.apple.Mail") == nil,"reported ignored")
        var reads = 0
        let focused = RevisionSample(count: 41, time: t, focus: FocusSample(pid: app.pid, launched: t-10, id: id))
        func scripted(_ identities: [CaptureIdentity?], _ revisions: [Int], _ values: [NSPasteboardItem],
                      ignored: String = "", memory: Int = Capacity.available(),
                      onMissingMarker: (String?) -> Void = { _ in }, limit: () -> Void = {}) -> Clip? {
            var a = identities[...], b = revisions[...]
            return Clipboard.capture(ignored:ignored,revision:42,previous:focused,ownPID:99,
                    identity:{ a.removeFirst() },count:{ b.removeFirst() },
                    items:{ reads += 1; return values },now:{ t+0.6 },verify:Fixture.verify,memory:{ memory },
                    onMissingMarker:onMissingMarker,onFailure:{ _ in limit() })
        }
        let stable = [app,app,app], counts = [42,42,42], only = [Fixture.item(id)]
        func isolated(_ response: ClipboardCaptureResponse,
                      failure: (Library.Admission) -> Void = { _ in }) -> Clip? {
            var identities = stable[...], revisions = counts[...]
            return Clipboard.capture(ignored: "", revision: 42, previous: focused, ownPID: 99,
                identity: { identities.removeFirst() }, count: { revisions.removeFirst() },
                acquire: { response }, now: { t + 0.6 }, verify: Fixture.verify, onFailure: failure)
        }
        let isolatedRich = Data("Bounded rich format".utf8)
        let isolatedResponse = ClipboardCaptureResponse(revision: 42,
            clip: Clip(text: "Helper payload", rich: isolatedRich, source: "Unknown"), marker: id, issue: nil)
        let isolatedClip = isolated(isolatedResponse)
        check(isolatedClip?.text == "Helper payload" && isolatedClip?.rich == isolatedRich &&
              isolatedClip?.sourceApp == .safari, "isolated capture preserves payload and attribution")
        var isolatedFailure: Library.Admission?
        let resourceResponse = ClipboardCaptureResponse(revision: 42, clip: nil, marker: nil, issue: .resource)
        check(isolated(resourceResponse, failure: { isolatedFailure = $0 }) == nil && isolatedFailure == .unreadable,
              "isolated resource failure stays recoverable")
        check(scripted(stable,counts,only,ignored:id) == nil && reads == 0,"privacy before item access")
        var stableHint: String?
        let markerless = scripted(stable, counts, [Fixture.item(nil)], onMissingMarker: { stableHint = $0 })
        neutral(markerless, "focus estimate stays out of the clip")
        check(stableHint == app.name, "unique foreground qualifies before varying the instance count")
        let multiple = identity(100,t-10,"Safari",app.path,false)
        for mask in 0..<7 {
            let samples = (0..<3).map { (mask & (1 << $0)) == 0 ? multiple : app }
            for marker in [nil, id, "org.fixture.unknown_sender", "com.apple.mail"] {
                let value = Fixture.item(marker,"Preserve me")
                let rich = Data("Synthetic rich format".utf8)
                value.setData(rich,forType:.rtf)
                var hints: [String?] = []
                let result = scripted(samples,counts,[value],onMissingMarker:{ hints.append($0) })
                neutral(result,"ambiguous instance count")
                check(hints == (marker == nil ? [nil] : []),"only a missing marker reaches fallback, without a hint")
                check(result?.text == "Preserve me" && result?.rich == rich,"retain payload")
                check(scripted(samples,[42,42,43],[value]) == nil,"revision takes precedence")
            }
        }
        for sequence in [[43],[42,43],[42,42,43]] {
            check(scripted(stable,sequence,only) == nil,"revision changed")
        }
        for newer in [nil, Fixture.identity(.notes), identity(101), identity(100,t-1),identity(100,t-10,"Other")] {
            check(scripted([app,newer,app],counts,only) == nil,"mid-read switch or observed switch back")
            check(scripted([app,app,newer],counts,only) == nil,"change during decode")
        }
        check(scripted(stable,counts,[]) == nil && scripted(stable,counts,only+only) == nil,"item count")
        let concealed = Fixture.item(id)
        concealed.setData(Data(),forType:.init("org.nspasteboard.ConcealedType"))
        check(scripted(stable,counts,[concealed]) == nil,"privacy marker")
        let unknown = Fixture.item("org.fixture.unknown_sender")
        unknown.setData(Data(),forType:.init("org.nspasteboard.TransientType"))
        check(scripted([app,multiple,app],counts,[unknown]) == nil,"privacy beats ambiguity")
        let file = Fixture.item("org.fixture.unknown_sender")
        file.setString("file:///fictional",forType:.fileURL)
        check(scripted(stable,counts,[file]) == nil,"file exclusions remain active")
        let tooBig = Fixture.item(id,"Simulated pressure")
        var limits = 0
        check(scripted([app,app,nil],counts,[tooBig],memory:0,limit:{ limits += 1 }) == nil && limits == 0,"unstable read suppresses limit")
        check(scripted(stable,counts,[tooBig],memory:0,limit:{ limits += 1 }) == nil && limits == 1,"stable limit")
        var library = Library()
        var original = Fixture.sample(.finder)
        original.board = "Fieldwork"; original.title = "Draft"
        library.add(original); library.toggleStack(original.id)
        check(library.add(Fixture.sample(.safari)) == .refreshed && library.queued.first?.sourceApp == .safari,"replace")
        check(library.add(Fixture.run(app,nil)!) == .refreshed,"clear")
        neutral(library.queued.first,"no retained badge")
        check(library.queued.first?.id == original.id && library.clips[0].board == original.board && library.clips[0].title == "Draft","keep metadata")
        library.add(original)
        check(library.update(original.id,title:"Notes",text:original.text,board:nil) && library.clips.first?.sourceApp == .finder,"rename")
        check(library.update(original.id,title:"Notes",text:"Rewritten",board:nil),"edit")
        neutral(library.clips.first,"edited payload")
        var constrained = Library()
        let reported = Fixture.sample(.arbitrary)
        let budget = Fixture.run(app,nil)!.estimatedBytes * 8
        check(constrained.add(reported,available:budget) == .added,"optional metadata under pressure")
        neutral(constrained.clips.first,"neutral at exact limit")
        constrained.toggleStack(reported.id)
        let stacked = constrained.estimatedBytes() * 8
        check(constrained.add(reported,available:stacked) == .refreshed,"refresh under pressure")
        let saved = constrained
        check(constrained.add(reported,available:stacked-1) == .full && constrained == saved,"no capacity bypass")
        check(constrained.queued.first?.id == reported.id,"queued clip retained")
        check(NSApp == nil,"headless")
        print(n,"capture, privacy, source and edit assertions passed")
    }
}
