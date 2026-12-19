import SwiftUI

// The editor and click-away handler read the same draft, even before SwiftUI redraws.
final class InspectorDraft: ObservableObject {
    private var original: Clip?
    @Published var title: String
    @Published var board: String
    @Published var text: String

    init(_ clip: Clip) {
        original = clip
        title = clip.title
        board = clip.board ?? ""
        text = clip.text
    }

    var isDirty: Bool {
        guard let original else { return false }
        return title != original.title || board != (original.board ?? "") || text != original.text
    }

    // The view or field editor may still hold a reference during teardown.
    func discardExpired() {
        original = nil
        title = ""
        board = ""
        text = ""
    }

    func permitsExport(from shelf: Shelf, cutting: Bool, now: Date = Date()) -> Bool {
        guard shelf.open, shelf.inspectorDraft === self, let id = original?.id,
              shelf.inspecting == id, !shelf.settings, shelf.canExportClip, !cutting || shelf.readOnly == nil,
              let clip = shelf.library.clips.first(where: { $0.id == id }) else { return false }
        guard !Retention.expired(clip.date, hours: shelf.hours, now: now) else {
            shelf.expire(now: now)
            return false
        }
        return true
    }

    func save(to shelf: Shelf) -> Bool {
        guard shelf.inspectorDraft === self, shelf.readOnly == nil, shelf.storageProblem == nil,
              !shelf.reviewRequired, !shelf.loading, let id = original?.id,
              let date = shelf.library.clips.first(where: { $0.id == id })?.date else { return false }
        let start = Date()
        guard !Retention.expired(date, hours: shelf.hours, now: start) else {
            shelf.expire(now: start)
            return false
        }
        // Stage validation locally. Assigning shelf.library queues a write immediately.
        var updated = shelf.library
        let name = String(board.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        let valid = updated.update(id, title: title, text: text, board: name.isEmpty ? nil : name)
        let now = Date()
        guard !Retention.expired(date, hours: shelf.hours, now: now) else {
            shelf.expire(now: now)
            return false
        }
        guard valid else { return false }
        updated.prune(hours: shelf.hours, now: now)
        shelf.library = updated
        guard shelf.inspectorDraft === self else { return false }
        shelf.inspecting = nil
        shelf.expire(now: now)
        return true
    }
}

struct Inspector: View {
    @ObservedObject var s: Shelf
    let clip: Clip
    @ObservedObject var draft: InspectorDraft
    @State private var failed = false
    private var readOnly: Bool { s.readOnly != nil }
    private var guidance: String {
        if readOnly { return "History is read-only. Retry storage to enable editing." }
        if failed { return "Check that text is nonempty and memory is available." }
        if !draft.isDirty, let name = s.focusHints[clip.id] {
            return "\(name) was in focus when Sky Paste detected the change. The source is unconfirmed."
        }
        if !draft.isDirty, s.latestMarkerlessClip == clip.id {
            return "Unknown source. This copy had no app identifier."
        }
        return "Enter a board name to pin. Editing text removes rich formatting."
    }

    var body: some View {
        HStack(spacing: 24) {
            if let data = clip.image, let image = ClipImage.preview(data, size: 1400) {
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity)
            } else {
                PlainEditor(text: $draft.text, editable: !readOnly) { [weak s, weak draft] cutting in
                    guard let s, let draft else { return false }
                    return draft.permitsExport(from: s, cutting: cutting)
                }
                .padding(12).background(.background, in: .rect(cornerRadius: 12))
                .accessibilityLabel("Clip text")
            }
            VStack(alignment: .leading, spacing: 10) {
                #if !SHELF_GUI_FIXTURE
                Text("Name").fontWeight(.medium)
                TextField("Untitled", text: $draft.title)
                    .disabled(readOnly)
                Text("Pinboard").fontWeight(.medium)
                HStack {
                    TextField("Unpinned", text: $draft.board)
                    Menu("Choose") {
                        Button("Unpin") { draft.board = "" }
                        ForEach(s.boards, id: \.self) { name in Button(name) { draft.board = name } }
                    }.fixedSize()
                }.disabled(readOnly)
                #endif
                Text(guidance)
                    .foregroundStyle(.secondary).font(.callout)
                HStack {
                    Spacer()
                    Button(readOnly ? "Done" : draft.isDirty ? "Discard" : "Cancel") { s.inspecting = nil }
                    if !readOnly {
                        Button("Save") {
                            failed = !draft.save(to: s)
                        }.buttonStyle(.glassProminent)
                    }
                }
            }.frame(width: 276)
        }
        .frame(maxWidth: 1000, maxHeight: .infinity)
        .onAppear { s.inspectorAppeared(draft) }
    }
}

// Check the native responder too. Context menus and Services can bypass key handling.
private final class InspectorTextView: NSTextView {
    var permitsExport: (Bool) -> Bool = { _ in false }

    override func copy(_ sender: Any?) {
        guard permitsExport(false) else { return }
        super.copy(sender)
    }

    override func cut(_ sender: Any?) {
        guard isEditable, permitsExport(true) else { return }
        super.cut(sender)
    }

    override func writeSelection(to board: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        permitsExport(false) && super.writeSelection(to: board, types: types)
    }

    override func writeSelection(to board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        permitsExport(false) && super.writeSelection(to: board, type: type)
    }

    override func dragSelection(with event: NSEvent, offset: NSSize, slideBack: Bool) -> Bool {
        permitsExport(false) && super.dragSelection(with: event, offset: offset, slideBack: slideBack)
    }
}

// No rich text imports, link recognition, or data detector previews for untrusted text.
struct PlainEditor: NSViewRepresentable {
    @Binding var text: String
    var editable = true
    let permitsExport: (Bool) -> Bool
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        #if SHELF_GUI_FIXTURE
        let view = FixtureEditor.scrollableTextView()
        precondition(view.documentView is FixtureEditor)
        #else
        let view = InspectorTextView.scrollableTextView()
        if !(view.documentView is InspectorTextView) {
            view.documentView = InspectorTextView(frame: view.contentView.bounds)
        }
        (view.documentView as? InspectorTextView)?.permitsExport = permitsExport
        #endif
        let editor = view.documentView as! NSTextView
        editor.isEditable = editable
        editor.isRichText = false
        editor.importsGraphics = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isAutomaticDataDetectionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.enabledTextCheckingTypes = 0
        editor.writingToolsBehavior = .none
        editor.font = .systemFont(ofSize: 18)
        editor.setAccessibilityLabel("Clip text")
        editor.delegate = context.coordinator
        return view
    }
    func updateNSView(_ view: NSScrollView, context: Context) {
        let editor = view.documentView as! NSTextView
        (editor as? InspectorTextView)?.permitsExport = permitsExport
        if editor.isEditable != editable { editor.isEditable = editable }
        if editor.string != text { editor.string = text }
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var owner: PlainEditor
        init(_ owner: PlainEditor) { self.owner = owner }
        func textDidChange(_ note: Notification) {
            if let editor = note.object as? NSTextView { owner.text = editor.string }
        }
    }
}
