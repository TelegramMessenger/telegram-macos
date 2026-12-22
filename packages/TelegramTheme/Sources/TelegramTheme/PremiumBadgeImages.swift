import Foundation
import LoomCore; import LoomUI; import PlatformServices; import FoundationUtils; import Colors

public func generatePremium(_ reversed: Bool, color: PlatformColor, small: Bool = false) -> LoomPixelImage {
    let mask = TelegramThemeHooks.shared.image(small ? .iconPeerPremium : .iconPremiumStickerPack).precomposed()
    return generateMaskedFillImage(small ? NSMakeSize(16, 16) : NSMakeSize(24, 24), mask: mask, color: color, rotated: reversed)
}

public func generateCheckSelected(foregroundColor: PlatformColor, backgroundColor: PlatformColor) -> LoomPixelImage {
    let icon = TelegramThemeHooks.shared.image(.iconCheck).precomposed(foregroundColor.cgColor)
    return generateShapeImage(icon.backingSize, fill: .circle(backgroundColor, inset: 2), icon: icon, placement: .fill)
}
