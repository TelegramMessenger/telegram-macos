import Cocoa
import ColorPalette
import ThemeSettings
import TelegramTheme
import TGUIKit

func generateThemePreview(for palette: ColorPalette, wallpaper: Wallpaper, backgroundMode: TableBackgroundMode) -> CGImage {
    return generateImage(NSMakeSize(320, 320), rotatedContext: { size, ctx in
        let rect = NSMakeRect(0, 0, size.width, size.height)
        ctx.clear(rect)

        ctx.setFillColor(palette.chatBackground.cgColor)
        ctx.fill(rect)

        switch wallpaper {
        case .builtin, .file, .color, .gradient:
            ctx.saveGState()
            ctx.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            ctx.scaleBy(x: 1.0, y: -1.0)
            ctx.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
            drawBg(backgroundMode, palette: palette, bubbled: true, rect: rect, in: ctx)
            ctx.restoreGState()
        default:
            break
        }


        ctx.setFillColor(palette.background.cgColor)
        ctx.fill(NSMakeRect(0, 0, rect.width, 50))
        ctx.setFillColor(palette.background.cgColor)
        ctx.fill(NSMakeRect(0, rect.height - 50, rect.width, 50))



        ctx.setFillColor(palette.border.cgColor)
        ctx.fill(NSMakeRect(0, 50, rect.width, .borderSize))

        ctx.setFillColor(palette.border.cgColor)
        ctx.fill(NSMakeRect(0, rect.height - 50, rect.width, .borderSize))


        ctx.setFillColor(palette.grayForeground.cgColor)
        ctx.fillEllipse(in: NSMakeRect(20, (50 - 36) / 2, 36, 36))

        let chatAction = TelegramThemeHooks.shared.image(.iconChatActions).precomposed(palette.accentIcon)
        ctx.draw(chatAction, in: NSMakeRect(rect.width - 20 - chatAction.backingSize.width, (50 - chatAction.backingSize.height) / 2, chatAction.backingSize.width, chatAction.backingSize.height))

        let inputAttach = TelegramThemeHooks.shared.image(.iconChatAttach).precomposed(palette.grayIcon, flipVertical: true)
        ctx.draw(inputAttach, in: NSMakeRect(20, rect.height - 50 + ((50 - inputAttach.backingSize.height) / 2), inputAttach.backingSize.width, inputAttach.backingSize.height))

        let micro = TelegramThemeHooks.shared.image(.iconRecordVoice).precomposed(palette.grayIcon, flipVertical: true)
        ctx.draw(micro, in: NSMakeRect(rect.width - 20 - inputAttach.backingSize.width, (rect.height - 50 + (50 - micro.backingSize.height) / 2), micro.backingSize.width, micro.backingSize.height))

        let chatServiceItemColor: NSColor


        switch wallpaper {
        case .builtin, .file, .color, .gradient:
            switch backgroundMode {
            case let .background(image, _, colors, _, _):
                if let colors = colors, let first = colors.first {
                    let blended = colors.reduce(first, { color, with in
                        return color.blended(withFraction: 0.5, of: with)!
                    })
                    chatServiceItemColor = getAverageColor(blended)
                } else {
                    chatServiceItemColor = getAverageColor(image)
                }
            case let .color(color):
                if color != palette.background {
                    chatServiceItemColor = getAverageColor(color)
                } else {
                    chatServiceItemColor = color
                }
            case let .gradient(colors, _):
                let blended = colors.reduce(colors.first!, { color, with in
                    return color.blended(withFraction: 0.5, of: with)!
                })
                chatServiceItemColor = getAverageColor(blended)
            case let .tiled(image):
                chatServiceItemColor = getAverageColor(image)
            case .plain:
                chatServiceItemColor = palette.chatBackground
            }
        default:
            chatServiceItemColor = getAverageColor(palette.chatBackground)
        }



        ctx.setFillColor(chatServiceItemColor.cgColor)
        let path = CGMutablePath()
        path.addRoundedRect(in: NSMakeRect(rect.width / 2 - 30, rect.height - 50 - 10 - 60 - 5 - 20 - 5, 60, 20), cornerWidth: 10, cornerHeight: 10)

        ctx.addPath(path)
        ctx.closePath()
        ctx.fillPath()


        CATransaction.begin()
        if true {

            let image = generateImage(NSMakeSize(150, 30), rotatedContext: { size, ctx in
                ctx.clear(NSMakeRect(0, 0, size.width, size.height))
                let data = messageBubbleImageModern(incoming: false, fillColor: palette.blendedOutgoingColors, strokeColor: .clear, neighbors: .none)

                let layer = CALayer()
                layer.frame = NSMakeRect(0, 0, 150, 30)
                layer.contentsScale = 2.0
                let imageSize = data.0.backingSize
                let insets = data.1
                let halfPixelFudge: CGFloat = 0.49
                let otherPixelFudge: CGFloat = 0.02
                var contentsCenter: CGRect  = NSMakeRect(0.0, 0.0, 1.0, 1.0);
                if (insets.left > 0 || insets.right > 0) {
                    contentsCenter.origin.x = ((insets.left + halfPixelFudge) / imageSize.width);
                    contentsCenter.size.width = (imageSize.width - (insets.left + insets.right + 1.0) + otherPixelFudge) / imageSize.width;
                }
                if (insets.top > 0 || insets.bottom > 0) {
                    contentsCenter.origin.y = ((insets.top + halfPixelFudge) / imageSize.height);
                    contentsCenter.size.height = (imageSize.height - (insets.top + insets.bottom + 1.0) + otherPixelFudge) / imageSize.height;
                }
                layer.contentsGravity = .resize;
                layer.contentsCenter = contentsCenter;
                layer.contents = data.0

                layer.render(in: ctx)
            })!

            var bubble = image
            bubble = generateImage(NSMakeSize(150, 30), contextGenerator: { size, ctx in
                let colors = palette.bubbleBackground_outgoing.map { $0.withAlphaComponent(1.0) }
                let rect = NSMakeRect(0, 0, size.width, size.height)
                ctx.clear(rect)
                ctx.clip(to: rect, mask: image)

                if colors.count > 1 {
                    let gradient = CGGradient.evenlySpaced(colors)!
                    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: rect.height), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                } else if colors.count == 1 {
                    ctx.setFillColor(colors[0].cgColor)
                    ctx.fill(rect)
                }

            })!
            ctx.draw(bubble, in: NSMakeRect(160, 230, 150, 30))

        }

        if true {
            let image = generateImage(NSMakeSize(150, 30), rotatedContext: { size, ctx in
                ctx.clear(NSMakeRect(0, 0, size.width, size.height))
                let data = messageBubbleImageModern(incoming: true, fillColor: palette.bubbleBackground_incoming, strokeColor: .clear, neighbors: .none)

                let layer = CALayer()
                layer.frame = NSMakeRect(0, 0, 150, 30)
                layer.contentsScale = 2.0
                let imageSize = data.0.backingSize
                let insets = data.1
                let halfPixelFudge: CGFloat = 0.49
                let otherPixelFudge: CGFloat = 0.02
                var contentsCenter: CGRect  = NSMakeRect(0.0, 0.0, 1.0, 1.0);
                if (insets.left > 0 || insets.right > 0) {
                    contentsCenter.origin.x = ((insets.left + halfPixelFudge) / imageSize.width);
                    contentsCenter.size.width = (imageSize.width - (insets.left + insets.right + 1.0) + otherPixelFudge) / imageSize.width;
                }
                if (insets.top > 0 || insets.bottom > 0) {
                    contentsCenter.origin.y = ((insets.top + halfPixelFudge) / imageSize.height);
                    contentsCenter.size.height = (imageSize.height - (insets.top + insets.bottom + 1.0) + otherPixelFudge) / imageSize.height;
                }
                layer.contentsGravity = .resize;
                layer.contentsCenter = contentsCenter;
                layer.contents = data.0

                layer.render(in: ctx)
            })!

            ctx.draw(image, in: NSMakeRect(10, 200, 150, 30))

        }
        CATransaction.commit()

    })!
}

