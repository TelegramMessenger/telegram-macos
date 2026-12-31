import Foundation

public enum UniqueGiftBackgroundStyle: Hashable {
    case item(giftCenterY: CGFloat, cornerRadius: CGFloat, patternOnly: Bool = false)
    case message(patternCenterY: CGFloat, cornerRadius: CGFloat)
    case header(patternCenterY: CGFloat, patternOnly: Bool = false)
    case profile(avatarCenter: CGPoint, avatarSize: CGFloat, defaultHeight: CGFloat, gradientCenter: CGPoint)

    var parts: (kind: String, values: [CGFloat], patternOnly: Bool) {
        switch self {
        case let .item(giftCenterY, cornerRadius, patternOnly):
            return ("i", [giftCenterY, cornerRadius], patternOnly)
        case let .message(patternCenterY, cornerRadius):
            return ("m", [patternCenterY, cornerRadius], false)
        case let .header(patternCenterY, patternOnly):
            return (patternOnly ? "hp" : "h", [patternCenterY], patternOnly)
        case let .profile(avatarCenter, avatarSize, defaultHeight, gradientCenter):
            return ("p", [avatarCenter.x, avatarCenter.y, avatarSize, defaultHeight, gradientCenter.x, gradientCenter.y], false)
        }
    }
}

public struct UniqueGiftColors: Hashable {
    public let center: UInt32
    public let edge: UInt32
    public let pattern: UInt32

    public init(centerRGB: UInt32, edgeRGB: UInt32, patternRGB: UInt32) {
        self.center = centerRGB & 0xffffff
        self.edge = edgeRGB & 0xffffff
        self.pattern = patternRGB & 0xffffff
    }

    public init(center: Int32, edge: Int32, pattern: Int32) {
        self.init(centerRGB: UInt32(bitPattern: center), edgeRGB: UInt32(bitPattern: edge), patternRGB: UInt32(bitPattern: pattern))
    }

    public func mapped(_ transform: (UInt32) -> UInt32) -> UniqueGiftColors {
        UniqueGiftColors(centerRGB: transform(center), edgeRGB: transform(edge), patternRGB: transform(pattern))
    }
}
