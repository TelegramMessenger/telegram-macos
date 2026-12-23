import Foundation

extension CGRect {
    var left: CGFloat { min(origin.x, origin.x + size.width) }
    var right: CGFloat { max(origin.x, origin.x + size.width) }
    var top: CGFloat { min(origin.y, origin.y + size.height) }
    var bottom: CGFloat { max(origin.y, origin.y + size.height) }
    var middleX: CGFloat { origin.x + size.width / 2 }
    var middleY: CGFloat { origin.y + size.height / 2 }
}
