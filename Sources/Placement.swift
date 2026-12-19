import AppKit

struct Placement: Equatable {
    static let edgeInset: CGFloat = 8
    let width: CGFloat
    let height: CGFloat
    var scale: CGFloat = 1
    var leftInset: CGFloat = 0
    var rightInset: CGFloat = 0
    var wide: Bool { width >= 2200 && height >= 900 }
    // Roughly square cards, a little wider than tall for a legible text preview.
    var cardWidth: CGFloat {
        max(1, min(width - leftInset - rightInset - 48, ceil(cardHeight * 1.06)))
    }
    var toolbarHeight: CGFloat { ceil(36 * scale) }
    var shelfHeight: CGFloat {
        min(height, ceil((wide ? 332 : height >= 760 ? 310 : 292) * scale))
    }
    var cardHeight: CGFloat { max(1, shelfHeight - toolbarHeight - 48) }
    var previewSize: CGFloat { (wide ? 20 : 17) * scale }
    var labelSize: CGFloat { (wide ? 15 : 13) * scale }

    static func layout(on screen: CGRect, visible: CGRect, scale: CGFloat = 1) -> Placement {
        Placement(width: screen.width, height: screen.height, scale: scale,
                  leftInset: max(0, visible.minX - screen.minX),
                  rightInset: max(0, screen.maxX - visible.maxX))
    }
    // Matching outside insets at the left, right and bottom on every display.
    static func shelf(in screen: CGRect, scale: CGFloat = 1, height: CGFloat? = nil) -> CGRect {
        let size = Placement(width: screen.width, height: screen.height, scale: scale)
        let tallest = max(1, screen.height - 2 * edgeInset)
        return CGRect(x: screen.minX + edgeInset, y: screen.minY + edgeInset, width: screen.width - 2 * edgeInset,
                      height: min(tallest, height ?? size.shelfHeight))
    }
    // Settings grows upward, stays below the menu bar and never shrinks below the shelf.
    static func settingsHeight(screen: CGRect, visible: CGRect, scale: CGFloat = 1) -> CGFloat {
        let base = Placement(width: screen.width, height: screen.height, scale: scale).shelfHeight
        let available = visible.maxY - edgeInset - (screen.minY + edgeInset)
        return max(base, min(available, ceil(640 * scale)))
    }
    static func hidden(_ frame: CGRect) -> CGRect {
        frame.offsetBy(dx: 0, dy: -(frame.height + edgeInset))
    }
    // Never animate through a second display directly below the shelf.
    static func canSlide(_ frame: CGRect, screens: [CGRect]) -> Bool {
        !screens.contains { !$0.intersection(hidden(frame)).isEmpty }
    }
}

// Which ends of a horizontal list have more content beyond the visible area.
struct EdgeOverflow: Equatable {
    var leading = false
    var trailing = false
    init(leading: Bool = false, trailing: Bool = false) { self.leading = leading; self.trailing = trailing }
    init(offset: CGFloat, visible: CGFloat, content: CGFloat) {
        leading = offset > 1
        trailing = offset + visible < content - 1
    }
}

class EdgePanel: NSPanel {
    static var shelfLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
    }
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
    func slide(to frame: CGRect, showing: Bool, completion: @escaping () -> Void = {}) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = showing ? 0.23 : 0.17
            context.timingFunction = CAMediaTimingFunction(name: showing ? .easeOut : .easeIn)
            animator().setFrame(frame, display: true)
            animator().alphaValue = showing ? 1 : 0
        } completionHandler: { completion() }
    }
}
