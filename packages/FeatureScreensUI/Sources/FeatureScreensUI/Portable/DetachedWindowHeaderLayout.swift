import Foundation

public struct DetachedWindowHeaderLayout: Equatable {
    public static let standardLayoutWidth: CGFloat = 650
    public static func usesCompactLayout(width: CGFloat) -> Bool { width < standardLayoutWidth }
    public static let sideInset: CGFloat = 12, topInset: CGFloat = 12, height: CGFloat = 40, spacing: CGFloat = 10
    public let buttonsOffset: CGPoint, capsuleFrame: CGRect
    public init(buttonsFrame: CGRect, titlebarFrame: CGRect) {
        let padding = floor((Self.height - buttonsFrame.height) / 2)
        let maxShiftY = titlebarFrame.maxY - buttonsFrame.maxY
        let dy = min(Self.topInset + padding - buttonsFrame.minY, maxShiftY)
        let dx = Self.sideInset + padding - buttonsFrame.minX
        buttonsOffset = CGPoint(x: dx, y: dy)
        let placed = buttonsFrame.offsetBy(dx: dx, dy: dy)
        capsuleFrame = CGRect(x: Self.sideInset, y: placed.midY - Self.height / 2, width: placed.width + padding * 2, height: Self.height)
    }
    public var reservedWidth: CGFloat { capsuleFrame.maxX + Self.spacing }
}
