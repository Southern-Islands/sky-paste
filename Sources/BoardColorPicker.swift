import SwiftUI

extension BoardColor {
    var ink: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .gray: .systemGray
        case .unset: .clear
        }
    }

    func swatch(selected: Bool = false) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { bounds in
            let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1))
            ink.setFill()
            circle.fill()
            let outline: NSColor = selected ? .white : .labelColor
            outline.withAlphaComponent(self == .unset || selected ? 0.9 : 0.35).setStroke()
            circle.lineWidth = self == .unset ? 1.5 : 1
            circle.stroke()
            return true
        }
    }
}

// A separate native button keeps color actions out of the collection's selection action.
struct BoardColorPicker: NSViewRepresentable {
    @ObservedObject var shelf: Shelf
    let name: String
    var selected = false

    func makeNSView(context: Context) -> BoardColorButton {
        let button = BoardColorButton(frame: .zero)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.focusRingType = .exterior
        button.setAccessibilityElement(true)
        button.setAccessibilityRole(.button)
        button.target = button
        button.action = #selector(BoardColorButton.showColors)
        return button
    }

    func updateNSView(_ button: BoardColorButton, context: Context) {
        button.shelf = shelf
        button.board = name
        let color = shelf.library.boardColors[name] ?? .unset
        button.image = color.swatch(selected: selected)
        button.isEnabled = shelf.canEditBoard(name)
        button.setAccessibilityLabel("Color for \(name)")
        button.setAccessibilityValue(color.label)
        button.setAccessibilityTitle("Color for \(name)")
        button.setAccessibilityHelp("Choose a board color or rename this board")
        button.toolTip = "\(name) · \(color.label) · Choose color or rename"
    }
}

final class BoardColorButton: NSButton {
    weak var shelf: Shelf?
    var board = ""
    override var acceptsFirstResponder: Bool { isEnabled }

    @objc func showColors() {
        colorMenu()?.popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.maxY : 0), in: self)
    }

    func colorMenu() -> NSMenu? {
        guard let shelf, shelf.canEditBoard(board) else { return nil }
        let menu = NSMenu(title: "Color for \(board)")
        let colors = shelf.library.boardColors
        let used = Set(colors.filter { $0.key != board }.values)
        for color in BoardColor.palette + [.unset] {
            let suffix = color != .unset && used.contains(color) ? " (in use)" : ""
            let item = menu.addItem(withTitle: color.label + suffix, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = color.rawValue
            item.image = color.swatch()
            item.state = colors[board] == color ? .on : .off
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Rename Board…", action: #selector(rename), keyEquivalent: "").target = self
        return menu
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard let shelf, shelf.canEditBoard(board), let raw = item.representedObject as? String,
              let color = BoardColor(rawValue: raw) else { return }
        shelf.library.setColor(color, for: board)
    }

    @objc private func rename() {
        guard let shelf, shelf.canEditBoard(board), let window, window.attachedSheet == nil else { return }
        let name = board
        let alert = NSAlert()
        alert.messageText = "Rename Board"
        alert.informativeText = "All clips on this board will move to the new name. Choose an unused name up to 40 characters."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = name
        field.setAccessibilityLabel("Board name")
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak shelf] response in
            guard response == .alertFirstButtonReturn, let shelf, shelf.canEditBoard(name) else { return }
            let next = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard next != name else { return }
            guard shelf.library.renameBoard(name, to: next) else {
                shelf.message = "Couldn’t rename board. Check the name and available memory."
                return
            }
            if shelf.boardFilter == name { shelf.boardFilter = next }
        }
    }
}
