import SwiftUI

@main enum Cost {
    static func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
    static func elapsed(_ start: UInt64) -> Double { Double(now() - start) / 1e6 }
    @MainActor static func main() async {
        precondition(NSApp == nil)
        let items = SourceApp.samples.map { Clip(text:"Example",source:$0.name,reportedAppV1:$0.rawValue) }
        let cache = SourceArtwork(resolve:{ _ in { Fixture.bytes } })
        let layout = Placement(width:1440,height:900)
        func draw(_ clip: Clip) {
            let view = Card(item:clip,active:false,layout:layout,badge:cache.badge(for:clip))
            let renderer = ImageRenderer(content:view)
            renderer.scale = 2
            precondition(renderer.cgImage != nil)
        }
        let first = now()
        draw(items[0])
        let baseline = elapsed(first)
        var load = 0.0, render = 0.0, warm = 0.0
        for clip in items {
            let start = now()
            await cache.load(cache.request(for:clip))
            load += elapsed(start)
            precondition(cache.badge(for:clip)?.artwork != nil)
            let initial = now()
            draw(clip)
            render += elapsed(initial)
        }
        for clip in items {
            let start = now()
            draw(clip)
            warm += elapsed(start)
        }
        var found = 0
        let begin = now()
        for i in 0..<10000 {
            if cache.badge(for:items[i%items.count])?.artwork != nil { found += 1 }
        }
        let lookup = elapsed(begin)
        precondition(found == 10000 && NSApp == nil)
        print(String(format:"ms cold draw / loads / first draws / warm draws / 10k hits: %.3f %.3f %.3f %.3f %.3f", baseline,load,render,warm,lookup))
    }
}
