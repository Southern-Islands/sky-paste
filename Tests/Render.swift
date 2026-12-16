import AppKit

extension Shelf {
    func runRenderTest() {
        precondition(demo)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
        let expected = Placement.shelf(in: screen.visibleFrame)
        show()
        let start = panel.frame
        var values: [CGFloat] = []
        let timer = Timer.scheduledTimer(withTimeInterval: 0.008, repeats: true) { _ in
            values.append(self.panel.frame.minY)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            let middle = self.panel.frame
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                timer.invalidate()
                let end = self.panel.frame
                print("Frames", start, middle, end, "Target", expected)
                precondition(end == expected && self.panel.alphaValue == 1)
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    print("Rising positions", Set(values).sorted())
                    if !values.contains(where: { start.minY < $0 && $0 < end.minY }) { exit(1) }
                }
                self.render("demo")
                self.settings = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    self.render("settings")
                    self.hide()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        precondition(!self.panel.isVisible)
                        print("Dismissed")
                        NSApp.terminate(nil)
                    }
                }
            }
        }
    }
    func render(_ name: String) {
        let view = panel.contentView!
        view.layoutSubtreeIfNeeded()
        var rect = view.bounds
        rect.size.width = min(1250, rect.width)
        if name == "settings" { rect.origin.x = view.bounds.midX - rect.width/2 }
        let rep = view.bitmapImageRepForCachingDisplay(in: rect)!
        view.cacheDisplay(in: rect, to: rep)
        let url = URL(fileURLWithPath: ".build/" + name + ".png")
        try! rep.representation(using: .png, properties: [:])!.write(to: url)
    }
}
