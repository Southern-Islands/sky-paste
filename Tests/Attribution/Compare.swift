import SwiftUI

struct Panel: View {
    let clips: [Clip]
    let scheme: ColorScheme
    let title: String
    var scale: CGFloat = 1
    var increased = false
    var previous = false
    var layout: Placement { Placement(width: 1024, height: 740, scale:scale) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 21, weight: .semibold)).padding(.bottom, 2)
            ForEach(0..<(clips.count / 2), id: \.self) { row in
                HStack(spacing: 14) {
                    ForEach((row * 2)..<(row * 2 + 2), id: \.self) { i in
                        let item = clips[i]
                        let hint = item.sourceApp == .mail ? i + 1 : nil
                        if previous {
                            OldCard(item: item, active: i == 0, layout: layout, number: hint)
                        } else {
                            Card(item: item, active: i == 0, layout: layout, number: hint, badge: Compare.mock.badge(for:item),
                                 fixtureContrast: increased ? .increased : .standard)
                        }
                    }
                }
            }
        }
        .padding(22)
        .background(scheme == .light ? Color(white: 0.93) : Color(white: 0.08))
        .environment(\.colorScheme, scheme)
    }
}

@main enum Compare {
    static func reference(_ app: SourceApp) -> Data {
        app == .textEditor ? Fixture.icon(nearBlue:true) : Fixture.bytes
    }
    @MainActor static let mock = SourceArtwork(resolve: { app in { reference(app) } })
    @MainActor static func render<V: View>(_ file: String, _ left: V, _ right: V, density: CGFloat = 1) throws {
        let renderer = ImageRenderer(content: HStack(spacing: 0) { left; right })
        renderer.scale = density
        guard let cg = renderer.cgImage else { fatalError("Offscreen export failed") }
        let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!
        try data.write(to:URL(fileURLWithPath:"../previews/\(file).png"))
        print(file, cg.width, cg.height)
    }

