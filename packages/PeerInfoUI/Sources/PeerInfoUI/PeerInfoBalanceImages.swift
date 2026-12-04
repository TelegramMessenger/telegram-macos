import Cocoa
import TGUIKit
import TelegramTheme

func generateStarBalanceIcon(_ text: String) -> CGImage {
    return generateBalanceIcon(text: text, icon: TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(flipVertical: true, zoom: 0.75), spacing: 1)
}


func generateTonBalanceIcon(_ text: String) -> CGImage {
    return generateBalanceIcon(text: text, icon: TelegramThemeHooks.shared.image(.iconTonCurrency).precomposed(flipVertical: true, zoom: 0.75), spacing: 1)
}

private func generateBalanceIcon(text: String, icon: CGImage, spacing: CGFloat) -> CGImage {
    let textNode = TextNode.layoutText(.initialize(string: text, color: theme.colors.grayText, font: .normal(.text)), nil, 1, .end, NSMakeSize(.greatestFiniteMagnitude, 20), nil, false, .center)
    let icon = icon
    var size = textNode.0.size

    size.width += icon.backingSize.width + spacing
    size.height = max(size.height, icon.backingSize.height)
    return generateImage(size, rotatedContext: { size, ctx in
        ctx.clear(size.bounds)

        let iconRect = size.bounds.focusY(icon.backingSize, x: 0)
        let textRect = size.bounds.focusY(textNode.0.size, x: iconRect.maxX + spacing)
        ctx.draw(icon, in: iconRect)

        textNode.1.draw(textRect, in: ctx, backingScaleFactor: System.backingScale, backgroundColor: .clear)
    })!
}

func generateTonAndStarBalanceIcon(ton: String?, stars: String?) -> CGImage {


    let starsIcon: CGImage?
    let tonIcon: CGImage?
    if let stars {
        starsIcon = generateBalanceIcon(text: stars, icon: TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed(flipVertical: true, zoom: 0.75), spacing: 1)
    } else {
        starsIcon = nil
    }
    if let ton = ton {
        tonIcon = generateBalanceIcon(text: ton, icon: TelegramThemeHooks.shared.image(.iconTonBalanceFilled).precomposed(flipVertical: true, zoom: 0.75), spacing: 2)
    } else {
        tonIcon = nil
    }

    var size = NSMakeSize(0, 0)
    if let tonIcon {
        size.width += tonIcon.backingSize.width
        size.height = tonIcon.backingSize.height
    }
    if let starsIcon {
        size.width += starsIcon.backingSize.width
        size.height = max(size.height, starsIcon.backingSize.height)
    }
    if starsIcon != nil, tonIcon != nil {
        size.width += 2
    }

    return generateImage(size, contextGenerator: { size, ctx in
        ctx.clear(size.bounds)

        if let tonIcon, let starsIcon {
            let tonRect = size.bounds.focusY(tonIcon.backingSize, x: 0)
            let starsRect = size.bounds.focusY(starsIcon.backingSize, x: tonRect.maxX + 2)

            ctx.draw(tonIcon, in: tonRect)
            ctx.draw(starsIcon, in: starsRect)

        } else if let tonIcon {
            let tonRect = size.bounds.focusY(tonIcon.backingSize, x: 0)
            ctx.draw(tonIcon, in: tonRect)
        } else if let starsIcon {
            let starsRect = size.bounds.focusY(starsIcon.backingSize, x: 0)
            ctx.draw(starsIcon, in: starsRect)
        }
    })!
}
