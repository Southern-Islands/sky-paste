import Foundation

enum Placement {
    static func shelf(in visible: CGRect) -> CGRect {
        CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: min(410, visible.height))
    }
    static func hidden(_ frame: CGRect) -> CGRect {
        frame.offsetBy(dx: 0, dy: -frame.height)
    }
}
