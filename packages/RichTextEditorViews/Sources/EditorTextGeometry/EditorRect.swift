import Foundation

extension CGRect {
    var top: CGFloat { min(origin.y, origin.y + size.height) }
    var bottom: CGFloat { max(origin.y, origin.y + size.height) }
    var middleX: CGFloat { origin.x + size.width / 2 }
}
