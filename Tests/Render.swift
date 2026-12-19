import AppKit
import SwiftUI
import Carbon.HIToolbox

extension Shelf {
    func runRenderTest() {
        precondition(demo)
        Task { @MainActor in
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!
            let expected = Placement.shelf(in: screen.frame, scale: textScale)
            show()
            let start = panel.frame
            var rising = false
            for _ in 0..<45 {
                try? await Task.sleep(for: .milliseconds(10))
                if start.minY < panel.frame.minY && panel.frame.minY < expected.minY { rising = true }
            }
            verify(panel.frame == expected && panel.alphaValue == 1, "Dock alignment")
            verify(rising || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || !Placement.canSlide(expected,screens:NSScreen.screens.map(\.frame)), "Slide")
            print("Visible shelf", Int(expected.width), "by", Int(expected.height))
            for (name, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                panel.appearance = NSAppearance(named: appearance)
                await settle()
                print("Rendered view", panel.contentView!.frame, panel.alphaValue)
                let cards = HStack(spacing: 22) {
                    ForEach(library.clips.prefix(3)) { item in
                        Card(item: item, active: item.id == self.current?.id, layout: self.layout)
                    }
                }.padding(16).background(Color(nsColor: .windowBackgroundColor))
                    .environment(\.colorScheme, name == "dark" ? .dark : .light)
                let renderer = ImageRenderer(content: cards)
                if let image = renderer.cgImage {
                    let bitmap = NSBitmapImageRep(cgImage: image)
                    try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/cards-" + name + ".png"))
                }
            }
            panel.appearance = nil
            await settle()
            let elements = descendants(panel)
            let labels = elements.compactMap { attribute($0, "accessibilityLabel") as? String }
            let titles = elements.compactMap { attribute($0, "accessibilityTitle") as? String }
            if elements.count < 5 { print("INCONCLUSIVE: SwiftUI accessibility subtree unavailable") }
            print("Accessibility elements", elements.count)
            for name in ["Search clips", "Actions and Settings"] {
                print(name, labels.contains(name) || titles.contains(name))
            }
            print("Card labels", labels.contains { $0.hasPrefix("Text, Unknown source") })
            if elements.count < 5 {
                print("AX proxy types", elements.map { String(describing: type(of: $0)) })
            }
            sendKey(kVK_RightArrow)
            verify(current?.id == library.clips[1].id, "Keyboard selection")
            sendKey(kVK_ANSI_F, .command)
            await settle()
            verify(panel.firstResponder is NSTextView, "Search focus")
            if let field = panel.searchField {
                field.stringValue = "sourdough"
                NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
            }
            await settle()
            verify(results.count == 1 && results[0].source == "Notes", "Native search")
            sendKey(kVK_Escape)
            panel.makeFirstResponder(nil)
            await settle()
            // Synthetic opaque URLs only. Do not print, persist or render these fixtures to disk.
            for path in ["verify?code=", "a/", "one-use#"] {
                let item = NSPasteboardItem()
                let value = "https://fixture.invalid/" + path + UUID().uuidString
                item.setString(value, forType: .URL)
                guard let clip = Clipboard.decode(item, name: "Synthetic", bundleID: "test", ignored: "") else { exit(1) }
                verify(clip.kind == "Link" && clip.linkHost == "fixture.invalid", "Local classification")
                library.add(clip)
                selected = clip.id
                await settle()
                sendKey(kVK_Space)
                await settle()
                let editor = views(panel.contentView!).compactMap { $0 as? NSTextView }.first { $0.string == value }
                verify(inspecting == clip.id && editor != nil, "Plain link preview")
                verify(editor?.isAutomaticLinkDetectionEnabled == false && editor?.isAutomaticDataDetectionEnabled == false
                    && editor?.isRichText == false && editor?.enabledTextCheckingTypes == 0, "No detectors")
                sendKey(kVK_Escape)
                await settle()
                sendKey(kVK_Return)
                verify(message.contains("unchanged"), "Simulated reuse")
                library.delete(clip.id)
            }
            selected = nil
            message = ""
            sendKey(kVK_ANSI_Comma, .command)
            await settle()
            verify(settings, "Settings")
            render("settings")
            sendKey(kVK_Escape)
            await settle()
            let small = CGRect(x: expected.minX, y: expected.minY, width: 1024, height: 740)
            layout = Placement(width: small.width, height: small.height)
            panel.setFrame(Placement.shelf(in: small), display: true)
            await settle()
            verify(panel.frame.width == 1008, "Compact shelf")
            hide()
            try? await Task.sleep(for: .milliseconds(350))
            verify(!panel.isVisible, "Dismissal")
            NSApp.terminate(nil)
        }
    }

    func verify(_ ok: Bool, _ name: String) {
        print(ok ? "Passed" : "FAILED", name)
        if !ok { exit(1) }
    }

    func settle() async { try? await Task.sleep(for: .milliseconds(240)) }

    func sendKey(_ code: Int, _ flags: NSEvent.ModifierFlags = []) {
        let text = code == kVK_ANSI_F ? "f" : ""
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: UInt16(code))!
        panel.sendEvent(event)
    }

    func views(_ root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap(views)
    }
    // SwiftUI exposes some accessibility children as Objective-C proxy objects.
    func attribute(_ root: NSObject, _ key: String) -> AnyObject? {
        let selector = NSSelectorFromString(key)
        if root.responds(to: selector), let result = root.perform(selector)?.takeUnretainedValue() { return result }
        let legacy = NSSelectorFromString("accessibilityAttributeValue:")
        let field = ["accessibilityChildren": "AXChildren", "accessibilityLabel": "AXDescription", "accessibilityTitle": "AXTitle"]
        guard root.responds(to: legacy), let name = field[key] else { return nil }
        return root.perform(legacy, with: name)?.takeUnretainedValue()
    }
    func descendants(_ root: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 20 else { return [] }
        let children = attribute(root, "accessibilityChildren") as? [NSObject] ?? []
        return [root] + children.flatMap { descendants($0, depth: depth + 1) }
    }

    func render(_ name: String) {
        let view = panel.contentView!
        view.layoutSubtreeIfNeeded()
        var rect = view.bounds
        rect.size.width = min(1300, rect.width)
        if name == "settings" { rect.origin.x = view.bounds.midX - rect.width/2 }
        let rep = view.bitmapImageRepForCachingDisplay(in: rect)!
        view.cacheDisplay(in: rect, to: rep)
        let url = URL(fileURLWithPath: ".build/" + name + ".png")
        try! rep.representation(using: .png, properties: [:])!.write(to: url)
    }
}
