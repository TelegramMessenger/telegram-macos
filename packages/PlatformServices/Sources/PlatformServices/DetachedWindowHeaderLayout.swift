import Foundation

public struct DetachedWindowHeaderLayout {
    public static let standardLayoutWidth: CGFloat = 650
    public static func usesCompactLayout(width: CGFloat) -> Bool { width < standardLayoutWidth }
    public static let sideInset: CGFloat = 12, topInset: CGFloat = 12, height: CGFloat = 40, spacing: CGFloat = 10
    public let buttonsOffset: CGPoint, capsuleFrame: CGRect
    public init(buttonsFrame: CGRect, titlebarFrame: CGRect) {
        let buttons = (origin: buttonsFrame.origin, size: buttonsFrame.size)
        let padding = floor((Self.height - buttons.size.height) / 2)
        let maxShiftY = titlebarFrame.origin.y + titlebarFrame.size.height - buttons.origin.y - buttons.size.height
        buttonsOffset = CGPoint(x: Self.sideInset + padding - buttons.origin.x, y: min(Self.topInset + padding - buttons.origin.y, maxShiftY))
        let top = buttons.origin.y + buttonsOffset.y + (buttons.size.height - Self.height) / 2
        capsuleFrame = CGRect(origin: CGPoint(x: Self.sideInset, y: top), size: CGSize(width: buttons.size.width + padding * 2, height: Self.height))
    }
    public var reservedWidth: CGFloat { capsuleFrame.origin.x + capsuleFrame.size.width + Self.spacing }
}
