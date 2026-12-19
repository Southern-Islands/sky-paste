import SwiftUI

private actor Gate {
    var calls = 0
    var waiter: CheckedContinuation<Data?, Never>?
    func read() async -> Data? {
        calls += 1
        if calls == 1 { return await withCheckedContinuation { waiter = $0 } }
        return nil
    }
    func release(_ data: Data) { waiter!.resume(returning:data); waiter = nil }
}

private actor Counter {
    var count = 0
    func fetch(_ app: SourceApp) -> Data? { count += 1; return Fixture.bytes }
}

@main enum CacheChecks {
    @MainActor static func imageLabels(_ badge: SourceBadge) {
        let layout = Placement(width: 1024, height: 740)
        func label(_ clip: Clip, _ icon: SourceBadge? = nil) -> String {
            let card = Card(item: clip, active: true, layout: layout, number: 2, badge: icon)
            return card.makePresentation().buttonLabel
        }
        for (width, height, format) in [(1200, 640, NSBitmapImageRep.FileType.png), (420, 920, .tiff)] {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
            rep.bitmapData!.initialize(repeating: 100, count: rep.bytesPerRow * height)
            rep.size = NSSize(width: width / 2, height: height / 2)
            let bytes = rep.representation(using: format, properties: [:])!
            var image = Clip(text: "", image: bytes, source: "Unknown")
            let dimensions = "\(width) by \(height) pixels"
            precondition(label(image) == "Image, Unknown source, " + dimensions)
            image.source = badge.app.name
            image.reportedAppV1 = badge.app.rawValue
            image.title = "Draft"
            image.board = "Reading"
            let prefix = "Image, Reported source \(badge.app.name), Pinned to Reading, Draft"
            precondition(label(image, badge) == prefix + ", " + dimensions)
            image.image = Data(bytes.prefix(16))
            precondition(label(image, badge) == prefix)
        }
        precondition(label(Clip(text: "Note", source: "Unknown")) == "Text, Unknown source, Note")
        print("Passed 7 image and text button label checks")
    }

    @MainActor static func markerlessRecopy() async {
        let app = SourceApp.textEditor
        let original = Fixture.sample(app, "Fictional draft")
        let cache = SourceArtwork(resolve: { candidate in
            precondition(candidate == app)
            return { Fixture.bytes }
        })
        await cache.load(cache.request(for: original))
        guard let cached = cache.badge(for: original), cached.artwork != nil else {
            preconditionFailure("Expected the fictional TextEdit badge")
        }
        precondition(SourcePresentation(original, cached).label == "Reported · TextEdit")

        // Same payload, same foreground, new observation without a source marker.
        var library = Library()
        let added = library.add(original, available: 128 << 20)
        precondition(added == .added)
        guard let copy = Fixture.run(Fixture.identity(app), nil, age: 0.9, text: original.text) else {
            preconditionFailure("An eligible markerless copy should still be admitted")
        }
        let refreshed = library.add(copy, available: 128 << 20)
        precondition(refreshed == .refreshed && library.clips.count == 1)
        let item = library.clips[0]
        precondition(item.id == original.id && item.date == copy.date && item.text == original.text)
        precondition(item.source == "Unknown" && item.reportedAppV1 == nil)
        precondition(cache.request(for: item).app == nil && cache.badge(for: item) == nil)

        // Even a stale view passing the old badge must lose both name and icon.
        let source = SourcePresentation(item, cached)
        precondition(source.label == "Unknown source" && source.badge == nil && source.tag == .gray)
        let card = Card(item: item, active: true, layout: Placement(width: 1024, height: 740), badge: cached)
        precondition(card.makePresentation().buttonLabel == "Text, Unknown source, Fictional draft")
        let hint = SourcePresentation(item, cached, focusHint: app.name)
        precondition(hint.label == "In focus · TextEdit" && hint.badge == nil && hint.tag == .gray)
        let hinted = Card(item: item, active: true, layout: card.layout, badge: cached, focusHint: app.name)
        precondition(hinted.makePresentation().buttonLabel ==
            "Text, Application in focus TextEdit, source unconfirmed, Fictional draft")
        precondition(SourcePresentation(original, cached, focusHint: "Other").label == "Reported · TextEdit")
        precondition(SourcePresentation(original, nil, focusHint: "Other").label == "Unknown source")
    }

