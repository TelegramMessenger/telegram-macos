import Cocoa
import Localization
import TelegramCore
import TelegramTheme
import TGUIKit
import UniqueGiftBackground

public final class GiftNumberBadgeView: GiftRibbonView {
    public enum Style {
        case number
        case sold
    }

    public func update(gift: StarGift.UniqueGift, style: Style?, artworkSize: NSSize) {
        guard let style else {
            isHidden = true
            return
        }

        let colors: [NSColor]
        let text: String
        switch style {
        case .number:
            colors = StarGift.unique(gift).backdropColor?.last.map(GiftRibbonPalette.collectible(outer:)) ?? GiftRibbonPalette.blue(isDark: theme.colors.isDark)
            text = "#\(gift.number)"
        case .sold:
            colors = GiftRibbonPalette.red(isDark: theme.colors.isDark)
            text = strings().chatServiceGiftRibbonSold
        }

        update(text: text, colors: colors)
        isHidden = false
        let side = floor(min(artworkSize.width, artworkSize.height) / 2)
        frame = NSMakeRect(artworkSize.width - side, 0, side, side)
    }
}

public func generateTextIcon_NewBadge_Flipped(bgColor: NSColor, textColor: NSColor) -> CGImage {
    let image = generateTextIcon_AccentBadge(text: strings().badgeNew, bgColor: bgColor, textColor: textColor)
    return generateImage(image.systemSize, rotatedContext: { size, ctx in
        ctx.clear(size.bounds)
        ctx.draw(image, in: image.systemSize.bounds)
    })!
}
