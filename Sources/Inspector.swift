import SwiftUI

struct Inspector: View {
    @ObservedObject var s: Shelf
    let clip: Clip
    @State private var title = ""
    @State private var board = ""
    @State private var text = ""
    @State private var failed = false

    var body: some View {
        HStack(spacing: 24) {
            if let data = clip.image, let image = ClipImage.preview(data, size: 1400) {
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity)
            } else {
                PlainEditor(text: $text)
                    .padding(12).background(.background, in: .rect(cornerRadius: 12))
                    .accessibilityLabel("Clip text")
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Name").fontWeight(.medium)
                TextField("Untitled", text: $title)
                Text("Pinboard").fontWeight(.medium)
                HStack {
                    TextField("Unpinned", text: $board)
                    Menu("Choose") {
                        Button("Unpin") { board = "" }
                        ForEach(s.boards, id: \.self) { name in Button(name) { board = name } }
                    }.fixedSize()
                }
                Text(failed ? "Enter nonempty text within the size limit." :
                     "Enter a board name to pin. Editing text removes rich formatting.")
                    .foregroundStyle(.secondary).font(.callout)
                HStack {
                    Spacer()
                    Button("Cancel") { s.inspecting = nil }
                    Button("Save") {
                        let name = String(board.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
                        if s.library.update(clip.id, title: title, text: text, board: name.isEmpty ? nil : name) {
                            s.inspecting = nil
                            s.expire()
                        } else { failed = true }
                    }.buttonStyle(.glassProminent)
                }
            }.frame(width: 276)
        }
        .frame(maxWidth: 1000, maxHeight: .infinity)
        .onAppear { title = clip.title; board = clip.board ?? ""; text = clip.text }
    }
}

// No rich text imports, link recognition, or data detector previews for untrusted text.
struct PlainEditor: NSViewRepresentable {
    @Binding var text: String
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let view = NSTextView.scrollableTextView()
        let editor = view.documentView as! NSTextView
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