func generateSyntaxThemeParams(_ presentationTheme: TelegramPresentationTheme, bubbled: Bool, isIncoming: Bool) -> [String: NSColor] {
    var textColor = presentationTheme.chat.textColor(isIncoming, bubbled)
    var grayColor = presentationTheme.chat.grayText(isIncoming, bubbled)
    var redColor = presentationTheme.chat.redUI(isIncoming, bubbled)
    var greenColor = presentationTheme.chat.greenUI(isIncoming, bubbled)
    var blueColor = presentationTheme.chat.linkColor(isIncoming, bubbled)
    var purpleColor = presentationTheme.colors.peerAvatarVioletTop

    if presentationTheme.colors.isDark {
        textColor = textColor.lighter(amount: 0.05)
        grayColor = grayColor.lighter(amount: 0.05)
        redColor = redColor.lighter(amount: 0.05)
        greenColor = greenColor.lighter(amount: 0.05)
        blueColor = blueColor.lighter(amount: 0.05)
        purpleColor = purpleColor.lighter(amount: 0.05)
    } else {
        textColor = textColor.darker(amount: 0.15)
        grayColor = grayColor.darker(amount: 0.15)
        redColor = redColor.darker(amount: 0.15)
        greenColor = greenColor.darker(amount: 0.15)
        blueColor = blueColor.darker(amount: 0.15)
        purpleColor = blueColor.darker(amount: 0.15)
    }
    return [
        "comment": grayColor,
        "block-comment": grayColor,
        "prolog": grayColor,
        "doctype": grayColor,
        "cdata": grayColor,
        "punctuation": grayColor,
        "property": purpleColor,
        "tag": greenColor,
        "boolean": greenColor,
        "number": greenColor,
        "constant": redColor,
        "symbol": redColor,
        "deleted": redColor,
        "selector": redColor,
        "attr-name": redColor,
        "string": textColor,
        "char": purpleColor,
        "builtin": textColor,
        "inserted": greenColor,
        "operator": blueColor,
        "entity": blueColor,
        "url": blueColor,
        "atrule": textColor,
        "attr-value": blueColor,
        "keyword": blueColor,
        "function-definition": greenColor,
        "class-name": redColor
    ]
}