    @MainActor static func main() async throws {
        precondition(NSApp == nil)
        await markerlessRecopy()
        let clip = Fixture.sample(.safari)
        let root = URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("MockSource.app")
        let contents = root.appendingPathComponent("Contents")
        let resources = contents.appendingPathComponent("Resources")
        let icon = resources.appendingPathComponent("Fixture.icns")
        let info = contents.appendingPathComponent("Info.plist")
        try FileManager.default.createDirectory(at:resources,withIntermediateDirectories:true)
        let bytes = Fixture.bytes
        try bytes.write(to:icon)
        func install(_ id: String, _ file: String? = "Fixture.icns") throws {
            var fields = ["CFBundlePackageType":"APPL","CFBundleName":"Safari","CFBundleIdentifier":id]
            fields["CFBundleIconFile"] = file
            try PropertyListEncoder().encode(fields).write(to:info, options:.atomic)
        }
        let local = LocalArtwork(roots:[root.deletingLastPathComponent().path + "/"],lookup:{ _ in root })
        let cache = SourceArtwork(resolve: { local.resolve($0) })
        func resolve() async -> SourcePresentation {
            await cache.load(cache.request(for:clip))
            return SourcePresentation(clip,cache.badge(for:clip))
        }
        func expect(_ shown: Bool, reported: Bool = false, line: Int = #line) async {
            let value = await resolve()
            precondition((value.badge != nil) == shown && value.tag == (shown ? .blue : .gray), "expectation on line \(line), expected \(shown)")
            let named = shown || reported
            precondition(value.label == (named ? "Reported · Safari" : "Unknown source"))
            let card = Card(item: clip, active: true, layout: Placement(width:1024,height:740), badge: cache.badge(for:clip))
            let spoken = card.makePresentation().buttonLabel
            precondition(spoken == (named ? "Text, Reported source Safari, Synthetic note" : "Text, Unknown source, Synthetic note"))
        }
        await expect(false) // missing metadata
        try install(SourceApp.safari.rawValue)
        precondition(local.bundle(.safari,observed:root.path) != nil)
        precondition(local.bundle(.safari,observed:root.path + ".other") == nil)
        precondition(local.bundle(.arbitrary) == nil)
        precondition(local.bundle(SourceApp(rawValue:SourceApp.safari.rawValue,name:"Wrong")!) == nil)
        await expect(false) // negative cache
        cache.invalidate()
        await expect(true)
        let safari = cache.badge(for:clip)!
        imageLabels(safari)
        var pinned = clip
        pinned.title = "Draft"; pinned.board = "Reading"
        precondition(SourcePresentation(pinned,safari).accessibilityLabel(for:pinned) == "Text, Reported source Safari, Pinned to Reading, Draft")
        let other = Fixture.sample(.messages)
        precondition(SourcePresentation(other,safari).badge == nil)
        let vague = Fixture.run(Fixture.identity(.safari),nil)!
        precondition(SourcePresentation(vague,safari).spoken == "Unknown source")
        let moved = root.deletingLastPathComponent().appendingPathComponent("Removed")
        try FileManager.default.moveItem(at:root,to:moved)
        await expect(true) // lifetime is one shelf opening
        cache.invalidate()
        await expect(false)
        try FileManager.default.moveItem(at:moved,to:root)
        for (id,file) in [("com.apple.mail","Fixture"),("com.apple.Safari","../Fixture"),("com.apple.Safari","Absent")] {
            try install(id,file)
            cache.invalidate()
            await expect(false, reported: id == SourceApp.safari.rawValue)
        }
        try install(SourceApp.safari.rawValue,nil)
        cache.invalidate()
        await expect(false, reported: true)
        try install(SourceApp.safari.rawValue,"Fixture")
        cache.invalidate()
        await expect(true)
        try Fixture.icon(red:true).write(to:icon)
        cache.invalidate()
        let recolored = await resolve()
        precondition(recolored.tag == .red && recolored.badge != nil)
        try Data("garbage".utf8).write(to:icon)
        cache.invalidate()
        await expect(false, reported: true)
        try Data("icns-invalid".utf8).write(to:icon)
        cache.invalidate()
        await expect(false, reported: true)
        let gate = Gate()
        let delayed = SourceArtwork(resolve:{ _ in { await gate.read() } })
        let stale = delayed.request(for:clip)
        let first = Task { await delayed.load(stale) }
        while await gate.calls == 0 { await Task.yield() }
        let loading = delayed.badge(for:clip)
        let pending = SourcePresentation(clip,loading)
        precondition(pending.label == "Reported · Safari" && pending.badge == nil && pending.tag == .gray)
        let card = Card(item: pinned, active: true, layout: Placement(width:1024,height:740), badge: loading)
        precondition(card.makePresentation().buttonLabel == "Text, Reported source Safari, Pinned to Reading, Draft")
        for unverified in [vague, other, Clip(text:"Legacy",source:"Safari"),
                           Fixture.run(Fixture.identity(.textEditor),nil)!,
                           Fixture.run(Fixture.identity(.textEditor),SourceApp.safari.rawValue)!] {
            let neutral = SourcePresentation(unverified,loading)
            precondition(neutral.label == "Unknown source" && neutral.spoken == "Unknown source" && neutral.badge == nil)
        }
        delayed.invalidate()
        precondition(delayed.badge(for:clip) == nil)
        await delayed.load(delayed.request(for:clip))
        await gate.release(bytes)
        await first.value
        await delayed.load(stale)
        let calls = await gate.calls
        let after = SourcePresentation(clip,delayed.badge(for:clip))
        precondition(after.badge == nil && after.spoken == "Reported source Safari" && calls == 2)
        let counter = Counter()
        let shared = SourceArtwork(resolve: { app in
            precondition(app == .safari)
            return { await counter.fetch(app) }
        })
        await shared.load(shared.request(for:vague))
        await shared.load(shared.request(for:Fixture.run(Fixture.identity(.textEditor),nil)!))
        let none = await counter.count
        precondition(none == 0)
        let work = (0..<100).map { _ in Task { await shared.load(shared.request(for:clip)) } }
        for task in work { await task.value }
        let hits = await counter.count
        precondition(hits == 1 && shared.badge(for:clip)?.app == .safari)
        let again = SourcePresentation(clip,shared.badge(for:clip))
        let long = Clip(text:String(repeating:"x",count:100),source:"Unknown")
        let unknown = SourcePresentation(long,nil)
        precondition(unknown.accessibilityLabel(for:long) == "Text, Unknown source, " + String(repeating:"x",count:90))
        precondition(again.spoken == "Reported source Safari")
        precondition(NSApp == nil)
        print("Passed missing, replaced, removed, returned and corrupt artwork, wrong ID, unsafe filename, negative cache, stale completion, 100 requests/one load, zero neutral reads and spoken label checks")
    }
}
