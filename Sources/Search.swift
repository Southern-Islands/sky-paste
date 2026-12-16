import SwiftUI

struct Search: NSViewRepresentable {
    @Binding var text: String
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "Search clips"
        field.sendsSearchStringImmediately = true
        field.recentsAutosaveName = nil
        field.maximumRecents = 0
        field.controlSize = .large
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Search clips")
        return field
    }
    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
        DispatchQueue.main.async { field.window?.initialFirstResponder = field }
    }
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var search: Search
        init(_ search: Search) { self.search = search }
        func controlTextDidChange(_ obj: Notification) {
            if let field = obj.object as? NSSearchField { search.text = field.stringValue }
        }
        func controlTextDidBeginEditing(_ obj: Notification) {
            guard let field = obj.object as? NSSearchField,
                  let editor = field.currentEditor() as? NSTextView else { return }
            editor.isAutomaticTextReplacementEnabled = false
            editor.isAutomaticLinkDetectionEnabled = false
            editor.isAutomaticDataDetectionEnabled = false
            editor.enabledTextCheckingTypes = 0
            editor.isAutomaticSpellingCorrectionEnabled = false
            editor.writingToolsBehavior = .none
        }
    }
}
