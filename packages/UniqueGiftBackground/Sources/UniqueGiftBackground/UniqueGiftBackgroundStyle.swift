import Foundation
@_exported import UniqueGiftRenderer

public enum UniqueGiftBackgroundStyle: Hashable {
    case item(giftCenterY: CGFloat, cornerRadius: CGFloat, patternOnly: Bool = false)
    case message(patternCenterY: CGFloat, cornerRadius: CGFloat)
    case header(patternCenterY: CGFloat)
    case profile(avatarCenter: CGPoint, avatarSize: CGFloat, defaultHeight: CGFloat, gradientCenter: CGPoint)

    func geometry(size: CGSize) -> UniqueGiftBackgroundGeometry {
        switch self {
        case let .item(giftCenterY, cornerRadius, patternOnly):
            return .item(size: size, giftCenterY: giftCenterY, cornerRadius: cornerRadius, patternOnly: patternOnly)
        case let .message(patternCenterY, cornerRadius):
            return .message(size: size, patternCenterY: patternCenterY, cornerRadius: cornerRadius)
        case let .header(patternCenterY):
            return .header(size: size, patternCenterY: patternCenterY)
        case let .profile(avatarCenter, avatarSize, defaultHeight, gradientCenter):
            return .profile(size: size, avatarCenter: avatarCenter, avatarSize: avatarSize, defaultHeight: defaultHeight, gradientCenter: gradientCenter)
        }
    }
}