    // Inspect the actual layout, including space reserved for both icons and a pinned clip's age.
    @MainActor static func validate(_ clip: Clip, scale: CGFloat, dark: Bool, increased: Bool) {
        let layout = Placement(width: 1024, height: 740, scale: scale)
        let card = Card(item:clip,active:false,layout:layout,badge:Compare.mock.badge(for:clip),fixtureContrast:increased ? .increased : .standard)
        let view = card.environment(\.colorScheme, dark ? .dark : .light)
        let raster = ImageRenderer(content:view).cgImage!
        precondition(raster.width == Int(layout.cardWidth) && raster.height == Int(layout.cardHeight))
        // Convert once to explicit sRGB bytes instead of interpreting calibrated RGB components.
        let buffer = CGContext(data: nil, width: raster.width, height: raster.height, bitsPerComponent: 8,
                               bytesPerRow: raster.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)!
        buffer.draw(raster, in: CGRect(x:0,y:0,width:raster.width,height:raster.height))
        defer { withExtendedLifetime(buffer) {} }
        let bytes = buffer.data!.assumingMemoryBound(to: UInt8.self)
        func pixel(_ x: Int, _ y: Int) -> [CGFloat] {
            let base = (y * raster.width + x) * 4
            return (0..<3).map { CGFloat(bytes[base + $0]) / 255 }
        }
        let appearance = NSAppearance(named:increased
            ? (dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            : (dark ? .darkAqua : .aqua))!
        let header = CardHeader(tag:Compare.mock.badge(for:clip)?.tag ?? .gray,appearance:appearance,increased:increased)
        func rgb(_ c:NSColor) -> [CGFloat] {
            let v = c.usingColorSpace(.sRGB)!
            return [v.redComponent,v.greenComponent,v.blueComponent]
        }
        func difference(_ a:[CGFloat], _ b:[CGFloat]) -> CGFloat {
            zip(a,b).map { abs($0 - $1) }.max()!
        }
        let fill = rgb(header.surface), ink = rgb(header.ink), backing = rgb(header.chipSurface)
        let top = pixel(raster.width / 2, 4)
        precondition(difference(top,fill) < 0.025, "Unexpected header surface \(top) expected \(fill)")
        // The leading slot holds the source icon or a quiet type glyph. The type label
        // follows it and the age sits at the trailing edge.
        let slot = 12 + Int(ceil(26 * scale))
        let start = slot + Int(7 * scale)
        let end = raster.width - 12
        var typePixels = 0, timePixels = 0, badgePixels = 0, backplate = 0
        for y in Int(10 * scale)..<Int(32 * scale) {
            for x in 12..<end {
                let sample = pixel(x, y)
                if x < slot {
                    if difference(sample,fill) > 0.15 { badgePixels += 1 }
                } else if difference(sample,ink) <= 0.15 {
                    if x >= start && x < start + Int(34 * scale) { typePixels += 1 }
                    if x > end - Int(45 * scale) { timePixels += 1 }
                } else if difference(sample,backing) < 0.03 { backplate += 1 }
            }
        }
        precondition(typePixels > 10 && timePixels > 10, "Missing type or time")
        precondition(clip.sourceApp == nil || badgePixels > 80, "Badge missing")
        precondition(!increased || backplate > 100, "Increased contrast backing missing")
    }
    @MainActor static func main() async throws {
        precondition(NSApp == nil)
        var clips = [
            Fixture.sample(.safari,"https://example.invalid/map"),
            Fixture.sample(.messages,"Meet at the lake at nine."),
            Fixture.sample(.arbitrary,"Sort the notes by trail and date."),
            Fixture.sample(.finder,"Field recordings"),
            Fixture.sample(.mail,"The sketches are ready."),
            Fixture.sample(.notes,"Saturday market"),
            Fixture.run(Fixture.identity(.safari),nil,text:"No source marker")!,
            Fixture.run(Fixture.identity(.messages),SourceApp.mail.rawValue,text:"Conflicting report")!,
            Fixture.sample(.calendar,"Thursday at ten"),
            Fixture.sample(.textEditor,"120 ÷ 4 = 30")
        ]
        let now = Date()
        for i in clips.indices { clips[i].date = now - Double((i+1)*117) }
        clips[0].board = "Reading"
        clips[4].rich = Data("Synthetic".utf8)
        clips[4].board = "Studio"
        for clip in clips { await Compare.mock.load(Compare.mock.request(for:clip)) }
        precondition(mock.badge(for:clips[9])?.tag == .gray && mock.badge(for:clips[2])?.tag == .blue)
        let cases = [0,1,2,4,6,7]
        let after = cases.map { clips[$0] }
        var before = after
        // The previous capture reader used only the frontmost name, even on disagreement.
        before[4].source = "Safari"
        before[5].source = "Messages"
        for scheme: ColorScheme in [.light,.dark] {
            let name = scheme == .dark ? "dark" : "light"
            try render("compare-\(name)",
                Panel(clips:before,scheme:scheme,title:"Before · frontmost name",previous:true),
                Panel(clips:after,scheme:scheme,title:"After · qualified source"))
        }
        var nativeChecks = 0, neutralChecks = 0
        for increased in [false,true] {
            for scale: CGFloat in [1,1.25,1.5] {
                let tag = increased ? "increased" : "standard"
                let suffix = " · \(Int(scale*100))%" + (increased ? " · Increased contrast" : "")
                try render("\(tag)-\(Int(scale*100))",
                           Panel(clips:clips,scheme:.light,title:"Light"+suffix,scale:scale,increased:increased),
                           Panel(clips:clips,scheme:.dark,title:"Dark"+suffix,scale:scale,increased:increased))
                for dark in [false,true] {
                    for clip in clips {
                        validate(clip,scale:scale,dark:dark,increased:increased)
                        for density in [1,2] {
                            BadgeChecks.verify(clip, scale:scale, dark:dark, increased:increased, density:density)
                            if clip.sourceApp == nil { neutralChecks += 1 } else { nativeChecks += 1 }
                        }
                    }
                }
            }
        }
        precondition(NSApp == nil)
        precondition(nativeChecks == 192 && neutralChecks == 48)
        print(nativeChecks,"native icon regions matched the reference exactly at 1x and 2x")
        print(neutralChecks,"unknown source regions remained neutral")
        print("120 offscreen checks passed for header surface, text, badge area and increased contrast backing")
    }
}
