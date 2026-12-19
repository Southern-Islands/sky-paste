import SwiftUI

#if !SHELF_POINTER_SMOKE || !SHELF_GUI_FIXTURE || !SHELF_TEST || FIXTURE_HEADLESS
#error("Requires the dedicated pointer fixture configuration")
#endif

@MainActor private final class PointerPanel: Panel {
    override func performKeyEquivalent(with event: NSEvent) -> Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDragged { dragged = true }
        if [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved].contains(event.type) {
            super.sendEvent(event)
        }
    }
    var dragged = false
}

@main @MainActor enum ShelfPointer {
    static func main() {
        guard CommandLine.arguments.dropFirst() == ["--pointer-only"] else { exit(64) }
        setbuf(stdout, nil)
        let app = NSApplication.shared
        precondition(app.delegate == nil)
        DispatchQueue.global().asyncAfter(deadline: .now() + 600) { _exit(124) }
        Task { @MainActor in
            do { try await smoke() }
            catch { print("Pointer fixture stopped"); exit(1) }
        }
        app.run()
    }

    private static func editor(_ view: NSView?) -> FixtureEditor? {
        if let text = view as? FixtureEditor { return text }
        for child in view?.subviews ?? [] {
            if let found = editor(child) { return found }
        }
        return nil
    }

    static func smoke() async throws {
        let test = try ShelfFixture()
        test.seed(at: Date() + 600)
        // Keep the warning count stable while the operator reads the instructions.
        test.shelf.library.clips[0].date = Date()
        try await test.verifyDisk()
        let s = test.shelf
        let initial = s.library
        precondition(s.demo && s.paused && NSApp.delegate == nil)
        s.settings = true
        let panel = PointerPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
                                 styleMask: [.titled, .closable, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        panel.isRestorable = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.title = "Fictional smoke 1/2 — Drag 1 day to 1 hour, then Cancel"
        panel.center()
        s.panel = panel
        panel.contentView = NSHostingView(rootView: ShelfView(s: s))
        panel.orderFrontRegardless()
        s.open = true
        print("READY pointer drag")
        func tick() async throws {
            try await Task.sleep(for: .milliseconds(30))
            if !panel.isVisible { s.stopClickAway(); exit(1) }
        }
        while s.fixtureSliderValue != 1 { try await tick() }
        while panel.attachedSheet == nil { try await tick() }
        print("Warning presented. Drag events:", panel.dragged, "slider editing:", s.fixtureDragged)
        while panel.attachedSheet != nil { try await tick() }
        for _ in 0..<50 where s.fixtureSliderValue != 1 { try await tick() }
        guard panel.dragged, s.fixtureDragged, s.fixtureCancelled, s.fixtureWarning == 1,
              s.hours == 24, s.fixtureSliderValue == 1, s.library == initial else {
            panel.title = "Incomplete — drag, warning, Cancel or reset not verified"
            print("Incomplete drag or reset")
            return
        }
        try await test.verifyDisk()
        print("PASS pointer drag, one-clip warning, Cancel, slider reset and disk")
        s.inspecting = initial.clips[0].id
        while editor(panel.contentView) == nil { try await tick() }
        guard let text = editor(panel.contentView), let draft = s.inspectorDraft else { exit(1) }
        text.insertText("Unsaved fictional edit", replacementRange: NSRange(location: 0, length: text.string.utf16.count))
        precondition(draft.isDirty && draft.text == "Unsaved fictional edit")
        panel.title = "Fictional smoke 2/2 — Click blank space in another app within 20 seconds"
        s.startClickAway()
        defer { s.stopClickAway() }
        print("READY outside click")
        for _ in 0..<400 where !s.fixtureDelivered { try await Task.sleep(for: .milliseconds(50)) }
        s.stopClickAway()
        guard s.fixtureDelivered, s.open, panel.isVisible, s.inspectorDraft === draft,
              draft.isDirty, draft.text == "Unsaved fictional edit", text.string == draft.text,
              s.library == initial else {
            panel.title = "Incomplete — outside click or draft preservation not verified"
            print("Incomplete outside check. Delivered:", s.fixtureDelivered)
            return
        }
        try await test.verifyDisk()
        panel.title = "PASS — outside click delivered, unsaved draft preserved"
        print("PASS outside click delivered, unsaved draft preserved, disk unchanged")
        try await Task.sleep(for: .seconds(8))
        exit(0)
    }
}
