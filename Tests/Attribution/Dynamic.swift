import AppKit

// No process, Launch Services or pasteboard access. The mock returns exactly
// one URL for an identity generated independently of the other test fixtures.
@main enum DynamicChecks {
    @MainActor static func main() async throws {
        precondition(NSApp == nil)
        let fm = FileManager.default
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let dir = root.appendingPathComponent("Local")
        let bundle = dir.appendingPathComponent("Fiction.app")
        let info = bundle.appendingPathComponent("Contents/Info.plist")
        let icons = bundle.appendingPathComponent("Contents/Resources")
        let icon = icons.appendingPathComponent("Artwork.icns")
        let id = "dev.synthetic." + UUID().uuidString
        let name = "Plein Air 絵"
        let app = SourceApp(rawValue:id, name:name)!
        func register(_ url: URL?) -> LocalArtwork {
            LocalArtwork(roots:[root.path + "/"], lookup:{ key in
                precondition(key == id)
                return url
            })
        }
        let local = register(bundle)
        try fm.createDirectory(at:icons, withIntermediateDirectories:true)
        func install(_ identifier: String, _ label: String, _ kind: String = "APPL") throws {
            let fields = ["CFBundlePackageType":kind, "CFBundleIdentifier":identifier,
                          "CFBundleDisplayName":label, "CFBundleIconFile":"Artwork"]
            try PropertyListEncoder().encode(fields).write(to:info)
        }
        try install(id, name)
        try Fixture.bytes.write(to:icon)
        var lookups = 0
        func read(_ marker: String?, unique: Bool = true, ignored: String = "") -> Clip? {
            Clipboard.capture(ignored:ignored, revision:42, previous:Fixture.prior, ownPID:99, identity:{
                CaptureIdentity(pid:100, launched:Fixture.origin-1, id:id, name:name, path:bundle.path, unique:unique)
            }, count:{42}, items:{[Fixture.item(marker)]}, now:{Fixture.origin+0.5}, verify:{ candidate, path in
                lookups += 1
                return local.bundle(candidate, observed:path) != nil
            })
        }
        let background = "org.fixture.background"
        for marker in [nil,background,id + " ",id.lowercased() + ",other"] {
            let clip = read(marker)
            precondition(clip?.source == "Unknown" && clip?.reportedAppV1 == nil)
        }
        precondition(read(id,unique:false)?.source == "Unknown")
        precondition(read(id,ignored:id) == nil && read(background,ignored:background) == nil)
        precondition(lookups == 0)
        let clip = read(id)!
        precondition(clip.sourceApp == app && lookups == 1)
        // A background writer can forge the exact foreground marker. Identical
        // observations yield a report, never authenticated attribution.
        let spoof = read(id)!
        precondition(spoof.sourceApp == app)
        let cache = SourceArtwork(resolve:{ local.resolve($0) })
        await cache.load(cache.request(for:clip))
        let report = SourcePresentation(spoof,cache.badge(for:spoof))
        precondition(report.tag == .blue && report.label == "Reported · " + name)
        precondition(register(nil).read(app) == nil)
        precondition(register(URL(string:"file://remote.invalid/Fiction.app")).read(app) == nil)
        precondition(register(URL(string:"https://fiction.invalid/Fiction.app")).read(app) == nil)
        precondition(local.bundle(app,observed:bundle.path + ".other") == nil)
        let alias = root.appendingPathComponent("Alias")
        try fm.createSymbolicLink(at:alias, withDestinationURL:dir)
        precondition(register(alias.appendingPathComponent("Fiction.app")).read(app) == nil)
        for (identifier,label,kind) in [(id,name,"BNDL"),(id,"Other","APPL"),(background,name,"APPL")] {
            try install(identifier,label,kind)
            precondition(read(id)?.source == "Unknown" && local.read(app) == nil)
        }
        for malformed in ["noDot","abc..test",".a.b","org.foo/bar","com.fake\0hidden",String(repeating:"a.",count:128)+"b"] {
            precondition(SourceApp(rawValue:malformed,name:name) == nil)
        }
        for invalid in ["","a\nb","a/b"," trailing ","x\u{202e}y",String(repeating:"b",count:257)] {
            precondition(SourceApp(rawValue:id,name:invalid) == nil)
        }
        try install(id,name)
        let saved = icons.appendingPathComponent("Original.icns")
        try fm.moveItem(at:icon,to:saved)
        try fm.createSymbolicLink(at:icon,withDestinationURL:saved)
        precondition(local.read(app) == nil)
        try fm.removeItem(at:icon)
        try Fixture.icon(red:true).write(to:icon)
        cache.invalidate()
        await cache.load(cache.request(for:clip))
        precondition(cache.badge(for:clip)?.tag == .red)
        var costs = [UInt64]()
        for _ in 0..<500 {
            let start = DispatchTime.now().uptimeNanoseconds
            precondition(local.bundle(app,observed:bundle.path) != nil)
            costs.append(DispatchTime.now().uptimeNanoseconds - start)
        }
        costs.sort()
        print("Dynamic checks passed. 500 mock bundle checks, microseconds p50/p95/p99",
              costs[249]/1000, costs[474]/1000, costs[494]/1000)
        precondition(NSApp == nil)
    }
}
