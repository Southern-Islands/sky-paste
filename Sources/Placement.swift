import Foundation

struct Placement {
    let width: CGFloat
    let height: CGFloat
    var wide: Bool { width >= 2200 && height >= 900 }
    var cardWidth: CGFloat { wide ? 382 : (width >= 1300 ? 316 : 282) }
    var shelfHeight: CGFloat { min(height, wide ? 506 : (height >= 760 ? 444 : 410)) }
    var cardHeight: CGFloat { max(205, shelfHeight - 176) }
    static func shelf(in visible: CGRect) -> CGRect {
        let size = Placement(width: visible.width, height: visible.height)
        return CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: size.shelfHeight)
    }
    static func hidden(_ frame: CGRect) -> CGRect {
        frame.offsetBy(dx: 0, dy: -frame.height)
    }
}
