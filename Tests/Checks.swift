import AppKit

@main enum Checks {
    static func main() {
        var count = 0
        func check(_ ok: Bool, _ label: String) {
            guard ok else { fatalError("Failed: " + label) }
            count += 1
        }
        let now = Date(timeIntervalSince1970: 10_000_000)
        for hours in [1, 24, 168, 720] {
            var store = Library()
            let boundary = now.addingTimeInterval(-3600 * Double(hours))
            let fresh = Clip(text: "Alpha", source: "Test", date: boundary.addingTimeInterval(1))
            let old = Clip(text: "Beta", source: "Test", date: boundary, board: "Pinned")
            store.add(old)
            store.add(fresh)
            store.add(Clip(text: "Gamma", source: "Test", date: boundary.addingTimeInterval(-500)))
            store.toggleStack(old.id)
            store.toggleStack(fresh.id)
            check(store.queued.map(\.id) == [old.id, fresh.id], "Stack order")
            store.prune(hours: hours, now: now)
            check(store.clips.map(\.id) == [fresh.id], "Expire each clip, including pins")
            check(store.stack == [fresh.id], "Remove expired stack references")
            store.prune(hours: hours, now: now.addingTimeInterval(1))
            check(store.clips.isEmpty && store.stack.isEmpty, "Boundary")
        }
        let ignored = "com.example.One, com.example.Two\ncom.example.Three"
        for marker in Library.markers {
            check(!Library.allows(["public.utf8-plain-text", marker], source: "test", ignored: ""), "Privacy marker")
        }
        for source in [nil, "", "com.example.one", "com.example.Two", "com.example.Three"] {
            check(!Library.allows([], source: source, ignored: ignored), "Ignored source")
        }
        check(Library.allows(["public.png"], source: "com.example.OneMore", ignored: ignored), "Exact ID")
        var store = Library()
        let clip = Clip(text: "https://example.com/abc", source: "Browser", date: now, title: "Sample", board: "Pinned")
        check(clip.kind == "Link" && clip.matches("bRow") && clip.matches("sample") && clip.matches("ABC"), "Search")
        store.add(clip)
        store.toggleStack(clip.id)
        store.add(Clip(text: clip.text, source: "Test", date: now.addingTimeInterval(10)))
        check(store.clips.count == 1 && store.clips[0].pinned && store.clips[0].id == clip.id && store.clips[0].date > now, "Dedup")
        store.add(Clip(text: "", image: Data(count: Library.maxBytes + 1), source: "Test"))
        check(store.clips.count == 1, "Limit clip bytes")
        for i in 0...105 { store.add(Clip(text: String(i), source: "Test")) }
        check(store.clips.count == 100 && store.clips.last?.id == clip.id, "Limit clip count")
        let original = Clip(text: "Bold", rich: Data("mock".utf8), source: "Test")
        var edits = Library()
        edits.add(original)
        check(edits.update(original.id, title: " Heading ", text: "Bold", board: "Work"), "Rename and pin")
        check(edits.clips[0].rich != nil && edits.clips[0].matches("WORK") && edits.clips[0].title == "Heading", "Preserve rich text on rename")
        check(!edits.update(original.id, title: "", text: "", board: nil), "Reject empty edits")
        check(edits.update(original.id, title: "", text: "New", board: nil) && edits.clips.first?.rich == nil, "Plain edited copy")
        edits.toggleStack(original.id)
        edits.delete(original.id)
        check(edits.stack.isEmpty && edits.clips.isEmpty, "Delete from stack and history")
        for i in 0...9 {
            edits.add(Clip(text: "", image: Data(repeating: UInt8(i), count: Library.maxBytes), source: "Test"))
        }
        check(edits.clips.count == 8, "Aggregate budget")
        for rect in [CGRect(x: 0, y: 66, width: 5120, height: 1350),
                     CGRect(x: -1440, y: -200, width: 1440, height: 900),
                     CGRect(x: 80, y: 0, width: 1200, height: 760)] {
            let frame = Placement.shelf(in: rect)
            check(frame.minY == rect.minY && frame.minX == rect.minX && frame.width == rect.width, "Dock alignment")
            check(Placement.hidden(frame).maxY == rect.minY, "Slide origin")
        }
        // In-process items only. No named or general pasteboard is used.
        let item = NSPasteboardItem()
        item.setString("Fictional text", forType: .string)
        item.setData(Data("mock".utf8), forType: .rtf)
        func decoded(_ value: NSPasteboardItem) -> Clip? {
            Clipboard.decode(value, name: "Synthetic", bundleID: "com.example.fixture", ignored: ignored)
        }
        check(decoded(item)?.kind == "Rich Text", "RTF with a plain fallback")
        item.setString("com.example.Two", forType: .init("org.nspasteboard.source"))
        check(decoded(item) == nil, "Reported source ignored")
        for marker in Library.markers {
            // AppKit can only construct UTI-based items. Legacy names are tested above.
            if marker.contains(" ") { continue }
            let marked = NSPasteboardItem()
            marked.setString("synthetic", forType: .string)
            marked.setData(Data(), forType: .init(marker))
            check(decoded(marked) == nil, "Marked item skipped")
        }
        let file = NSPasteboardItem()
        file.setString("Test", forType: .string)
        file.setString("file:///nonexistent", forType: .fileURL)
        check(decoded(file) == nil, "Skip file references")
        let image = NSPasteboardItem()
        image.setData(Data("not an image".utf8), forType: .png)
        check(decoded(image) == nil, "Reject invalid image")
        let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
             samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 8, bitsPerPixel: 32)!
        pixels.bitmapData!.initialize(repeating: 100, count: 16)
        for format in [NSBitmapImageRep.FileType.png, .tiff] {
            let value = NSPasteboardItem()
            value.setData(pixels.representation(using: format, properties: [:])!, forType: format == .png ? .png : .tiff)
            check(decoded(value)?.kind == "Image", "Image decode")
        }
        let richCopy = Clipboard.output(original, plain: false)!
        let plainCopy = Clipboard.output(original, plain: true)!
        check(richCopy.data(forType: .rtf) == original.rich && richCopy.string(forType: .string) == original.text, "Rich copy")
        check(plainCopy.data(forType: .rtf) == nil && plainCopy.string(forType: .string) == original.text, "Plain copy")
        for path in ["session?code=", "jump/", "confirm#"] {
            let link = NSPasteboardItem()
            let opaque = "https://local-test.invalid/" + path + UUID().uuidString
            link.setString(opaque, forType: .URL)
            link.setData(Data("unused".utf8), forType: .rtf)
            let clip = decoded(link)!
            check(clip.kind == "Link" && clip.rich == nil && clip.matches("local-test"), "Text-only link")
            let output = Clipboard.output(clip, plain: false)!
            check(output.types == [.string] && output.string(forType: .string) == opaque, "Verbatim reuse")
        }
        print("Passed \(count) synthetic checks")
    }
}
