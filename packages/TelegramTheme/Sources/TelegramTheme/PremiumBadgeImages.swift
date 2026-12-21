import Cocoa
import LoomAppKit; import FoundationUtils; import Colors

public func generatePremium(_ reversed: Bool, color: NSColor, small: Bool = false) -> CGImage {
    let mask = TelegramThemeHooks.shared.image(small ? .iconPeerPremium : .iconPremiumStickerPack).precomposed()
    return generateMaskedFillImage(small ? NSMakeSize(16, 16) : NSMakeSize(24, 24), mask: mask, color: color, rotated: reversed)
}

public func generateCheckSelected(foregroundColor: NSColor, backgroundColor: NSColor) -> CGImage {
    let icon = TelegramThemeHooks.shared.image(.iconCheck).precomposed(foregroundColor)
    return generateShapeImage(icon.backingSize, fill: .circle(backgroundColor, inset: 2), icon: icon, placement: .fill)
}
