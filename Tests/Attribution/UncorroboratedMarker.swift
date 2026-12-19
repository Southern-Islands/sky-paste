import AppKit

// One unattached item. The foreground qualifies for a hint, but the item names another app.
@main enum UncorroboratedMarker {
    static func main() {
        precondition(NSApp == nil)
        let editor = SourceApp.arbitrary
        let app = Fixture.identity(editor)
        let marker = "org.fixture.background"
        let item = Fixture.item(marker)
        precondition(SourceApp.validID(marker) && marker != editor.rawValue)
        precondition(item.string(forType: .init("org.nspasteboard.source")) == marker)
        let focus = FocusSample(pid: app.pid, launched: Fixture.origin - 10, id: editor.rawValue)
        let prior = RevisionSample(count: 41, time: Fixture.origin, focus: focus)
        let now = Fixture.origin + 0.6
        precondition(focus.matches(app) && app.eligibleApp(previous: prior, revision: 42,
            now: now, verify: Fixture.verify) == editor)

        var reads = 0
        var missingMarker = false
        var hint: String?
        func capture(ignoring ignored: String) -> Clip? {
            Clipboard.capture(ignored: ignored, revision: 42, previous: prior, ownPID: 99,
                identity: { app }, count: { 42 }, items: { reads += 1; return [item] },
                now: { now }, verify: Fixture.verify, memory: { 128 << 20 },
                onMissingMarker: { missingMarker = true; hint = $0 })
        }

        guard let clip = capture(ignoring: "") else { preconditionFailure("Lost allowed payload") }
        precondition(clip.text == "Synthetic note" && clip.source == "Unknown" && clip.reportedAppV1 == nil)
        let shown = SourcePresentation(clip, nil, focusHint: hint)
        precondition(shown.label == "Unknown source" && shown.spoken == "Unknown source")
        precondition(shown.badge == nil && shown.tag == .gray)

        // The declared ID still blocks admission. An excluded foreground blocks even the item read.
        precondition(capture(ignoring: marker) == nil && reads == 2)
        precondition(capture(ignoring: editor.rawValue) == nil && reads == 2)
        precondition(!missingMarker && hint == nil && NSApp == nil)
        print("PASS: conflicting marker stays Unknown, no focus fallback, both exclusions enforced")
    }
}
