import Cocoa
import TelegramTheme
import TGUIKit

public func generalPrepaidGiveawayIcon(_ bgColor: NSColor, count: NSAttributedString) -> CGImage {
    let layout = TextNode.layoutText(count, nil, 1, .end, NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude), nil, false, .center)
    let image = TelegramThemeHooks.shared.image(.iconBoostPrepaid).precomposed(bgColor, flipVertical: true)

    return generateImage(NSMakeSize(layout.0.size.width + 10 + image.backingSize.width + 5, 24), rotatedContext: { size, ctx in
        ctx.clear(size.bounds)
        ctx.round(size, size.height / 2)
        ctx.setFillColor(bgColor.withAlphaComponent(0.2).cgColor)
        ctx.fill(size.bounds)
        
        var rect = size.bounds.focus(layout.0.size)
        rect.origin.x = size.width - rect.size.width - 5
        layout.1.draw(rect, in: ctx, backingScaleFactor: 2, backgroundColor: .clear)
        
        var imageRect = size.bounds.focus(image.backingSize)
        imageRect.origin.x = 5
        ctx.draw(image, in: imageRect)
    })!
}

private func makeDisclosureBadgeLine(_ text: NSAttributedString, font: NSFont, maxWidth: CGFloat) -> CTLine? {
    guard text.length > 0, maxWidth.isFinite, maxWidth > 0 else { return nil }
    let typesetter = CTTypesetterCreateWithAttributedString(text)
    let original = CTTypesetterCreateLineWithOffset(typesetter, CFRange(location: 0, length: text.length), 0)
    let width = CGFloat(CTLineGetTypographicBounds(original, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(original))
    guard width >= maxWidth else { return original }
    let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [
        .font: font,
        .foregroundColor: NSColor.white
    ]))
    return CTLineCreateTruncatedLine(original, Double(maxWidth), .middle, token) ?? token
}

public func generateDisclosureActionBoostLevelBadgeImage(text: String) -> CGImage {
    let font = NSFont.medium(12.0)
    let attributedText = NSAttributedString(string: text, attributes: [
        .font: font,
        .foregroundColor: NSColor.white
    ])
    let bounds = attributedText.boundingRect(with: CGSize(width: 100.0, height: 100.0), options: .usesLineFragmentOrigin, context: nil)
    let leftInset: CGFloat = 16.0
    let rightInset: CGFloat = 4.0
    let size = CGSize(width: leftInset + rightInset + ceil(bounds.width), height: 20.0)
    let line = makeDisclosureBadgeLine(attributedText, font: font, maxWidth: size.width)
    return generateImage(size, rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        let path = CGMutablePath()
        path.addRoundedRect(in: CGRect(origin: CGPoint(), size: size), cornerWidth: 4, cornerHeight: 4)
        context.addPath(path)
        context.clip()
        
        var locations: [CGFloat] = [0.0, 1.0]
        let colors: [CGColor] = [NSColor(rgb: 0x9076FF).cgColor, NSColor(rgb: 0xB86DEA).cgColor]
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations)!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: size.width, y: 0.0), options: CGGradientDrawingOptions())
        
        context.resetClip()
        
        let image = TelegramThemeHooks.shared.image(.iconEmojiLock).precomposed(flipVertical: true)
        
        if let image = generateTintedImage(image: image, color: .white) {
            let imageFit: CGFloat = 14.0
            let imageSize = image.size.aspectFitted(CGSize(width: imageFit, height: imageFit))
            let imageRect = CGRect(origin: CGPoint(x: 2.0, y: floorToScreenPixels((size.height - imageSize.height) * 0.5)), size: imageSize)
            context.draw(image, in: imageRect)
        }
        
        if let line {
            context.textMatrix = CGAffineTransform(scaleX: 1.0, y: 1.0)
            context.textPosition = CGPoint(x: leftInset, y: floorToScreenPixels((size.height - bounds.height) * 0.5) + 4.0)
            CTLineDraw(line, context)
        }
        
    })!
}
