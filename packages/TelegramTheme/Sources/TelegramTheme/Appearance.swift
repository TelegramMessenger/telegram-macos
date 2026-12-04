import Cocoa
import TGUIKit
import TelegramCore
import InAppSettings
import SwiftSignalKit
import Postbox
import TelegramIconsTheme
import ColorPalette
import ThemeSettings
import Localization







#if !SHARE
#endif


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







#if !SHARE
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
#endif









private func generateAvatarStarBadge(color: NSColor) -> CGImage {
    let image = TelegramThemeHooks.shared.image(.iconStarCurrency).precomposed()
    let bigImage = TelegramThemeHooks.shared.image(.iconStarOutline).precomposed()
    return generateImage(bigImage.systemSize, contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        
        
        ctx.clip(to: size.bounds, mask: bigImage)
        ctx.clear(size.bounds)
        
        ctx.setFillColor(color.cgColor)
        ctx.fill(size.bounds)

        ctx.draw(image, in: size.bounds.focus(image.backingSize))
    })!
}

private func generateAvatarStarBadgeLarge(color: NSColor) -> CGImage {
    let image = TelegramThemeHooks.shared.image(.iconStarCurrencyBigSize).precomposed()
    let bigImage = TelegramThemeHooks.shared.image(.iconStarOutlineBigSize).precomposed()
    return generateImage(bigImage.backingSize, contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        
        
        ctx.clip(to: size.bounds, mask: bigImage)
        ctx.clear(size.bounds)
        
        ctx.setFillColor(color.cgColor)
        ctx.fill(size.bounds)

        ctx.draw(image, in: size.bounds.focus(image.backingSize))
    })!
}










public func generateLiveStreamBadge(fontSize: CGFloat = .small, outerColor: NSColor? = nil) -> CGImage {
    let colors = theme.colors
    let monochrome = colors.parent.isMonochrome
    let background = monochrome ? colors.accent : TelegramThemeHooks.shared.liveStreamBadgeColor()
    let foreground = monochrome ? colors.underSelectedColor : .white
    let inner = generateTextIcon_AccentBadge(text: "LIVE", bgColor: background, textColor: foreground, fontSize: fontSize, round: true)
    
    if let outerColor {
        let size = inner.backingSize.bounds.insetBy(dx: -2, dy: -2).size
        return generateImage(size, contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            ctx.setFillColor(outerColor.cgColor)
            ctx.round(size, size.height / 2)
            ctx.fill(size.bounds)
            
            ctx.draw(inner, in: size.bounds.focus(inner.backingSize))
        })!
    } else {
        return inner
    }
}


private func generateGradientBubble(_ colors: [NSColor]) -> CGImage {
    var colors = colors
    if !System.supportsTransparentFontDrawing {
        let blended = colors.reduce(colors.first!, {
            $0.blended(withFraction: 0.5, of: $1)!
        })
        for (i, _) in colors.enumerated() {
            colors[i] = blended
        }
    }
    
    return generateImage(CGSize(width: 32, height: 32), opaque: true, scale: 1.0, rotatedContext: { size, context in
        
        if colors.count > 1 {
            if colors.count == 2 {
                let gradient = CGGradient.evenlySpaced(colors, colorSpace: DeviceGraphicsContextSettings.shared.colorSpace)!
                
                context.drawLinearGradient(gradient, start: CGPoint(), end: CGPoint(x: 0.0, y: size.height), options: CGGradientDrawingOptions())
            } else {
                let preview = AnimatedGradientBackgroundView.generatePreview(size: NSMakeSize(32, 32), colors: colors)
                context.draw(preview, in: size.bounds)
            }
           
        } else if let color = colors.first {
            context.setFillColor(color.cgColor)
            context.fill(size.bounds)
        }
    })!
}

private func generateProfileIcon(_ image: CGImage, backgroundColor: NSColor) -> CGImage {
    return generateImage(image.backingSize, contextGenerator: { size, ctx in
        let rect = CGRect(origin: CGPoint(), size: size)
        ctx.clear(rect)
        

        
        ctx.setFillColor(backgroundColor.cgColor)
        ctx.fillEllipse(in: NSMakeRect(2, 2, rect.width - 4, rect.height - 4))
        
        ctx.clip(to: CGRect(origin: CGPoint(), size: size), mask: image)
        
        ctx.clear(rect)
     
        
 //      ctx.clip(to: rect)
//
//        ctx.setFillColor(NSColor.red.cgColor)
//        ctx.fillEllipse(in: NSMakeRect(2, 2, rect.width - 4, rect.height - 4))

        
    })!
}


private func generateChatAction(_ image: CGImage, background: NSColor) -> CGImage {
    return generateImage(NSMakeSize(36, 36), contextGenerator: { size, ctx in
        let rect = CGRect(origin: CGPoint(), size: size)
        ctx.clear(rect)
        
        ctx.setFillColor(NSColor.clear.cgColor)
        ctx.fillEllipse(in: rect)
        ctx.draw(image, in: rect.focus(image.backingSize))
        
    })!
}

private func generateTodoSelection(color: NSColor) -> CGImage {
    return generateImage(NSMakeSize(19, 19), rotatedContext: { size, ctx in
        ctx.clear(size.bounds)
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: size.bounds.focus(NSMakeSize(6, 6)))
    })!
}
private func generateTodoSelected(color: NSColor) -> CGImage {
    let image = TelegramThemeHooks.shared.image(.iconTodoOtherCheck).precomposed(color)
    return generateImage(NSMakeSize(19, 19), contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        ctx.draw(image, in: size.bounds.focus(image.backingSize))
    })!
}

private func generatePollIcon(_ image: NSImage, backgound: NSColor) -> CGImage {
    return generateImage(NSMakeSize(19, 19), contextGenerator: { size, ctx in
        let rect = NSMakeRect(0, 0, size.width, size.height)
        ctx.clear(rect)
        
        ctx.setBlendMode(.copy)
        ctx.round(size, size.height / 2)
        
        
        if backgound != NSColor(0xffffff) {
            ctx.setFillColor(NSColor(0xffffff).cgColor)
            ctx.fillEllipse(in: rect)
        }
        
        ctx.setFillColor(backgound.cgColor)
        ctx.fillEllipse(in: rect.insetBy(dx: 1, dy: 1))
        
        
        ctx.setBlendMode(.normal)
        let image = image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        if backgound == NSColor(0xffffff) {
            ctx.clip(to: rect, mask: image)
            ctx.clear(rect)
        } else {
            
         
            ctx.draw(image, in: rect.focus(image.backingSize))
        }
    })!
}

private func generateSecretThumbSmall(_ image: CGImage) -> CGImage {
    return generateImage(NSMakeSize(floor(image.size.width * 0.7), floor(image.size.height * 0.7)), contextGenerator: { size, ctx in
        let rect = NSMakeRect(0, 0, size.width, size.height)
        ctx.clear(rect)
        ctx.clip(to: rect, mask: image)
        ctx.setBlendMode(.difference)
        ctx.setFillColor(.white)
        ctx.fill(rect)
        ctx.draw(image, in: rect)
    }, scale: 1.0)!
}

private func generateSecretThumb(_ image: CGImage) -> CGImage {
    return generateImage(image.size, contextGenerator: { size, ctx in
        let rect = NSMakeRect(0, 0, size.width, size.height)
        ctx.clear(rect)
        ctx.clip(to: rect, mask: image)
        ctx.setBlendMode(.difference)
        ctx.setFillColor(.white)
        ctx.fill(rect)
        ctx.draw(image, in: rect)
    }, scale: 1.0)!
}

private func generateLoginQrEmptyCap() -> CGImage {
    return generateImage(NSMakeSize(60, 60), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
    })!
}


private func generateUnslectedCap(_ color: NSColor) -> CGImage {
    return generateImage(NSMakeSize(22, 22), contextGenerator: { size, ctx in
        let rect = CGRect(origin: CGPoint(), size: size)
        ctx.clear(rect)
        
        ctx.setStrokeColor(color.withAlphaComponent(0.7).cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: NSMakeRect(1, 1, size.width - 2, size.height - 2))
    })!
}

private func generatePollSquareUnselected(_ color: NSColor) -> CGImage {
    return generateImage(NSMakeSize(19, 19), contextGenerator: { size, ctx in
        let rect = CGRect(origin: CGPoint(), size: size)
        ctx.clear(rect)
        drawPollSquareUnselected(ctx, rect: rect, borderColor: color.withAlphaComponent(0.35))
    })!
}

private func generatePollSquareIcon(_ image: NSImage, backgound: NSColor) -> CGImage {
    return generateImage(NSMakeSize(19, 19), contextGenerator: { size, ctx in
        let rect = NSMakeRect(0, 0, size.width, size.height)
        ctx.clear(rect)
        drawPollSquareSelected(ctx, rect: rect, image: image, backgroundColor: backgound)
    })!
}

private func generatePollAddOption(_ color: NSColor, background: NSColor) -> CGImage {
    let image = TelegramThemeHooks.shared.image(.iconPollAddOption).precomposed(color)
    return generateImage(image.backingSize, contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        
        ctx.setFillColor(background.cgColor)
        ctx.fillEllipse(in: NSMakeRect(0, 0, size.width, size.height))
        
        ctx.draw(image, in: CGRect(origin: CGPoint(), size: size))
    })!
}

public func generateThemePreview(for palette: ColorPalette, wallpaper: Wallpaper, backgroundMode: TableBackgroundMode) -> CGImage {
    return generateImage(NSMakeSize(320, 320), rotatedContext: { size, ctx in
        let rect = NSMakeRect(0, 0, size.width, size.height)
        ctx.clear(rect)
        
        ctx.setFillColor(palette.chatBackground.cgColor)
        ctx.fill(rect)
        
        #if !SHARE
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
        #endif
        
        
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

func generateLockPremium(_ palette: ColorPalette) -> CGImage {
    let image = TelegramThemeHooks.shared.image(.iconPremiumLock).precomposed(palette.accent)
    return generateImage(image.backingSize, contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        

        
        ctx.clip(to: size.bounds, mask: image)

        let gradient = CGGradient.evenlySpaced([NSColor(hexString: "#ffffff")!, NSColor(hexString: "#ffffff")!], colorSpace: deviceColorSpace)!
        
        ctx.drawLinearGradient(gradient, start: CGPoint(x: size.width, y: 0), end: CGPoint(x: 0.0, y: size.height), options: CGGradientDrawingOptions())
    })!
}



func generateStickerPackPremium() -> CGImage {
    
    let draw: (NSSize, CGContext)->Void = { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))

        let image = TelegramThemeHooks.shared.image(.iconPremiumStickerPack).precomposed()
        ctx.clip(to: size.bounds, mask: image)

        let gradient = CGGradient.evenlySpaced(premiumGradient.compactMap { $0.cgColor }, colorSpace: deviceColorSpace)!
        
        ctx.drawLinearGradient(gradient, start: CGPoint(x: size.width, y: 0), end: CGPoint(x: 0.0, y: size.height), options: CGGradientDrawingOptions())
        
    }
    return generateImage(NSMakeSize(24, 24), contextGenerator: { size, ctx in
        draw(size, ctx)
    })!
}

func generateDialogVerify(background: NSColor, foreground: NSColor, reversed: Bool = false) -> CGImage {
    if reversed {
        return generateImage(NSMakeSize(16, 16), contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: CGPoint(), size: size))

            let image = TelegramThemeHooks.shared.image(.iconVerifyDialog).precomposed(foreground)
            
            ctx.setFillColor(background.cgColor)
            ctx.fillEllipse(in: NSMakeRect(4, 4, size.width - 8, size.height - 8))
            
            ctx.draw(image, in: CGRect(origin: CGPoint(), size: size))
        })!
    } else {
        return generateImage(NSMakeSize(16, 16), rotatedContext: { size, ctx in
            ctx.clear(CGRect(origin: CGPoint(), size: size))

            let image = TelegramThemeHooks.shared.image(.iconVerifyDialog).precomposed(foreground)
            
            ctx.setFillColor(background.cgColor)
            ctx.fillEllipse(in: NSMakeRect(4, 4, size.width - 8, size.height - 8))
            
            ctx.draw(image, in: CGRect(origin: CGPoint(), size: size))
        })!
    }
}


func generateDialogVerifyLeft(background: NSColor, foreground: NSColor, reversed: Bool = false) -> CGImage {
    if reversed {
        return generateImage(NSMakeSize(16, 16), contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: CGPoint(), size: size))

            let image = TelegramThemeHooks.shared.image(.iconVerifiedTelegram).precomposed(foreground)
            
            ctx.setFillColor(background.cgColor)
            ctx.fillEllipse(in: NSMakeRect(4, 4, size.width - 8, size.height - 8))
            
            ctx.draw(image, in: CGRect(origin: CGPoint(), size: size))
        })!
    } else {
        return generateImage(NSMakeSize(16, 16), rotatedContext: { size, ctx in
            ctx.clear(CGRect(origin: CGPoint(), size: size))

            let image = TelegramThemeHooks.shared.image(.iconVerifiedTelegram).precomposed(foreground)
            
            ctx.setFillColor(background.cgColor)
            ctx.fillEllipse(in: NSMakeRect(4, 4, size.width - 8, size.height - 8))
            
            ctx.draw(image, in: CGRect(origin: CGPoint(), size: size))
        })!
    }
}




private func generateHitActiveIcon(activeColor: NSColor, backgroundColor: NSColor) -> CGImage {
    return generateImage(NSMakeSize(12, 12), contextGenerator: { size, ctx in
        ctx.interpolationQuality = .high
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        ctx.round(size, size.width / 2)
        ctx.setFillColor(backgroundColor.cgColor)
        ctx.fillEllipse(in: NSMakeRect(0, 0, size.width, size.height))
        
        ctx.setFillColor(activeColor.cgColor)
        ctx.fillEllipse(in: NSMakeRect(2, 2, 8, 8))
    })!
}


func generateScamIcon(foregroundColor: NSColor, backgroundColor: NSColor, text: String = L.mark.scam, isReversed: Bool = false) -> CGImage {
    let textNode = TextNode.layoutText(.initialize(string: text, color: foregroundColor, font: .medium(9)), nil, 1, .end, NSMakeSize(.greatestFiniteMagnitude, 20), nil, false, .center)
    
    let draw: (CGSize, CGContext) -> Void = { size, ctx in
        ctx.interpolationQuality = .high
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        
        
        let borderPath = CGMutablePath()
        borderPath.addRoundedRect(in: NSMakeRect(1, 1, size.width - 2, size.height - 2), cornerWidth: 2, cornerHeight: 2)
        
        ctx.setStrokeColor(foregroundColor.cgColor)
        ctx.addPath(borderPath)
        ctx.closePath()
        ctx.strokePath()
        
        let textRect = NSMakeRect((size.width - textNode.0.size.width) / 2, (size.height - textNode.0.size.height) / 2 + 1, textNode.0.size.width, textNode.0.size.height)
        textNode.1.draw(textRect, in: ctx, backingScaleFactor: System.backingScale, backgroundColor: backgroundColor)
    }
    if !isReversed {
        return generateImage(NSMakeSize(textNode.0.size.width + 8, 16), contextGenerator: draw)!
    } else {
        return generateImage(NSMakeSize(textNode.0.size.width + 8, 16), rotatedContext: draw)!
    }
}

public func generateScamIconReversed(foregroundColor: NSColor, backgroundColor: NSColor) -> CGImage {
    return generateScamIcon(foregroundColor: foregroundColor, backgroundColor: backgroundColor, isReversed: true)
}

public func generateFakeIconReversed(foregroundColor: NSColor, backgroundColor: NSColor) -> CGImage {
    return generateScamIcon(foregroundColor: foregroundColor, backgroundColor: backgroundColor, text: L.mark.fake, isReversed: true)
}


private func generateUnreadFeaturedStickers(_ icon: CGImage, _ color: NSColor) -> CGImage {
    return generateImage(NSMakeSize(icon.systemSize.width, icon.systemSize.height), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))

        let imageRect = size.bounds
        ctx.draw(icon, in: imageRect)

//        ctx.setFillColor(color.cgColor)
//        ctx.fillEllipse(in: NSMakeRect(size.width - 10, size.height - 10, 6, 6))

    }, scale: System.backingScale)!
}


private func generatePlayerListAlbumPlaceholder(_ icon: CGImage?, background: NSColor, radius: CGFloat) -> CGImage {
    return generateImage(NSMakeSize(40, 40), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        ctx.round(size, radius)
        
        ctx.setFillColor(background.cgColor)
        ctx.fill(NSMakeRect(0, 0, size.width, size.height))
        
        if let icon = icon {
            let imageRect = NSMakeRect(floorToScreenPixels(System.backingScale, (size.width - icon.backingSize.width) / 2), floorToScreenPixels(System.backingScale, (size.height - icon.backingSize.height) / 2), icon.backingSize.width, icon.backingSize.height)
            ctx.draw(icon, in: imageRect)
        }
       
    })!
}

private func generateFolderLinkIcon(palette: ColorPalette, revoked: Bool) -> CGImage {
    return generateImage(NSMakeSize(35, 35), contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        ctx.setFillColor(revoked ? palette.redUI.cgColor : palette.accent.cgColor)
        ctx.fillEllipse(in: size.bounds)
        
        let image = TelegramThemeHooks.shared.image(.iconInviteViaLink).precomposed(palette.underSelectedColor)
        ctx.draw(image, in: size.bounds.focus(NSMakeSize(25, 25)))
    })!
}

private func generateLocationPinIcon(_ background: NSColor, foreground: NSColor) -> CGImage {
    return generateImage(NSMakeSize(40, 40), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        ctx.round(size, size.width / 2)
        
        ctx.setFillColor(background.cgColor)
        ctx.fillEllipse(in: NSMakeRect(0, 0, size.width, size.height))
        
        let icon = TelegramThemeHooks.shared.image(.iconLocationPin).precomposed(foreground)
        let imageRect = NSMakeRect(floorToScreenPixels(System.backingScale, (size.width - icon.backingSize.width) / 2), floorToScreenPixels(System.backingScale, (size.height - icon.backingSize.height) / 2), icon.backingSize.width, icon.backingSize.height)
        ctx.draw(icon, in: imageRect)

    })!
}


private func generateTriangle(_ size: NSSize, color: NSColor) -> CGImage {
    return generateImage(size, contextGenerator: { size, ctx in
        let rect = CGRect(origin: CGPoint(), size: size)
        ctx.clear(rect)
        
        ctx.beginPath()
        ctx.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        ctx.addLine(to: CGPoint(x: (rect.midX), y: rect.minY))
        ctx.closePath()
        
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
    })!
}






private func generateLocationMapPinIcon(_ background: NSColor, foreground: NSColor) -> CGImage {
    return generateImage(NSMakeSize(40, 46), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        
        ctx.setFillColor(background.cgColor)
        ctx.fillEllipse(in: NSMakeRect(0, 6, size.width, size.height - 6))
        
        let icon = TelegramThemeHooks.shared.image(.iconLocationPin).precomposed(foreground)
        let imageRect = NSMakeRect(floorToScreenPixels(System.backingScale, (size.width - icon.backingSize.width) / 2), floorToScreenPixels(System.backingScale, (size.height - icon.backingSize.height) / 2) + 3, icon.backingSize.width, icon.backingSize.height)
        ctx.draw(icon, in: imageRect)
        
        let triangle = generateTriangle(NSMakeSize(12, 10), color: background)
        let triangleRect = NSMakeRect(floorToScreenPixels(System.backingScale, (size.width - triangle.backingSize.width) / 2), 0, triangle.backingSize.width, triangle.backingSize.height)
        
        ctx.draw(triangle, in: triangleRect)

    })!
}

func generateLockerBody(_ color: NSColor, backgroundColor: NSColor) -> CGImage {
    return generateImage(NSMakeSize(12.5, 12.5), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))

        ctx.setFillColor(backgroundColor.cgColor)
        ctx.fillEllipse(in: NSMakeRect(0, 0, size.width, size.height))

        ctx.setFillColor(color.cgColor)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: CGRect(origin: CGPoint(x: 1.0, y: 1.0), size: CGSize(width: size.width - 2.0, height: size.height - 2.0)))
        ctx.fillEllipse(in: NSMakeRect(floorToScreenPixels(System.backingScale, (size.width - 2)/2), floorToScreenPixels(System.backingScale, (size.height - 2)/2), 2, 2))

    })!
}
func generateLockerHead(_ color: NSColor, backgroundColor: NSColor) -> CGImage {
    return generateImage(NSMakeSize(10, 20), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        ctx.round(size, size.width / 2)

        ctx.setFillColor(color.cgColor)
        ctx.fill(NSMakeRect(0, 0, size.width, size.height))

        ctx.setFillColor(backgroundColor.cgColor)
        ctx.fillEllipse(in: CGRect(origin: CGPoint(x: 1.0, y: 1.0), size: CGSize(width: size.width - 2, height: size.width - 2)))
        ctx.fillEllipse(in: CGRect(origin: CGPoint(x: 1.0, y: size.height - size.width + 1), size: CGSize(width: size.width - 2, height: size.width - 2)))
        ctx.fill(NSMakeRect(1.0, 0, size.width - 1, 14))

        ctx.clear(NSMakeRect(0, 0, size.width, 3))

    })!
}

private func generateChatMention(image: NSImage, backgroundColor: NSColor, border: NSColor, foregroundColor: NSColor) -> CGImage {
    return generateImage(NSMakeSize(38, 38), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
       
        let icon = image.precomposed(foregroundColor)
        let imageRect = NSMakeRect(floorToScreenPixels(System.backingScale, (size.width - icon.backingSize.width) / 2), floorToScreenPixels(System.backingScale, (size.height - icon.backingSize.height) / 2), icon.backingSize.width, icon.backingSize.height)
        ctx.draw(icon, in: imageRect)
    })!
}

private func generateChatFailed(backgroundColor: NSColor, border: NSColor, foregroundColor: NSColor) -> CGImage {
    return generateImage(NSMakeSize(38, 38), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        
        let icon = TelegramThemeHooks.shared.image(.iconDialogSendingError).precomposed(foregroundColor)
        let imageRect = NSMakeRect(floorToScreenPixels(System.backingScale, (size.width - icon.backingSize.width) / 2), floorToScreenPixels(System.backingScale, (size.height - icon.backingSize.height) / 2), icon.backingSize.width, icon.backingSize.height)
        ctx.draw(icon, in: imageRect)
    })!
}


private func generateSettingsActiveIcon(_ icon: CGImage, background: NSColor) -> CGImage {
    return generateImage(NSMakeSize(24, 24), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        ctx.setFillColor(background.cgColor)
        ctx.addPath(CGPath(roundedRect: size.bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 5.9, cornerHeight: 5.9, transform: nil))
        ctx.fillPath()
        ctx.draw(icon, in: CGRect(origin: CGPoint(), size: size))
    }, scale: System.backingScale)!
}

private func generatePremiumIcon(_ icon: CGImage) -> CGImage {
    return generateImage(NSMakeSize(24, 24), contextGenerator: { size, ctx in
        ctx.clear(size.bounds)
        ctx.addPath(CGPath(roundedRect: size.bounds, cornerWidth: 6.4, cornerHeight: 6.4, transform: nil))
        ctx.clip()

        let colors = [
            NSColor(rgb: 0x6b93ff).cgColor,
            NSColor(rgb: 0x6b93ff).cgColor,
            NSColor(rgb: 0x8d77ff).cgColor,
            NSColor(rgb: 0xb56eec).cgColor,
            NSColor(rgb: 0xb56eec).cgColor
        ]
        var locations: [CGFloat] = [0.0, 0.15, 0.5, 0.85, 1.0]
        if let gradient = CGGradient(colorsSpace: deviceColorSpace, colors: colors as CFArray, locations: &locations) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size.height), end: CGPoint(x: size.width, y: 0), options: CGGradientDrawingOptions())
        }

        ctx.setBlendMode(.plusLighter)
        ctx.draw(TelegramThemeHooks.shared.image(.iconSettingsTileGradient).precomposed(flipVertical: true), in: size.bounds)
        ctx.setBlendMode(.overlay)
        ctx.draw(TelegramThemeHooks.shared.image(.iconSettingsTileBackdrop).precomposed(flipVertical: true), in: size.bounds)
        ctx.setBlendMode(.normal)

        ctx.saveGState()
        ctx.clip(to: size.bounds, mask: icon)
        ctx.setFillColor(.white)
        ctx.fill(size.bounds)
        ctx.restoreGState()
    })!
}





private func generateTransparentBackground() -> CGImage {
    return generateImage(NSMakeSize(20, 20), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        ctx.setFillColor(NSColor(0xcbcbcb).cgColor)
        ctx.fill(NSMakeRect(0, 0, 10, 10))
        ctx.setFillColor(NSColor(0xfdfdfd).cgColor)
        ctx.fill(NSMakeRect(10, 0, 10, 10))
        
        ctx.setFillColor(NSColor(0xfdfdfd).cgColor)
        ctx.fill(NSMakeRect(0, 10, 10, 10))
        ctx.setFillColor(NSColor(0xcbcbcb).cgColor)
        ctx.fill(NSMakeRect(10, 10, 10, 10))

    })!
}

private func generateIVAudioPlay(color: NSColor) -> CGImage {
    return generateImage(NSMakeSize(40, 40), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(3)
        ctx.strokeEllipse(in: NSMakeRect(2, 2, size.width - 4, size.height - 4))
        let icon = TelegramThemeHooks.shared.image(.iconChatMusicPlay).precomposed(color)
        
        ctx.draw(icon, in: NSMakeRect(floorToScreenPixels(System.backingScale, (size.width - icon.backingSize.width) / 2), floorToScreenPixels(System.backingScale, (size.height - icon.backingSize.height) / 2), icon.backingSize.width, icon.backingSize.height))
        
    })!
}

private func generateIVAudioPause(color: NSColor) -> CGImage {
    return generateImage(NSMakeSize(40, 40), contextGenerator: { size, ctx in
        ctx.clear(CGRect(origin: CGPoint(), size: size))
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(3)
        ctx.strokeEllipse(in: NSMakeRect(2, 2, size.width - 4, size.height - 4))
        let icon = TelegramThemeHooks.shared.image(.iconChatMusicPause).precomposed(color)
        ctx.draw(icon, in: NSMakeRect(floorToScreenPixels(System.backingScale, (size.width - icon.backingSize.width) / 2), floorToScreenPixels(System.backingScale, (size.height - icon.backingSize.height) / 2), icon.backingSize.width, icon.backingSize.height))
    })!
}

private func generateBadgeMention(image: NSImage, backgroundColor: NSColor, foregroundColor: NSColor) -> CGImage {
    
    return image.precomposed(backgroundColor)
    

}








private func deleteItemIcon(_ color: NSColor, _ foreground: NSColor) -> CGImage {
    return generateImage(NSMakeSize(24,24), contextGenerator: { (size, ctx) in
        ctx.clear(NSMakeRect(0,0,size.width,size.height))
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: NSMakeRect(0,0,size.width,size.height))
        ctx.setFillColor(foreground.cgColor)
        ctx.fill(NSMakeRect(6,11,12,2))
    })!
}


private func downloadFilePauseIcon(_ color: NSColor) -> CGImage {
    return generateImage(CGSize(width: 11.0, height: 11.0), contextGenerator: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 2.0, y: 0.0, width: 2.0, height: 11.0 - 1.0))
        context.fill(CGRect(x: 2.0 + 2.0 + 2.0, y: 0.0, width: 2.0, height: 11.0 - 1.0))
    })!
}


public func generateSendingFrame(_ color: NSColor) -> CGImage {
    return generateImage(NSMakeSize(12, 12), contextGenerator: {(size,ctx) in
        ctx.clear(NSMakeRect(0, 0, size.width, size.height))
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(1.0)
        ctx.strokeEllipse(in: NSMakeRect(1.0, 1.0,size.width - 2,size.height - 2))
    })!
}
public func generateClockMinImage(_ color: NSColor) -> CGImage {
    return generateImage(CGSize(width: 10, height: 10), contextGenerator: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        context.setFillColor(color.cgColor)
        let strokeWidth: CGFloat = 1
        context.fill(CGRect(x: (10 - strokeWidth) / 2.0, y: (10 - strokeWidth) / 2.0, width: 10 / 2.0 - strokeWidth, height: strokeWidth))
    })!
}


private func  generateChatScrolldownImage(backgroundColor: NSColor, borderColor: NSColor, arrowColor: NSColor, reversed: Bool = false) -> CGImage {
    let generator:(NSSize, CGContext)->Void = { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        
        context.setStrokeColor(arrowColor.cgColor)
        context.setLineWidth(1.0)
        let position = CGPoint(x: 9.0 - 0.5, y: 23.0)
        context.move(to: CGPoint(x: position.x + 1.0, y: position.y - 1.0))
        context.addLine(to: CGPoint(x: position.x + 10.0, y: position.y - 10.0))
        context.addLine(to: CGPoint(x: position.x + 19.0, y: position.y - 1.0))
        context.strokePath()
    }
    if !reversed {
        return generateImage(CGSize(width: 38.0, height: 38.0), contextGenerator: generator)!
    } else {
        return generateImage(CGSize(width: 38.0, height: 38.0), rotatedContext: generator)!
    }
}






/*

 */





public func generateIcons(from palette: ColorPalette, bubbled: Bool) -> TelegramIconsTheme {
    let monochrome = palette.parent.isMonochrome
    let selectedRowBadgeBackground = palette.hasSubtleListSelection ? palette.badge : palette.underSelectedColor
    let selectedRowBadgeForeground = palette.hasSubtleListSelection ? palette.background : palette.accentSelect
    let selectedRowVerifiedStar = palette.hasSubtleListSelection ? palette.listSelectionText : palette.underSelectedColor
    let selectedRowVerifiedCheck = palette.hasSubtleListSelection ? palette.onFillColor(palette.listSelectionText) : palette.accentIcon
    func settingsIcon(_ image: TelegramThemeImage) -> CGImage {
        let icon = generateSettingsIcon(TelegramThemeHooks.shared.image(image).precomposed(flipVertical: true))
        return monochrome ? monochromeIcon(icon) : icon
    }

    return TelegramIconsTheme(dialogMuteImage: { TelegramThemeHooks.shared.image(.iconDialogMute).precomposed(palette.grayIcon) },
                              dialogMuteImageSelected: { TelegramThemeHooks.shared.image(.iconDialogMute).precomposed(palette.listSelectionText) },
                              outgoingMessageImage: { TelegramThemeHooks.shared.image(.iconMessageCheckMark1).precomposed(palette.accentIcon, flipVertical:true) },
                                               readMessageImage: { TelegramThemeHooks.shared.image(.iconMessageCheckmark2).precomposed(palette.accentIcon, flipVertical:true) },
                                               outgoingMessageImageSelected: { TelegramThemeHooks.shared.image(.iconMessageCheckMark1).precomposed(palette.listSelectionText, flipVertical:true) },
                                               readMessageImageSelected: { TelegramThemeHooks.shared.image(.iconMessageCheckmark2).precomposed(palette.listSelectionText, flipVertical:true) },
                                               sendingImage: { TelegramThemeHooks.shared.image(.iconChatStateSending).precomposed(palette.grayIcon, flipVertical:true) },
                                               sendingImageSelected: { TelegramThemeHooks.shared.image(.iconChatStateSending).precomposed(palette.listSelectionText, flipVertical:true) },
                                               secretImage: { TelegramThemeHooks.shared.image(.iconSecretChatLock).precomposed(palette.accent, flipVertical:true) },
                                               secretImageSelected:{  TelegramThemeHooks.shared.image(.iconSecretChatLock).precomposed(palette.listSelectionText, flipVertical:true) },
                                               pinnedImage: { TelegramThemeHooks.shared.image(.iconChatListPinned).precomposed(palette.grayIcon, flipVertical:true) },
                                               pinnedImageSelected: { TelegramThemeHooks.shared.image(.iconChatListPinned).precomposed(palette.listSelectionText, flipVertical:true) },
                                               errorImage: { TelegramThemeHooks.shared.image(.iconMessageSentFailed).precomposed(flipVertical: true) },
                                               errorImageSelected: { TelegramThemeHooks.shared.image(.iconDialogSendingError).precomposed(flipVertical: true) },
                                               chatSearch: { TelegramThemeHooks.shared.image(.iconSearchChatMessages).precomposed(palette.text) },
                                               chatActions: { TelegramThemeHooks.shared.image(.iconChatActionsActive).precomposed(palette.text) },
                                               chatToggleSelected:  { generateChatGroupToggleSelected(foregroundColor: palette.accentIcon, backgroundColor: palette.underSelectedColor) },
                                               chatToggleUnselected:  { generateChatGroupToggleUnselected(foregroundColor: palette.grayIcon.withAlphaComponent(0.6), backgroundColor: NSColor.black.withAlphaComponent(0.01)) },
                                               chatMusicPlay:  { TelegramThemeHooks.shared.image(.iconChatMusicPlay).precomposed(palette.fileActivityForeground) },
                                               chatMusicPlayBubble_incoming:  { TelegramThemeHooks.shared.image(.iconChatMusicPlay).precomposed(palette.fileActivityForegroundBubble_incoming) },
                                               chatMusicPlayBubble_outgoing:  { TelegramThemeHooks.shared.image(.iconChatMusicPlay).precomposed(palette.fileActivityForegroundBubble_outgoing) },
                                               chatMusicPause:  { TelegramThemeHooks.shared.image(.iconChatMusicPause).precomposed(palette.fileActivityForeground) },
                                               chatMusicPauseBubble_incoming:  { TelegramThemeHooks.shared.image(.iconChatMusicPause).precomposed(palette.fileActivityForegroundBubble_incoming) },
                                               chatMusicPauseBubble_outgoing:  { TelegramThemeHooks.shared.image(.iconChatMusicPause).precomposed(palette.fileActivityForegroundBubble_outgoing) },
                                               chatGradientBubble_incoming: { generateGradientBubble([palette.bubbleBackground_incoming]) },
                                               chatGradientBubble_outgoing: { generateGradientBubble(palette.bubbleBackground_outgoing) },
                                               composeNewChat: { TelegramThemeHooks.shared.image(.iconNewMessage).precomposed(palette.accentIcon) },
                                               contactsNewContact: { TelegramThemeHooks.shared.image(.iconNewContact).precomposed(palette.accentIcon) },
                                               chatReadMarkInBubble1_outgoing: { TelegramThemeHooks.shared.image(.iconMessageCheckMark1).precomposed(palette.accentIconBubble_outgoing) },
                                               chatReadMarkInBubble2_outgoing: { TelegramThemeHooks.shared.image(.iconMessageCheckmark2).precomposed(palette.accentIconBubble_outgoing) },
                                               chatReadMarkOutBubble1: { TelegramThemeHooks.shared.image(.iconMessageCheckMark1).precomposed(palette.accentIcon) },
                                               chatReadMarkOutBubble2: { TelegramThemeHooks.shared.image(.iconMessageCheckmark2).precomposed(palette.accentIcon) },
                                               chatReadMarkOverlayBubble1: { TelegramThemeHooks.shared.image(.iconMessageCheckMark1).precomposed(.white) },
                                               chatReadMarkOverlayBubble2: { TelegramThemeHooks.shared.image(.iconMessageCheckmark2).precomposed(.white) },
                                               sentFailed: { generateImage(NSMakeSize(13, 13), contextGenerator: { size, ctx in
                                                    ctx.clear(NSMakeRect(0, 0, size.width, size.height))
                                                    ctx.draw(TelegramThemeHooks.shared.image(.iconMessageSentFailed).precomposed(), in: NSMakeRect(0, 0, size.width, size.height))
                                               })! },
                                               chatChannelViewsInBubble_incoming: { TelegramThemeHooks.shared.image(.iconChannelViews).precomposed(palette.grayIconBubble_incoming) },
                                               chatChannelViewsInBubble_outgoing: { TelegramThemeHooks.shared.image(.iconChannelViews).precomposed(palette.grayIconBubble_outgoing) },
                                               chatChannelViewsOutBubble: { TelegramThemeHooks.shared.image(.iconChannelViews).precomposed(palette.grayIcon) },
                                               chatChannelViewsOverlayBubble: { TelegramThemeHooks.shared.image(.iconChannelViews).precomposed(.white) },
                                               chatPaidMessageInBubble_incoming: { TelegramThemeHooks.shared.image(.iconPaidMessageStatus).precomposed(palette.grayIconBubble_incoming) },
                                               chatPaidMessageInBubble_outgoing: { TelegramThemeHooks.shared.image(.iconPaidMessageStatus).precomposed(palette.grayIconBubble_outgoing) },
                                               chatDiceStakeInBubble_incoming: { TelegramThemeHooks.shared.image(.iconTonCurrency).precomposed(palette.grayIconBubble_incoming, zoom: 0.8) },
                                               chatDiceStakeInBubble_outgoing: { TelegramThemeHooks.shared.image(.iconTonCurrency).precomposed(palette.grayIconBubble_outgoing, zoom: 0.8) },
                                               chatDiceStakeOutBubble: { TelegramThemeHooks.shared.image(.iconTonCurrency).precomposed(palette.grayIcon, zoom: 0.8) },
                                                chatDiceStakeOverlayBubble: { TelegramThemeHooks.shared.image(.iconTonCurrency).precomposed(.white, zoom: 0.8) },
                                               chatNavigationBack: { TelegramThemeHooks.shared.image(.iconChatNavigationBack).precomposed(palette.accentIcon) },
                                               peerInfoAddMember: { TelegramThemeHooks.shared.image(.iconNewContact).precomposed(palette.accentIcon, flipVertical: true) },
                                               chatSearchUp: { TelegramThemeHooks.shared.image(.iconSearchArrow).precomposed(palette.accentIcon) },
                                               chatSearchUpDisabled: { TelegramThemeHooks.shared.image(.iconSearchArrow).precomposed(palette.grayIcon) },
                                               chatSearchDown: { TelegramThemeHooks.shared.image(.iconSearchArrow).precomposed(palette.accentIcon, flipVertical:true) },
                                               chatScrollUp: { generateChatScrolldownImage(backgroundColor: palette.background, borderColor: palette.chatBackground == palette.background && palette.isDark ? palette.grayIcon : .clear, arrowColor: palette.text) },
                                               chatScrollUpActive: { generateChatScrolldownImage(backgroundColor: palette.background, borderColor: palette.chatBackground == palette.background && palette.isDark ? palette.accentIcon : .clear, arrowColor: palette.text) },
                                               chatScrollDown: { generateChatScrolldownImage(backgroundColor: palette.background, borderColor: palette.chatBackground == palette.background && palette.isDark ? palette.grayIcon : .clear, arrowColor: palette.text, reversed: true) },
                                               chatScrollDownActive: { generateChatScrolldownImage(backgroundColor: palette.background, borderColor: palette.chatBackground == palette.background && palette.isDark ? palette.accentIcon : .clear, arrowColor: palette.text, reversed: true) },
                                               chatSendMessage: { TelegramThemeHooks.shared.image(.iconSendMessage).precomposed(palette.accentIcon) },
                                               chatEntertainment: { TelegramThemeHooks.shared.image(.iconEntertainments).precomposed(palette.darkGrayText) },
                                               chatInlineDismiss: { TelegramThemeHooks.shared.image(.iconInlineResultCancel).precomposed(palette.darkGrayText) },
                                               chatActiveReplyMarkup: { TelegramThemeHooks.shared.image(.iconReplyMarkupButton).precomposed(palette.accentIcon) },
                                               chatDisabledReplyMarkup: { TelegramThemeHooks.shared.image(.iconReplyMarkupButton).precomposed(palette.darkGrayText) },
                                               chatSecretTimer: { TelegramThemeHooks.shared.image(.iconSecretTimer).precomposed(palette.darkGrayText) },
                                               chatDeleteMessagesActive: { TelegramThemeHooks.shared.image(.iconMessageActionPanelDelete).precomposed(palette.redUI) },
                                               generalNext: { TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(palette.grayIcon.withAlphaComponent(0.5)) },
                                               generalSelect: { TelegramThemeHooks.shared.image(.iconUsernameAvailability).precomposed(palette.accentIcon) },
                                               chatVoiceRecording: { TelegramThemeHooks.shared.image(.iconRecordingVoice).precomposed(palette.accentIcon) },
                                               chatVideoRecording: { TelegramThemeHooks.shared.image(.iconRecordVideoMessage).precomposed(palette.accentIcon) },
                                               chatRecord: { TelegramThemeHooks.shared.image(.iconRecordVoice).precomposed(palette.grayIcon) },
                                               deleteItem: { deleteItemIcon(palette.redUI, .white) },
                                               deleteItemDisabled: { deleteItemIcon(palette.grayText, monochrome ? palette.background : .white) },
                                               chatAttachCamera: { TelegramThemeHooks.shared.image(.iconAttachCamera).precomposed(palette.accentIcon) },
                                               chatAttachLocation: { TelegramThemeHooks.shared.image(.iconAttachLocation).precomposed(palette.accentIcon) },
                                               mediaEmptyShared: { TelegramThemeHooks.shared.image(.iconEmptySharedMedia).precomposed(palette.grayIcon) },
                                               mediaEmptyFiles: { TelegramThemeHooks.shared.image(.iconEmptySharedFiles).precomposed() },
                                               mediaEmptyMusic: { TelegramThemeHooks.shared.image(.iconEmptySharedMusic).precomposed(palette.grayIcon) },
                                               mediaEmptyLinks: { TelegramThemeHooks.shared.image(.iconEmptySharedLinks).precomposed(palette.grayIcon) },
                                               stickersAddFeatured: { TelegramThemeHooks.shared.image(.iconGroupInfoAddMember).precomposed(palette.accentIcon) },
                                               stickersAddedFeatured: { TelegramThemeHooks.shared.image(.iconUsernameAvailability).precomposed(palette.grayIcon) },
                                               stickersRemove: { TelegramThemeHooks.shared.image(.iconInlineResultCancel).precomposed(palette.grayIcon) },
                                               peerMediaDownloadFileStart: { TelegramThemeHooks.shared.image(.iconMediaDownload).precomposed(palette.accentIcon) },
                                               peerMediaDownloadFilePause: { downloadFilePauseIcon(palette.accentIcon) },
                                               emojiRecentTab: { TelegramThemeHooks.shared.image(.iconEmojiTabRecent).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               emojiSmileTab: { TelegramThemeHooks.shared.image(.iconEmojiTabSmiles).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               emojiNatureTab: { TelegramThemeHooks.shared.image(.iconEmojiTabNature).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               emojiFoodTab: { TelegramThemeHooks.shared.image(.iconEmojiTabFood).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               emojiSportTab: { TelegramThemeHooks.shared.image(.iconEmojiTabSports).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               emojiCarTab: { TelegramThemeHooks.shared.image(.iconEmojiTabCar).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               emojiObjectsTab: { TelegramThemeHooks.shared.image(.iconEmojiTabObjects).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               emojiSymbolsTab: { TelegramThemeHooks.shared.image(.iconEmojiTabSymbols).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               emojiFlagsTab: { TelegramThemeHooks.shared.image(.iconEmojiTabFlag).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               emojiRecentTabActive: { TelegramThemeHooks.shared.image(.iconEmojiTabRecent).precomposed(palette.grayIcon.darker()) },
                                               emojiSmileTabActive: { TelegramThemeHooks.shared.image(.iconEmojiTabSmiles).precomposed(palette.grayIcon.darker()) },
                                               emojiNatureTabActive: { TelegramThemeHooks.shared.image(.iconEmojiTabNature).precomposed(palette.grayIcon.darker()) },
                                               emojiFoodTabActive: { TelegramThemeHooks.shared.image(.iconEmojiTabFood).precomposed(palette.grayIcon.darker()) },
                                               emojiSportTabActive: { TelegramThemeHooks.shared.image(.iconEmojiTabSports).precomposed(palette.grayIcon.darker()) },
                                               emojiCarTabActive: { TelegramThemeHooks.shared.image(.iconEmojiTabCar).precomposed(palette.grayIcon.darker()) },
                                               emojiObjectsTabActive: { TelegramThemeHooks.shared.image(.iconEmojiTabObjects).precomposed(palette.grayIcon.darker()) },
                                               emojiSymbolsTabActive: { TelegramThemeHooks.shared.image(.iconEmojiTabSymbols).precomposed(palette.grayIcon.darker()) },
                                               emojiFlagsTabActive: { TelegramThemeHooks.shared.image(.iconEmojiTabFlag).precomposed(palette.grayIcon.darker()) },
                                               chatSendingInFrame_incoming: { generateSendingFrame(palette.grayIconBubble_incoming) },
                                               chatSendingInHour_incoming: { generateClockMinImage(palette.grayIconBubble_incoming) },
                                               chatSendingInMin_incoming: { generateClockMinImage(palette.grayIconBubble_incoming) },
                                               chatSendingInFrame_outgoing: { generateSendingFrame(palette.grayIconBubble_outgoing) },
                                               chatSendingInHour_outgoing: { generateClockMinImage(palette.grayIconBubble_outgoing) },
                                               chatSendingInMin_outgoing: { generateClockMinImage(palette.grayIconBubble_outgoing) },
                                               chatSendingOutFrame: { generateSendingFrame(palette.grayIcon) },
                                               chatSendingOutHour: { generateClockMinImage(palette.grayIcon) },
                                               chatSendingOutMin: { generateClockMinImage(palette.grayIcon) },
                                               chatSendingOverlayFrame: { generateSendingFrame(.white) },
                                               chatSendingOverlayHour: { generateClockMinImage(.white) },
                                               chatSendingOverlayMin: { generateClockMinImage(.white) },
                                               chatActionUrl: { TelegramThemeHooks.shared.image(.iconInlineBotUrl).precomposed(palette.text) },
                                               callInlineDecline: { TelegramThemeHooks.shared.image(.iconCallDeclineInline).precomposed(.white) },
                                               callInlineMuted: { TelegramThemeHooks.shared.image(.iconCallMuteInline).precomposed(.white) },
                                               callInlineUnmuted: { TelegramThemeHooks.shared.image(.iconCallUnmutedInline).precomposed(.white) },
                                               channelIntro: { TelegramThemeHooks.shared.image(.iconChannelIntro).precomposed() },
                                               chatFileThumb: { TelegramThemeHooks.shared.image(.iconMessageFile).precomposed(flipVertical:true) },
                                               chatFileThumbBubble_incoming: { TelegramThemeHooks.shared.image(.iconMessageFile).precomposed(palette.fileActivityForegroundBubble_incoming,  flipVertical:true) },
                                               chatFileThumbBubble_outgoing: { TelegramThemeHooks.shared.image(.iconMessageFile).precomposed(palette.fileActivityForegroundBubble_outgoing, flipVertical:true) },
                                               chatSecretThumb: { generateSecretThumb(TelegramThemeHooks.shared.image(.iconSecretAutoremoveMedia).precomposed(.black, flipVertical:true)) },
                                               chatSecretThumbSmall: { generateSecretThumbSmall(TelegramThemeHooks.shared.image(.iconSecretAutoremoveMedia).precomposed(.black, flipVertical:true)) },
                                               chatMapPin: { TelegramThemeHooks.shared.image(.iconMapPinned).precomposed() },
                                               emptySearch: { TelegramThemeHooks.shared.image(.iconEmptySearchResults).precomposed(palette.grayIcon) },
                                               calendarBack: { TelegramThemeHooks.shared.image(.iconNavigationBack).precomposed(palette.accentIcon) },
                                               calendarNext: { TelegramThemeHooks.shared.image(.iconNavigationBack).precomposed(palette.accentIcon, flipHorizontal: true) },
                                               calendarBackDisabled: { TelegramThemeHooks.shared.image(.iconNavigationBack).precomposed(palette.grayIcon) },
                                               calendarNextDisabled: { TelegramThemeHooks.shared.image(.iconNavigationBack).precomposed(palette.grayIcon, flipHorizontal: true) },
                                               newChatCamera: { TelegramThemeHooks.shared.image(.iconAttachCamera).precomposed(palette.grayIcon) },
                                               callOutgoing: { TelegramThemeHooks.shared.image(.iconCallOutgoing).precomposed(palette.grayIcon, flipVertical: true) },
                                               recentDismiss: { TelegramThemeHooks.shared.image(.iconSearchRemoveRecent).precomposed(palette.grayIcon) },
                                               chatSearchCancel: { TelegramThemeHooks.shared.image(.iconChatSearchCancel).precomposed(palette.accentIcon) },
                                               callSettings: { TelegramThemeHooks.shared.image(.iconCallDeviceSettings).precomposed(palette.accentIcon) },
                                               chatActionInfo: { TelegramThemeHooks.shared.image(.iconChatActionInfo).precomposed(palette.accentIcon) },
                                               dismissPinned: { TelegramThemeHooks.shared.image(.iconChatSearchCancel).precomposed(palette.accentIcon) },
                                               chatActionsActive: { generateChatAction(TelegramThemeHooks.shared.image(.iconChatActionsActive).precomposed(palette.accentIcon), background: palette.grayIcon.withAlphaComponent(0.1)) },
                                               chatEntertainmentSticker: { TelegramThemeHooks.shared.image(.iconChatEntertainmentSticker).precomposed(palette.darkGrayText) },
                                               chatEmpty: { TelegramThemeHooks.shared.image(.iconEmptyChat).precomposed(palette.grayForeground) },
                                               stickerPackDelete: { TelegramThemeHooks.shared.image(.iconMessageActionPanelDelete).precomposed(palette.accentIcon) },
                                               modalShare: { TelegramThemeHooks.shared.image(.iconShareStickerPack).precomposed(palette.accentIcon) },
                                               modalClose: { TelegramThemeHooks.shared.image(.iconChatSearchCancel).precomposed(palette.accentIcon) },
                                               glass_close: { TelegramThemeHooks.shared.image(.iconPipClose).precomposed(palette.text) },
                                               chatListMention: { generateBadgeMention(image: TelegramThemeHooks.shared.image(.iconChatListMention), backgroundColor: palette.badge, foregroundColor: palette.background) },
                                              chatListMentionActive: { generateBadgeMention(image: TelegramThemeHooks.shared.image(.iconChatListMention), backgroundColor: selectedRowBadgeBackground, foregroundColor: selectedRowBadgeForeground) },
                                               chatListMentionArchived: { generateBadgeMention(image: TelegramThemeHooks.shared.image(.iconChatListMention), backgroundColor: palette.badgeMuted, foregroundColor: palette.background) },
                                               chatListMentionArchivedActive: { generateBadgeMention(image: TelegramThemeHooks.shared.image(.iconChatListMention), backgroundColor: selectedRowBadgeBackground, foregroundColor: selectedRowBadgeForeground) },
                                               chatListPollBadge: { generateBadgeMention(image: TelegramThemeHooks.shared.image(.iconChatListPollBadge), backgroundColor: palette.badge, foregroundColor: palette.background) },
                                               chatListPollBadgeActive: { generateBadgeMention(image: TelegramThemeHooks.shared.image(.iconChatListPollBadge), backgroundColor: selectedRowBadgeBackground, foregroundColor: selectedRowBadgeForeground) },
                                               chatListPollBadgeArchived: { generateBadgeMention(image: TelegramThemeHooks.shared.image(.iconChatListPollBadge), backgroundColor: palette.badgeMuted, foregroundColor: palette.background) },
                                               chatListPollBadgeArchivedActive: { generateBadgeMention(image: TelegramThemeHooks.shared.image(.iconChatListPollBadge), backgroundColor: selectedRowBadgeBackground, foregroundColor: selectedRowBadgeForeground) },
                                               chatMention: { generateChatMention(image: TelegramThemeHooks.shared.image(.iconChatMention), backgroundColor: palette.background, border: palette.grayIcon, foregroundColor: palette.text) },
                                               chatMentionActive: { generateChatMention(image: TelegramThemeHooks.shared.image(.iconChatMention), backgroundColor: palette.background, border: palette.accentIcon, foregroundColor: palette.text) },
                                               chatInstantView: { TelegramThemeHooks.shared.image(.iconChatIV).precomposed(palette.webPreviewActivity) },
                                               chatInstantViewBubble_incoming: { TelegramThemeHooks.shared.image(.iconChatIV).precomposed(palette.webPreviewActivityBubble_incoming) },
                                               chatInstantViewBubble_outgoing: { TelegramThemeHooks.shared.image(.iconChatIV).precomposed(palette.webPreviewActivityBubble_outgoing) },
                                               instantViewShare: { TelegramThemeHooks.shared.image(.iconShareStickerPack).precomposed(palette.accentIcon) },
                                               instantViewActions: { TelegramThemeHooks.shared.image(.iconChatActions).precomposed(palette.accentIcon) },
                                               instantViewActionsActive: { TelegramThemeHooks.shared.image(.iconChatActionsActive).precomposed(palette.accentIcon) },
                                               instantViewSafari: { TelegramThemeHooks.shared.image(.iconInstantViewSafari).precomposed(palette.accentIcon) },
                                               instantViewBack: { TelegramThemeHooks.shared.image(.iconInstantViewBack).precomposed(palette.accentIcon) },
                                               groupStickerNotFound: { TelegramThemeHooks.shared.image(.iconGroupStickerNotFound).precomposed(palette.grayIcon) },
                                               settingsAskQuestion: { settingsIcon(.iconSettingsAskQuestion) },
                                               settingsFaq: { settingsIcon(.iconSettingsFaq) },
                                               settingsStories: { settingsIcon(.iconSettingsStories) },
                                                settingsGeneral: { settingsIcon(.iconSettingsGeneral) },
                                               settingsLanguage: { settingsIcon(.iconSettingsLanguage) },
                                               settingsNotifications: { settingsIcon(.iconSettingsNotifications) },
                                               settingsSecurity: { settingsIcon(.iconSettingsSecurity) },
                                               settingsStickers: { settingsIcon(.iconSettingsStickers) },
                                               settingsStorage: { settingsIcon(.iconSettingsStorage) },
                                               settingsSessions: { settingsIcon(.iconPrivacySettingsActiveSessions) },
                                               settingsProxy: { settingsIcon(.iconSettingsProxy) },
                                               settingsAppearance: { settingsIcon(.iconAppearanceSettings) },
                                               settingsPassport: { settingsIcon(.iconSettingsPassport) },
                                               settingsWallet: { settingsIcon(.iconSettingsWallet) },
                                               settingsUpdate: { settingsIcon(.iconSettingsUpdate) },
                                               settingsFilters: { settingsIcon(.iconSettingsFilters) },
                                               settingsPremium: {
                                                   let icon = generatePremiumIcon(TelegramThemeHooks.shared.image(.iconPremiumSettings).precomposed(flipVertical: true))
                                                   return monochrome ? monochromeIcon(icon) : icon
                                               },
                                               settingsGiftPremium: { settingsIcon(.iconSettingsGiftPremium) },
                                               settingsAskQuestionActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsAskQuestion).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsFaqActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsFaq).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsStoriesActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsStories).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsGeneralActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsGeneral).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsLanguageActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsLanguage).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsNotificationsActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsNotifications).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsSecurityActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsSecurity).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsStickersActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsStickers).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsStorageActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsStorage).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsSessionsActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconPrivacySettingsActiveSessions).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsProxyActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsProxy).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsAppearanceActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconAppearanceSettings).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsPassportActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsPassport).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsWalletActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsWallet).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsUpdateActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsUpdate).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsFiltersActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsFilters).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsProfile: { settingsIcon(.iconSettingsProfile) },
                                               settingsBusiness: { settingsIcon(.iconSettingsBusiness) },
                                               settingsBusinessActive: { generateSettingsActiveIcon(TelegramThemeHooks.shared.image(.iconSettingsBusiness).precomposed(palette.underSelectedColor, flipVertical: true), background: palette.accentSelect) },
                                               settingsStars: { settingsIcon(.iconSettingsStars) },
                                               generalCheck: { TelegramThemeHooks.shared.image(.iconCheck).precomposed(palette.accentIcon) },
                                               settingsLogout: { TelegramThemeHooks.shared.image(.iconSettingsLogout).precomposed(palette.redUI) },
                                               inputChannelMute: { TelegramThemeHooks.shared.image(.iconInputChannelMute).precomposed(palette.darkGrayText) },
                                               inputChannelUnmute: { TelegramThemeHooks.shared.image(.iconInputChannelUnmute).precomposed(palette.darkGrayText) },
                                               previewSenderDeleteFile: { TelegramThemeHooks.shared.image(.iconPreviewSenderDelete).precomposed(palette.accentIcon) },
                                               chatGroupToggleSelected: { generateChatGroupToggleSelected(foregroundColor: palette.accentIcon, backgroundColor: palette.underSelectedColor) },
                                               chatGroupToggleUnselected: { generateChatGroupToggleUnselected(foregroundColor: palette.grayIcon.withAlphaComponent(0.6), backgroundColor: NSColor.black.withAlphaComponent(0.01)) },
                                               successModalProgress: { TelegramThemeHooks.shared.image(.iconProgressWindowCheck).precomposed(palette.grayIcon) },
                                               transparentBackground: { generateTransparentBackground() },
                                               passcodeTouchId: { TelegramThemeHooks.shared.image(.iconTouchId).precomposed(palette.underSelectedColor) },
                                               passcodeLogin: { TelegramThemeHooks.shared.image(.iconPasscodeLogin).precomposed(palette.underSelectedColor) },
                                               twoStepVerificationCreateIntro: { TelegramThemeHooks.shared.image(.iconTwoStepVerificationCreate).precomposed() },
                                               secureIdAuth: { TelegramThemeHooks.shared.image(.iconSecureIdAuth).precomposed(palette.underSelectedColor) },
                                               ivAudioPlay: { generateIVAudioPlay(color: palette.text) },
                                               ivAudioPause: { generateIVAudioPause(color: palette.text) },
                                               proxyEnable: { TelegramThemeHooks.shared.image(.iconProxyEnable).precomposed(palette.accent) },
                                               proxyEnabled: { TelegramThemeHooks.shared.image(.iconProxyEnabled).precomposed(palette.accent) },
                                               proxyState: { TelegramThemeHooks.shared.image(.iconProxyState).precomposed(palette.accent) },
                                               proxyDeleteListItem: { TelegramThemeHooks.shared.image(.iconMessageActionPanelDelete).precomposed(palette.accentIcon) },
                                               proxyInfoListItem: { TelegramThemeHooks.shared.image(.iconDetailedInfo).precomposed(palette.accentIcon) },
                                               proxyConnectedListItem: { TelegramThemeHooks.shared.image(.iconUsernameAvailability).precomposed(palette.accentIcon) },
                                               proxyAddProxy: { TelegramThemeHooks.shared.image(.iconGroupInfoAddMember).precomposed(palette.accentIcon, flipVertical: true) },
                                               proxyNextWaitingListItem: { TelegramThemeHooks.shared.image(.iconUsernameAvailability).precomposed(palette.grayIcon) },
                                               passportPassport: { TelegramThemeHooks.shared.image(.iconPassportPassport).precomposed(palette.accentIcon, flipVertical: true) },
                                               passportIdCardReverse: { TelegramThemeHooks.shared.image(.iconPassportIdCardReverse).precomposed(palette.accentIcon, flipVertical: true) },
                                               passportIdCard: { TelegramThemeHooks.shared.image(.iconPassportIdCard).precomposed(palette.accentIcon, flipVertical: true) },
                                               passportSelfie: { TelegramThemeHooks.shared.image(.iconPassportSelfie).precomposed(palette.accentIcon, flipVertical: true) },
                                               passportDriverLicense: { TelegramThemeHooks.shared.image(.iconPassportDriverLicense).precomposed(palette.accentIcon, flipVertical: true) },
                                               chatOverlayVoiceRecording: { TelegramThemeHooks.shared.image(.iconRecordingVoice).precomposed(palette.underSelectedColor) },
                                               chatOverlayVideoRecording: { TelegramThemeHooks.shared.image(.iconRecordVideoMessage).precomposed(palette.underSelectedColor) },
                                               chatOverlaySendRecording: { TelegramThemeHooks.shared.image(.iconChatOverlayRecordingSend).precomposed(.white) },
                                               chatOverlayLockArrowRecording: { TelegramThemeHooks.shared.image(.iconDropdownArrow).precomposed(palette.accentIcon, flipVertical: true) },
                                               chatOverlayLockerBodyRecording: { generateLockerBody(palette.accentIcon, backgroundColor: palette.background) },
                                               chatOverlayLockerHeadRecording: { generateLockerHead(palette.accentIcon, backgroundColor: palette.background) },
                                               locationPin: { generateLocationPinIcon(palette.accentIcon, foreground: palette.underSelectedColor) },
                                               locationMapPin: { generateLocationMapPinIcon(palette.accentIcon, foreground: palette.underSelectedColor) },
                                               locationMapLocate: { TelegramThemeHooks.shared.image(.iconMapLocate).precomposed(palette.grayIcon) },
                                               locationMapLocated: { TelegramThemeHooks.shared.image(.iconMapLocate).precomposed(palette.accentIcon) },
                                               passportSettings: { TelegramThemeHooks.shared.image(.iconPassportSettings).precomposed(palette.grayIcon) },
                                               passportInfo: { TelegramThemeHooks.shared.image(.iconSettingsBio).precomposed(palette.accentIcon) },
                                               playerMusicPlaceholder: { generatePlayerListAlbumPlaceholder(TelegramThemeHooks.shared.image(.iconMusicPlayerSmallAlbumArtPlaceholder).precomposed(palette.listGrayText), background: palette.listBackground, radius: .cornerRadius) },
                                               chatMusicPlaceholder: { generatePlayerListAlbumPlaceholder(TelegramThemeHooks.shared.image(.iconMusicPlayerSmallAlbumArtPlaceholder).precomposed(palette.fileActivityForeground), background: palette.fileActivityBackground, radius: 20) },
                                               searchSaved: { TelegramThemeHooks.shared.image(.iconSearchSaved).precomposed(.white) },
                                               archivedChats: { TelegramThemeHooks.shared.image(.iconArchiveAvatar).precomposed(.white) },
                                               hintPeerActive: { generateHitActiveIcon(activeColor: palette.accent, backgroundColor: palette.background) },
                                               hintPeerActiveSelected: { generateHitActiveIcon(activeColor: palette.listSelectionText, backgroundColor: palette.listSelectionBackground) },
                                               chatSwiping_delete: { TelegramThemeHooks.shared.image(.iconChatSwipingDelete).precomposed(.white) },
                                               chatSwiping_pin: { TelegramThemeHooks.shared.image(.iconChatSwipingPin).precomposed(.white) },
                                               galleryPrev: { TelegramThemeHooks.shared.image(.iconGalleryPrev).precomposed(.white) },
                                               galleryNext: { TelegramThemeHooks.shared.image(.iconGalleryNext).precomposed(.white) },
                                               galleryMore: { TelegramThemeHooks.shared.image(.iconGalleryMore).precomposed(.white) },
                                               galleryShare: { TelegramThemeHooks.shared.image(.iconGalleryShare).precomposed(.white) },
                                               galleryFastSave: { TelegramThemeHooks.shared.image(.iconGalleryFastSave).precomposed(.white) },
                                               galleryRotate: {TelegramThemeHooks.shared.image(.iconGalleryRotate).precomposed(.white) },
                                               galleryZoomIn: {TelegramThemeHooks.shared.image(.iconGalleryZoomIn).precomposed(.white) },
                                               galleryZoomOut: { TelegramThemeHooks.shared.image(.iconGalleryZoomOut).precomposed(.white) },
                                               videoPlayerPlay: { TelegramThemeHooks.shared.image(.iconVideoPlayerPlay).precomposed(.white) },
                                               videoPlayerPause: { TelegramThemeHooks.shared.image(.iconVideoPlayerPause).precomposed(.white) },
                                               videoPlayerEnterFullScreen: { TelegramThemeHooks.shared.image(.iconVideoPlayerEnterFullScreen).precomposed(.white) },
                                               videoPlayerExitFullScreen: { TelegramThemeHooks.shared.image(.iconVideoPlayerExitFullScreen).precomposed(.white) },
                                               videoPlayerPIPIn: { TelegramThemeHooks.shared.image(.iconVideoPlayerPIPIN).precomposed(.white) },
                                               videoPlayerPIPOut: { TelegramThemeHooks.shared.image(.iconVideoPlayerPIPOUT).precomposed(.white) },
                                               videoPlayerRewind15Forward: { TelegramThemeHooks.shared.image(.iconVideoPlayerRewind15Forward).precomposed(.white) },
                                               videoPlayerRewind15Backward: { TelegramThemeHooks.shared.image(.iconVideoPlayerRewind15Backward).precomposed(.white) },
                                               videoPlayerVolume: { TelegramThemeHooks.shared.image(.iconVideoPlayerVolume).precomposed(.white) },
                                               videoPlayerVolumeOff: { TelegramThemeHooks.shared.image(.iconVideoPlayerVolumeOff).precomposed(.white) },
                                               videoPlayerClose: { TelegramThemeHooks.shared.image(.iconVideoPlayerClose).precomposed(.white) },
                                               streamingVideoDownload: { TelegramThemeHooks.shared.image(.iconStreamingDownload).precomposed(.white) },
                                               videoCompactFetching: { TelegramThemeHooks.shared.image(.iconVideoCompactFetching).precomposed(.white) },
                                               compactStreamingFetchingCancel: { TelegramThemeHooks.shared.image(.iconCompactStreamingFetchingCancel).precomposed(.white) },
                                               pollAddOption: { generatePollAddOption(palette.accentIcon, background: palette.underSelectedColor) },
                                               resort: { TelegramThemeHooks.shared.image(.iconResort).precomposed(palette.grayIcon.withAlphaComponent(0.6)) },
                                               chatPollVoteUnselected: { TelegramThemeHooks.shared.image(.iconSelectionUncheck).precomposed(palette.grayText.withAlphaComponent(0.3)) },
                                               chatPollVoteUnselectedBubble_incoming: { TelegramThemeHooks.shared.image(.iconSelectionUncheck).precomposed(palette.grayTextBubble_incoming.withAlphaComponent(0.3)) },
                                               chatPollVoteUnselectedBubble_outgoing: { TelegramThemeHooks.shared.image(.iconSelectionUncheck).precomposed(palette.grayTextBubble_outgoing.withAlphaComponent(0.3)) },
                                               peerInfoAdmins: { TelegramThemeHooks.shared.image(.iconChatAdmins).precomposed(flipVertical: true) },
                                               peerInfoRecentActions: { TelegramThemeHooks.shared.image(.iconProfileRecentLog).precomposed(flipVertical: true) },
                                               peerInfoPermissions: { TelegramThemeHooks.shared.image(.iconChatPermissions).precomposed(flipVertical: true) },
                                               peerInfoBanned: { TelegramThemeHooks.shared.image(.iconChatBanned).precomposed(flipVertical: true) },
                                               peerInfoMembers: { TelegramThemeHooks.shared.image(.iconChatMembers).precomposed(flipVertical: true) },
                                               peerInfoStarsBalance: { TelegramThemeHooks.shared.image(.iconPeerInfoStarsBalance).precomposed(flipVertical: true) },
                                               peerInfoBalance: { TelegramThemeHooks.shared.image(.iconPeerInfoBalance).precomposed(flipVertical: true) },
                                               peerInfoTonBalance: { TelegramThemeHooks.shared.image(.iconPeerInfoTonBalance).precomposed(flipVertical: true) },
                                               peerInfoBotUsername: { TelegramThemeHooks.shared.image(.iconPeerInfoBotUsername).precomposed(flipVertical: true) },
                                               appUpdate: { TelegramThemeHooks.shared.image(.iconAppUpdate).precomposed() },
                                               logoutOptionAddAccount: { settingsIcon(.iconLogoutOptionAddAccount) },
                                               logoutOptionSetPasscode: { settingsIcon(.iconLogoutOptionSetPasscode) },
                                               logoutOptionClearCache: { settingsIcon(.iconLogoutOptionClearCache) },
                                               logoutOptionChangePhoneNumber: { settingsIcon(.iconLogoutOptionChangePhoneNumber) },
                                               logoutOptionContactSupport: { settingsIcon(.iconLogoutOptionContactSupport) },
                                               disableEmojiPrediction: { TelegramThemeHooks.shared.image(.iconCallWindowClose).precomposed(palette.grayIcon) },
                                               scam: { generateScamIconReversed(foregroundColor: palette.redUI, backgroundColor: .clear) },
                                               scamActive: { generateScamIconReversed(foregroundColor: palette.listSelectionText, backgroundColor: .clear) },
                                               fake: { generateFakeIconReversed(foregroundColor: palette.redUI, backgroundColor: .clear) },
                                               fakeActive: { generateFakeIconReversed(foregroundColor: palette.listSelectionText, backgroundColor: .clear) },
                                               privacySettings_blocked: { settingsIcon(.iconPrivacySettingsBlocked) },
                                               privacySettings_passcode: { settingsIcon(.iconPrivacySettingsPasscode) },
                                               privacySettings_twoStep: { settingsIcon(.iconPrivacySettingsTwoStep) },
                                               privacy_settings_autodelete: { settingsIcon(.iconPrivacySettingsAutoDelete) },
                                               deletedAccount: { TelegramThemeHooks.shared.image(.iconDeletedAccount).precomposed() },
                                               verifyDialog: { generateDialogVerify(background: palette.onFillColor(palette.basicAccent), foreground: palette.basicAccent, reversed: true) },
                                               verifyDialogActive: { generateDialogVerify(background: selectedRowVerifiedCheck, foreground: selectedRowVerifiedStar, reversed: true) },
                                              verify_dialog_left: { generateDialogVerifyLeft(background: palette.onFillColor(palette.basicAccent), foreground: palette.basicAccent, reversed: true) },
                                              verify_dialog_active_left: { generateDialogVerifyLeft(background: selectedRowVerifiedCheck, foreground: selectedRowVerifiedStar, reversed: true) },
                                               chatInputScheduled: { TelegramThemeHooks.shared.image(.iconChatInputScheduled).precomposed(palette.darkGrayText) },
                                               appearanceAddPlatformTheme: {
                                                let image = TelegramThemeHooks.shared.image(.iconAppearanceAddTheme).precomposed(palette.accentIcon)
                                                return generateImage(image.backingSize, contextGenerator: { size, ctx in
                                                    ctx.clear(NSMakeRect(0, 0, size.width, size.height))
                                                    ctx.draw(image, in: NSMakeRect(0, 0, size.width, size.height))
                                                })! },
                                               wallet_qr: { TelegramThemeHooks.shared.image(.iconWalletQR).precomposed(palette.accentIcon) },
                                               wallpaper_color_close: { TelegramThemeHooks.shared.image(.iconGradientClose).precomposed(palette.grayIcon) },
                                               wallpaper_color_add: { TelegramThemeHooks.shared.image(.iconGradientAdd).precomposed(palette.grayIcon) },
                                               wallpaper_color_rotate: { TelegramThemeHooks.shared.image(.iconGradientRotate).precomposed(.white) },
                                               wallpaper_color_play: { TelegramThemeHooks.shared.image(.iconChatMusicPlay).precomposed(.white) },
                                               login_qr_cap: { TelegramThemeHooks.shared.image(.iconLoginQRCap).precomposed(palette.accentIcon) },
                                               login_qr_empty_cap: { generateLoginQrEmptyCap() },
                                               chat_failed_scroller: { generateChatFailed(backgroundColor: palette.background, border: palette.redUI, foregroundColor: palette.redUI) },
                                               chat_failed_scroller_active: { generateChatFailed(backgroundColor: palette.background, border: palette.accentIcon, foregroundColor: palette.text) },
                                               poll_quiz_unselected: { generateUnslectedCap(palette.grayText) },
                                               poll_selected: { generatePollIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.webPreviewActivity) },
                                               poll_selection: { generatePollIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.webPreviewActivity) },
                                               poll_selected_correct: { generatePollIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.greenUI) },
                                               poll_selected_incorrect: { generatePollIcon(TelegramThemeHooks.shared.image(.iconPollSelectedIncorrect), backgound: palette.redUI) },
                                               poll_selected_incoming: { generatePollIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.webPreviewActivityBubble_incoming) },
                                               poll_selection_incoming: { generatePollIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.webPreviewActivityBubble_incoming) },
                                               poll_selected_correct_incoming: { generatePollIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.greenBubble_incoming) },
                                               poll_selected_incorrect_incoming: { generatePollIcon(TelegramThemeHooks.shared.image(.iconPollSelectedIncorrect), backgound: palette.redBubble_incoming) },
                                               poll_selected_outgoing: { generatePollIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.webPreviewActivityBubble_outgoing) },
                                               poll_selection_outgoing: { generatePollIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.webPreviewActivityBubble_outgoing) },
                                               poll_selected_correct_outgoing: { generatePollIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.greenBubble_outgoing) },
                                               poll_selected_incorrect_outgoing: { generatePollIcon(TelegramThemeHooks.shared.image(.iconPollSelectedIncorrect), backgound: palette.redBubble_outgoing) },
                                               poll_square_unselected: { generatePollSquareUnselected(palette.grayText) },
                                               poll_square_unselected_incoming: { generatePollSquareUnselected(palette.grayTextBubble_incoming) },
                                               poll_square_unselected_outgoing: { generatePollSquareUnselected(palette.grayTextBubble_outgoing) },
                                               poll_square_selected: { generatePollSquareIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.webPreviewActivity) },
                                               poll_square_selected_incoming: { generatePollSquareIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.webPreviewActivityBubble_incoming) },
                                               poll_square_selected_outgoing: { generatePollSquareIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.webPreviewActivityBubble_outgoing) },
                                               poll_square_selection: { generatePollSquareIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.webPreviewActivity) },
                                               poll_square_selection_incoming: { generatePollSquareIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.webPreviewActivityBubble_incoming) },
                                               poll_square_selection_outgoing: { generatePollSquareIcon(TelegramThemeHooks.shared.image(.iconPollSelected), backgound: palette.webPreviewActivityBubble_outgoing) },
                                               chat_filter_add: { TelegramThemeHooks.shared.image(.iconFilterAdd).precomposed(palette.accentIcon) },
                                               chat_filter_bots:  { TelegramThemeHooks.shared.image(.iconFilterBots).precomposed(palette.accentIcon) },
                                               chat_filter_channels:  { TelegramThemeHooks.shared.image(.iconFilterChannels).precomposed(palette.accentIcon) },
                                               chat_filter_custom:  { TelegramThemeHooks.shared.image(.iconFilterCustom).precomposed(palette.accentIcon) },
                                               chat_filter_groups:  { TelegramThemeHooks.shared.image(.iconFilterGroups).precomposed(palette.accentIcon) },
                                               chat_filter_muted: { TelegramThemeHooks.shared.image(.iconFilterMuted).precomposed(palette.accentIcon) },
                                               chat_filter_private_chats: { TelegramThemeHooks.shared.image(.iconFilterPrivateChats).precomposed(palette.accentIcon) },
                                               chat_filter_unmuted: { TelegramThemeHooks.shared.image(.iconFilterUnmuted).precomposed(palette.accentIcon) },
                                               chat_filter_unread: { TelegramThemeHooks.shared.image(.iconFilterUnread).precomposed(palette.accentIcon) },
                                               chat_filter_non_contacts: { TelegramThemeHooks.shared.image(.iconFilterNonContacts).precomposed(palette.accentIcon) },
                                               chat_filter_bots_avatar:  { TelegramThemeHooks.shared.image(.iconFilterBots).precomposed(.white) },
                                               chat_filter_channels_avatar:  { TelegramThemeHooks.shared.image(.iconFilterChannels).precomposed(.white) },
                                               chat_filter_muted_avatar: { TelegramThemeHooks.shared.image(.iconFilterMuted).precomposed(.white) },
                                               chat_filter_private_chats_avatar: { TelegramThemeHooks.shared.image(.iconFilterPrivateChats).precomposed(.white) },
                                               chat_filter_read_avatar: { TelegramThemeHooks.shared.image(.iconFilterRead).precomposed(.white) },
                                               chat_filter_large_groups_avatar: { TelegramThemeHooks.shared.image(.iconFilterLargeGroups).precomposed(.white) },
                                               chat_filter_non_contacts_avatar: { TelegramThemeHooks.shared.image(.iconFilterNonContacts).precomposed(.white) },
                                               chat_filter_archive_avatar: { TelegramThemeHooks.shared.image(.iconFilterArchive).precomposed(.white) },
                                               chat_filter_new_chats: { TelegramThemeHooks.shared.image(.iconFilterNewChats).precomposed(.white) },
                                               chat_filter_existing_chats: { TelegramThemeHooks.shared.image(.iconFilterExistingChats).precomposed(.white) },
                                               group_invite_via_link: { TelegramThemeHooks.shared.image(.iconInviteViaLink).precomposed(palette.accentIcon) },
                                               tab_contacts: { TelegramThemeHooks.shared.image(.iconTabContacts).precomposed(palette.grayIcon) },
                                               tab_contacts_active: { TelegramThemeHooks.shared.image(.iconTabContacts).precomposed(palette.accentIcon) },
                                               tab_calls: { TelegramThemeHooks.shared.image(.iconTabRecentCalls).precomposed(palette.grayIcon) },
                                               tab_calls_active: { TelegramThemeHooks.shared.image(.iconTabRecentCalls).precomposed(palette.accentIcon) },
                                               tab_chats: { TelegramThemeHooks.shared.image(.iconTabChatList).precomposed(palette.grayIcon) },
                                               tab_chats_active: { TelegramThemeHooks.shared.image(.iconTabChatList).precomposed(palette.accentIcon) },
                                               tab_settings: { TelegramThemeHooks.shared.image(.iconTabSettings).precomposed(palette.grayIcon) },
                                               tab_settings_active: { TelegramThemeHooks.shared.image(.iconTabSettings).precomposed(palette.accentIcon) },
                                               profile_add_member: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileAddMember).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_call: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileCallNew).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_video_call: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileVideoCall).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_leave: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileLeave).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_message: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileMessage).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_more: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileMore).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_mute: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileMute).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_unmute: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileUnmute).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_search: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileSearch).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_secret_chat: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileSecretChat).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_edit_photo: { TelegramThemeHooks.shared.image(.iconProfileEditPhoto).precomposed(.white)},
                                               profile_block: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileBlock).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_report: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileReport).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_share: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileShare).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_stats: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileStats).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_unblock: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileUnblock).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_translate: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileTranslate).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_join_channel: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileJoinChannel).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_boost: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileBoost).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               profile_archive: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileArchive).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               stats_boost_boost: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconBoostBoost).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               stats_boost_giveaway: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconBoostGift).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               stats_boost_info: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconBoostInfo).precomposed(palette.accentIcon), backgroundColor: palette.accent) },

                                               chat_quiz_explanation: { TelegramThemeHooks.shared.image(.iconQuizExplanation).precomposed(palette.accentIcon) },
                                               chat_quiz_explanation_bubble_incoming: { TelegramThemeHooks.shared.image(.iconQuizExplanation).precomposed(palette.accentIconBubble_incoming) },
                                               chat_quiz_explanation_bubble_outgoing: { TelegramThemeHooks.shared.image(.iconQuizExplanation).precomposed(palette.accentIconBubble_outgoing) },
                                               stickers_add_featured: { TelegramThemeHooks.shared.image(.iconAddFeaturedStickers).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               stickers_add_featured_unread: { generateUnreadFeaturedStickers(TelegramThemeHooks.shared.image(.iconAddFeaturedStickers).precomposed(palette.grayIcon.withAlphaComponent(0.8)), palette.redUI) },
                                               stickers_favorite: { TelegramThemeHooks.shared.image(.iconFaveStickers).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               stickers_favorite_active: { TelegramThemeHooks.shared.image(.iconFaveStickers).precomposed(palette.grayIcon.darker()) },
                                               channel_info_promo: { TelegramThemeHooks.shared.image(.iconChannelPromoInfo).precomposed(palette.grayIcon) },
                                               channel_info_promo_bubble_incoming: { TelegramThemeHooks.shared.image(.iconChannelPromoInfo).precomposed(palette.grayTextBubble_incoming) },
                                               channel_info_promo_bubble_outgoing: { TelegramThemeHooks.shared.image(.iconChannelPromoInfo).precomposed(palette.grayTextBubble_outgoing) },
                                               chat_share_message: {  TelegramThemeHooks.shared.image(.iconChannelShare).precomposed(palette.accent) },
                                               chat_goto_message: { TelegramThemeHooks.shared.image(.iconChatGoMessage).precomposed(palette.accentIcon) },
                                               chat_swipe_reply: { TelegramThemeHooks.shared.image(.iconChannelShare).precomposed(palette.accentIcon, flipHorizontal: true) },
                                               gif_trending: { TelegramThemeHooks.shared.image(.iconGifTrending).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               gif_trending_active: { TelegramThemeHooks.shared.image(.iconGifTrending).precomposed(palette.grayIcon.darker()) },
                                               gif_recent: { TelegramThemeHooks.shared.image(.iconEmojiTabRecent).precomposed(palette.grayIcon.withAlphaComponent(0.8)) },
                                               gif_recent_active: { TelegramThemeHooks.shared.image(.iconEmojiTabRecent).precomposed(palette.grayIcon.darker()) },
                                               chat_list_thumb_play: { TelegramThemeHooks.shared.image(.iconChatListThumbPlay).precomposed() },
                                               channel_comments_bubble: { TelegramThemeHooks.shared.image(.iconChannelCommentsBubble).precomposed(palette.accentIcon
                                                , flipVertical: true) },
                                               channel_comments_bubble_next: { TelegramThemeHooks.shared.image(.iconChannelCommentsNext).precomposed(palette.accentIcon, flipVertical: true) },
                                               channel_comments_overlay: { TelegramThemeHooks.shared.image(.iconChannelCommentsBubble).precomposed(palette.accent) },
                                               chat_replies_avatar: { TelegramThemeHooks.shared.image(.iconRepliesChat).precomposed() },
                                               chat_pinned_message: { TelegramThemeHooks.shared.image(.iconChatPinnedMessage).precomposed(palette.accentIcon) },
                                               chat_pinned_message_bubble_incoming: { TelegramThemeHooks.shared.image(.iconChatPinnedMessage).precomposed(palette.grayIconBubble_incoming) },
                                               chat_pinned_message_bubble_outgoing: { TelegramThemeHooks.shared.image(.iconChatPinnedMessage).precomposed(palette.grayIconBubble_outgoing) },
                                               chat_pinned_message_overlay_bubble: { TelegramThemeHooks.shared.image(.iconChatPinnedMessage).precomposed(.white) },
                                               profile_voice_chat: { generateProfileIcon(TelegramThemeHooks.shared.image(.iconProfileVoiceChat).precomposed(palette.accentIcon), backgroundColor: palette.accent) },
                                               editor_draw: { TelegramThemeHooks.shared.image(.iconEditorPaint).precomposed(palette.text) },
                                               editor_delete: { TelegramThemeHooks.shared.image(.iconEditorDelete).precomposed(palette.text) },
                                              editor_crop: { TelegramThemeHooks.shared.image(.iconEditorCrop).precomposed(palette.text) },
                                               fast_copy_link: { TelegramThemeHooks.shared.image(.iconFastCopyLink).precomposed(palette.accent) },
                                               profile_channel_type: {TelegramThemeHooks.shared.image(.iconProfileChannelType).precomposed(flipVertical: true)},
                                               profile_group_type: {TelegramThemeHooks.shared.image(.iconProfileGroupType).precomposed(flipVertical: true)},
                                                profile_group_topics: {TelegramThemeHooks.shared.image(.iconProfileTopics).precomposed(flipVertical: true)},
                                                profile_group_welcome: {NSImage(named: "Icon_GroupInfo_Welcome")!.precomposed(flipVertical: true)},
                                               profile_group_destruct: {TelegramThemeHooks.shared.image(.iconProfileDestruct).precomposed(flipVertical: true)},
                                               profile_group_discussion: {TelegramThemeHooks.shared.image(.iconProfileDiscussion).precomposed(flipVertical: true)},
                                               profile_requests: {TelegramThemeHooks.shared.image(.iconProfileRequests).precomposed(palette.accent, flipVertical: true)},
                                               profile_reactions: { TelegramThemeHooks.shared.image(.iconPeerInfoReactions).precomposed(flipVertical: true) },
                                                profile_channel_color: { TelegramThemeHooks.shared.image(.iconPeerInfoChannel).precomposed(flipVertical: true) },
                                               profile_channel_stats: { TelegramThemeHooks.shared.image(.iconProfileChannelStats).precomposed(flipVertical: true) },
                                               profile_removed: {TelegramThemeHooks.shared.image(.iconProfileRemoved).precomposed(flipVertical: true)},
                                               profile_links: {TelegramThemeHooks.shared.image(.iconProfileLinks).precomposed(flipVertical: true)},
                                               destruct_clear_history: { TelegramThemeHooks.shared.image(.iconClearChat).precomposed(palette.redUI, flipVertical: true) },
                                               chat_gigagroup_info: { TelegramThemeHooks.shared.image(.iconGigagroupInfo).precomposed(palette.accent) },
                                               playlist_next: { TelegramThemeHooks.shared.image(.iconPlayListNext).precomposed(palette.text) },
                                               playlist_prev: { TelegramThemeHooks.shared.image(.iconPlayListNext).precomposed(palette.text, flipHorizontal: true) },
                                               playlist_next_locked: { TelegramThemeHooks.shared.image(.iconPlayListNext).precomposed(palette.text.withAlphaComponent(0.6)) },
                                               playlist_prev_locked: { TelegramThemeHooks.shared.image(.iconPlayListNext).precomposed(palette.text.withAlphaComponent(0.6), flipHorizontal: true) },
                                               playlist_order_normal: { TelegramThemeHooks.shared.image(.iconPlayListOrder).precomposed(palette.text) },
                                               playlist_order_reversed: { TelegramThemeHooks.shared.image(.iconPlayListOrder).precomposed(palette.accent) },
                                               playlist_order_random: { TelegramThemeHooks.shared.image(.iconPlayListRandom).precomposed(palette.accent) },
                                               playlist_repeat_none: { TelegramThemeHooks.shared.image(.iconPlayListRepeat).precomposed(palette.text) },
                                               playlist_repeat_circle: { TelegramThemeHooks.shared.image(.iconPlayListRepeat).precomposed(palette.accent) },
                                               playlist_repeat_one: { TelegramThemeHooks.shared.image(.iconPlayListRepeatOne).precomposed(palette.accent) },
                                               empty_chat_system: { TelegramThemeHooks.shared.image(.iconEmptyChatSystem).precomposed(palette.text) },
                                               empty_chat_dark: { TelegramThemeHooks.shared.image(.iconEmptyChatDark).precomposed(palette.text) },
                                               empty_chat_light: { TelegramThemeHooks.shared.image(.iconEmptyChatLight).precomposed(palette.text) },
                                               empty_chat_system_active: { TelegramThemeHooks.shared.image(.iconEmptyChatSystem).precomposed(palette.accent) },
                                               empty_chat_dark_active: { TelegramThemeHooks.shared.image(.iconEmptyChatDark).precomposed(palette.accent) },
                                               empty_chat_light_active: { TelegramThemeHooks.shared.image(.iconEmptyChatLight).precomposed(palette.accent) },
                                               empty_chat_stickers_none: { TelegramThemeHooks.shared.image(.iconEmptyChatStickersNone).precomposed(palette.text) },
                                               empty_chat_stickers_mysets: { TelegramThemeHooks.shared.image(.iconEmptyChatStickersMySets).precomposed(palette.text) },
                                               empty_chat_stickers_allsets: { TelegramThemeHooks.shared.image(.iconEmptyChatStickersAllSets).precomposed(palette.text) },
                                               empty_chat_stickers_none_active: { TelegramThemeHooks.shared.image(.iconEmptyChatStickersNone).precomposed(palette.accent) },
                                               empty_chat_stickers_mysets_active: { TelegramThemeHooks.shared.image(.iconEmptyChatStickersMySets).precomposed(palette.accent) },
                                               empty_chat_stickers_allsets_active: { TelegramThemeHooks.shared.image(.iconEmptyChatStickersAllSets).precomposed(palette.accent) },
                                               widget_peers_favorite: { TelegramThemeHooks.shared.image(.iconWidgetPeersFavorite).precomposed(palette.text) },
                                               widget_peers_recent: { TelegramThemeHooks.shared.image(.iconWidgetPeersRecent).precomposed(palette.text) },
                                               widget_peers_both: { TelegramThemeHooks.shared.image(.iconWidgetPeersBoth).precomposed(palette.text) },
                                               widget_peers_favorite_active: { TelegramThemeHooks.shared.image(.iconWidgetPeersFavorite).precomposed(palette.accent) },
                                               widget_peers_recent_active: { TelegramThemeHooks.shared.image(.iconWidgetPeersRecent).precomposed(palette.accent) },
                                               widget_peers_both_active: { TelegramThemeHooks.shared.image(.iconWidgetPeersBoth).precomposed(palette.accent) },
                                               reactions_badge: { generateBadgeMention(image: TelegramThemeHooks.shared.image(.iconReactionBadge), backgroundColor: palette.redUI, foregroundColor: palette.background) },
                                               reactions_badge_active: { generateBadgeMention(image: TelegramThemeHooks.shared.image(.iconReactionBadge), backgroundColor: selectedRowBadgeBackground, foregroundColor: selectedRowBadgeForeground) },
                                               reactions_badge_archive: { generateBadgeMention(image: TelegramThemeHooks.shared.image(.iconReactionBadge), backgroundColor: palette.badgeMuted, foregroundColor: palette.background) },
                                               reactions_badge_archive_active: { generateBadgeMention(image: TelegramThemeHooks.shared.image(.iconReactionBadge), backgroundColor: selectedRowBadgeBackground, foregroundColor: selectedRowBadgeForeground) },
                                               reactions_show_more: { NSImage.init(named: "Icon_Reactions_ShowMore")!.precomposed(NSColor.white) },
                                               chat_reactions_badge: { generateChatMention(image: TelegramThemeHooks.shared.image(.iconReactionButton), backgroundColor: palette.background, border: palette.chatBackground == palette.background && palette.isDark ? palette.grayIcon : .clear, foregroundColor: palette.text) },
                                               chat_reactions_badge_active: { generateChatMention(image: TelegramThemeHooks.shared.image(.iconReactionButton), backgroundColor: palette.background, border: palette.chatBackground == palette.background && palette.isDark ? palette.accentIcon : .clear, foregroundColor: .text) },
                                                gallery_pip_close: { TelegramThemeHooks.shared.image(.iconPipClose).precomposed(NSColor(0xffffff)) },
                                                gallery_pip_muted: { TelegramThemeHooks.shared.image(.iconPipMuted).precomposed(NSColor(0xffffff)) },
                                                gallery_pip_unmuted: { TelegramThemeHooks.shared.image(.iconPipUnmuted).precomposed(NSColor(0xffffff)) },
                                                gallery_pip_out: { TelegramThemeHooks.shared.image(.iconPipOut).precomposed(NSColor(0xffffff)) },
                                                gallery_pip_pause: { TelegramThemeHooks.shared.image(.iconPipPause).precomposed(NSColor(0xffffff)) },
                                                gallery_pip_play: { TelegramThemeHooks.shared.image(.iconPipPlay).precomposed(NSColor(0xffffff)) },
                                                notification_sound_add: { TelegramThemeHooks.shared.image(.iconNotificationAdd).precomposed(palette.accent, flipVertical: true) },
                                                premium_lock: { generateLockPremium(palette) },
                                                premium_lock_gray: { TelegramThemeHooks.shared.image(.iconPremiumLock).precomposed(palette.grayIcon) },
                                                premium_plus: { TelegramThemeHooks.shared.image(.iconPremiumPlus).precomposed(NSColor(0xffffff)) },
                                                premium_account: { generatePremium(false, color: palette.accent) },
                                                premium_account_active: { generatePremium(false, color: palette.listSelectionText) },
                                                premium_boarding_feature_next: { TelegramThemeHooks.shared.image(.premiumBoardingFeatureNext).precomposed(palette.grayIcon) },
                                                premium_stickers: { generateStickerPackPremium() },
                                                premium_emoji_lock: { TelegramThemeHooks.shared.image(.iconEmojiLock).precomposed(palette.grayIcon)},
                                                account_add_account: { TelegramThemeHooks.shared.image(.iconAccountAddAccount).precomposed(palette.accent, flipVertical: true)},
                                                account_set_status: { TelegramThemeHooks.shared.image(.iconAccountSetStatus).precomposed(palette.accent, flipVertical: true)},
                                                account_change_status: { TelegramThemeHooks.shared.image(.iconAccountChangeStatus).precomposed(palette.accent, flipVertical: true)},
                                                extend_content_lock: { TelegramThemeHooks.shared.image(.iconPremiumLock).precomposed(.white) },
                                                chatlist_forum_closed_topic: { TelegramThemeHooks.shared.image(.iconForumClosedTopic).precomposed(palette.grayIcon, flipVertical: true) },
                                                chatlist_forum_closed_topic_active: { TelegramThemeHooks.shared.image(.iconForumClosedTopic).precomposed(palette.listSelectionText, flipVertical: true) },
                                                chatlist_arrow: { TelegramThemeHooks.shared.image(.iconChatListArrow).precomposed(palette.text) },
                                                chatlist_arrow_active: { TelegramThemeHooks.shared.image(.iconChatListArrow).precomposed(palette.listSelectionText) },
                                                contact_set_photo: { TelegramThemeHooks.shared.image(.iconPhotoCameraPlus).precomposed(palette.accent, flipVertical: true) },
                                                contact_suggest_photo: { TelegramThemeHooks.shared.image(.iconPhotoCameraSuggest).precomposed(palette.accent, flipVertical: true) },
                                                general_delete: { TelegramThemeHooks.shared.image(.iconMessageActionPanelDelete).precomposed(palette.redUI, flipVertical: true) },
                                                storage_music_play: { TelegramThemeHooks.shared.image(.iconPipPlay).precomposed(palette.underSelectedColor, zoom: 0.8) },
                                                storage_music_pause: { TelegramThemeHooks.shared.image(.iconPipPause).precomposed(palette.underSelectedColor, zoom: 0.8) },
                                                storage_media_play: { TelegramThemeHooks.shared.image(.iconPipPlay).precomposed(palette.underSelectedColor, zoom: 0.6) },
                                                general_chevron_up: { TelegramThemeHooks.shared.image(.iconHorizontalChevron).precomposed(palette.grayIcon, flipVertical: true) },
                                                general_chevron_down: { TelegramThemeHooks.shared.image(.iconHorizontalChevron).precomposed(palette.grayIcon) },
                                                account_settings_set_password: { TelegramThemeHooks.shared.image(.iconSettingsAddPassword).precomposed(palette.accent, flipVertical: true) },
                                                select_peer_create_channel: { TelegramThemeHooks.shared.image(.iconCreateChannel).precomposed(palette.accent, flipVertical: true) },
                                                select_peer_create_group: { TelegramThemeHooks.shared.image(.iconCreateGroup).precomposed(palette.accent, flipVertical: true) },
                                                msg_emoji_activities: { TelegramThemeHooks.shared.image(.msgEmojiActivities).precomposed(palette.grayIcon) },
                                                msg_emoji_angry: { TelegramThemeHooks.shared.image(.msgEmojiAngry).precomposed(palette.grayIcon) },
                                                msg_emoji_bath: { TelegramThemeHooks.shared.image(.msgEmojiBath).precomposed(palette.grayIcon) },
                                                msg_emoji_busy: { TelegramThemeHooks.shared.image(.msgEmojiBusy).precomposed(palette.grayIcon) },
                                                msg_emoji_dislike: { TelegramThemeHooks.shared.image(.msgEmojiDislike).precomposed(palette.grayIcon) },
                                                msg_emoji_food: { TelegramThemeHooks.shared.image(.msgEmojiFood).precomposed(palette.grayIcon) },
                                                msg_emoji_haha: { TelegramThemeHooks.shared.image(.msgEmojiHaha).precomposed(palette.grayIcon) },
                                                msg_emoji_heart: { TelegramThemeHooks.shared.image(.msgEmojiHeart).precomposed(palette.grayIcon) },
                                                msg_emoji_hi2: { TelegramThemeHooks.shared.image(.msgEmojiHi2).precomposed(palette.grayIcon) },
                                                msg_emoji_home: { TelegramThemeHooks.shared.image(.msgEmojiHome).precomposed(palette.grayIcon) },
                                                msg_emoji_like: { TelegramThemeHooks.shared.image(.msgEmojiLike).precomposed(palette.grayIcon) },
                                                msg_emoji_neutral: { TelegramThemeHooks.shared.image(.msgEmojiNeutral).precomposed(palette.grayIcon) },
                                                msg_emoji_omg: { TelegramThemeHooks.shared.image(.msgEmojiOmg).precomposed(palette.grayIcon) },
                                                msg_emoji_party: { TelegramThemeHooks.shared.image(.msgEmojiParty).precomposed(palette.grayIcon) },
                                                msg_emoji_sad: { TelegramThemeHooks.shared.image(.msgEmojiSad).precomposed(palette.grayIcon) },
                                                msg_emoji_sleep: { TelegramThemeHooks.shared.image(.msgEmojiSleep).precomposed(palette.grayIcon) },
                                                msg_emoji_tongue: { TelegramThemeHooks.shared.image(.msgEmojiTongue).precomposed(palette.grayIcon) },
                                                msg_emoji_vacation: { TelegramThemeHooks.shared.image(.msgEmojiVacation).precomposed(palette.grayIcon) },
                                                msg_emoji_what: { TelegramThemeHooks.shared.image(.msgEmojiWhat).precomposed(palette.grayIcon) },
                                                msg_emoji_work: { TelegramThemeHooks.shared.image(.msgEmojiWork).precomposed(palette.grayIcon) },
                                                msg_emoji_premium: { TelegramThemeHooks.shared.image(.msgEmojiPremium).precomposed(palette.grayIcon) },
                                                installed_stickers_archive: { let icon = TelegramThemeHooks.shared.image(.iconInstalledStickersArchive).precomposed(flipVertical: true); return monochrome ? monochromeIcon(icon) : icon },
                                                installed_stickers_custom_emoji: { let icon = TelegramThemeHooks.shared.image(.iconInstalledStickersCustomEmoji).precomposed(flipVertical: true); return monochrome ? monochromeIcon(icon) : icon },
                                                installed_stickers_dynamic_order: { let icon = TelegramThemeHooks.shared.image(.iconInstalledStickersDynamicOrder).precomposed(flipVertical: true); return monochrome ? monochromeIcon(icon) : icon },
                                                installed_stickers_loop: { let icon = TelegramThemeHooks.shared.image(.iconInstalledStickersLoop).precomposed(flipVertical: true); return monochrome ? monochromeIcon(icon) : icon },
                                                installed_stickers_reactions: { let icon = TelegramThemeHooks.shared.image(.iconInstalledStickersReaction).precomposed(); return monochrome ? monochromeIcon(icon) : icon },
                                                installed_stickers_suggest: { let icon = TelegramThemeHooks.shared.image(.iconInstalledStickersSuggest).precomposed(flipVertical: true); return monochrome ? monochromeIcon(icon) : icon },
                                                installed_stickers_trending: { let icon = TelegramThemeHooks.shared.image(.iconInstalledStickersTrending).precomposed(flipVertical: true); return monochrome ? monochromeIcon(icon) : icon },
                                                folder_invite_link: { generateFolderLinkIcon(palette: palette, revoked: false) },
                                                folder_invite_link_revoked: { generateFolderLinkIcon(palette: palette, revoked: true) },
                              folders_sidebar_edit: { TelegramThemeHooks.shared.image(.iconLeftSidebarEditFolders).precomposed(palette.text.withAlphaComponent(0.75), flipVertical: true) },
                              story_view_read: { TelegramThemeHooks.shared.image(.iconStoryViewRead).precomposed(palette.grayIcon) },
                              story_chatlist_reply: { TelegramThemeHooks.shared.image(.iconStoryReply).precomposed(palette.grayIcon) },
                              story_chatlist_reply_active: { TelegramThemeHooks.shared.image(.iconStoryReply).precomposed(palette.listSelectionText) },
                              message_quote_accent: { TelegramThemeHooks.shared.image(.iconQuote).precomposed(palette.accent) },
                              message_quote_bubble_incoming: { TelegramThemeHooks.shared.image(.iconQuote).precomposed(palette.chatReplyTitleBubble_incoming) },
                              message_quote_bubble_outgoing: { TelegramThemeHooks.shared.image(.iconQuote).precomposed(palette.chatReplyTitleBubble_outgoing) },
                              channel_stats_likes: { TelegramThemeHooks.shared.image(.iconChannelStatsLikes).precomposed(palette.grayIcon) },
                              channel_stats_shares: { TelegramThemeHooks.shared.image(.iconChannelStatsShares).precomposed(palette.grayIcon) },
                              channel_feature_background: { TelegramThemeHooks.shared.image(.iconChannelFeatureBackground).precomposed(palette.accent) },
                              channel_feature_background_photo: { TelegramThemeHooks.shared.image(.iconChannelFeatureBackgroundPhoto).precomposed(palette.accent) },
                              channel_feature_cover_color: { TelegramThemeHooks.shared.image(.iconChannelFeatureCover).precomposed(palette.accent) },
                              channel_feature_cover_icon: { TelegramThemeHooks.shared.image(.iconChannelFeatureCoverIcon).precomposed(palette.accent) },
                              channel_feature_link_color: { TelegramThemeHooks.shared.image(.iconChannelFeatureLink).precomposed(palette.accent) },
                              channel_feature_link_icon: { TelegramThemeHooks.shared.image(.iconChannelFeatureLinkIcon).precomposed(palette.accent) },
                              channel_feature_name_color: { TelegramThemeHooks.shared.image(.iconChannelFeatureName).precomposed(palette.accent) },
                              channel_feature_reaction: { TelegramThemeHooks.shared.image(.iconChannelFeatureReaction).precomposed(palette.accent) },
                              channel_feature_status: { TelegramThemeHooks.shared.image(.iconChannelFeatureStatus).precomposed(palette.accent) },
                              channel_feature_stories: { TelegramThemeHooks.shared.image(.iconChannelFeatureStories).precomposed(palette.accent) },
                              channel_feature_emoji_pack: { TelegramThemeHooks.shared.image(.iconChannelFeatureEmojiPack).precomposed(palette.accent) },
                              channel_feature_voice_to_text: { TelegramThemeHooks.shared.image(.iconChannelFeatureVoiceToText).precomposed(palette.accent) },
                              channel_feature_no_ads: { TelegramThemeHooks.shared.image(.iconFragmentNoAds).precomposed(palette.accent) },
                              channel_feature_autotranslate: { TelegramThemeHooks.shared.image(.iconBoostTranslation).precomposed(palette.accent) },
                              chat_hidden_author: { TelegramThemeHooks.shared.image(.iconAuthorHidden).precomposed(.white) },
                              chat_my_notes: { TelegramThemeHooks.shared.image(.iconMyNotes).precomposed(.white) },
                              premium_required_forward: { TelegramThemeHooks.shared.image(.iconPremiumRequiredForward).precomposed() },
                              create_new_message_general: { TelegramThemeHooks.shared.image(.iconNewMessage).precomposed(palette.accent, flipVertical: true) },
                              avatar_star_badge: { generateAvatarStarBadge(color: palette.background) },
                              avatar_star_badge_active: { generateAvatarStarBadge(color: palette.listSelectionBackground) },
                              avatar_star_badge_large_gray: { generateAvatarStarBadgeLarge(color: palette.listBackground) },
                              chatlist_apps: { TelegramThemeHooks.shared.image(.iconChatListApps).precomposed(palette.accent) },
                              chat_input_send_gift: { TelegramThemeHooks.shared.image(.iconChannelGift).precomposed(palette.darkGrayText) },
                              chat_input_suggest_post: { TelegramThemeHooks.shared.image(.iconInputSuggestPost).precomposed(palette.darkGrayText) },
                              todo_selection: { generateTodoSelection(color: palette.webPreviewActivity) },
                              todo_selected: { generateTodoSelected(color: palette.webPreviewActivity) },
                              todo_selection_other_incoming: { generateTodoSelection(color: palette.webPreviewActivityBubble_incoming) },
                              todo_selection_other_outgoing: { generateTodoSelection(color: palette.webPreviewActivityBubble_outgoing) },
                              todo_selected_other_incoming: { generateTodoSelected(color: palette.webPreviewActivityBubble_incoming) },
                              todo_selected_other_outgoing: { generateTodoSelected(color: palette.webPreviewActivityBubble_outgoing) },
                              send_message_large: { TelegramThemeHooks.shared.image(.iconSendMessageLarge).precomposed(palette.underSelectedColor) },
                              chat_poll_votes_badge: { generateChatMention(image: TelegramThemeHooks.shared.image(.iconChatListPollBadge), backgroundColor: palette.background, border: palette.chatBackground == palette.background && palette.isDark ? palette.grayIcon : .clear, foregroundColor: palette.text) },
                              chat_poll_votes_badge_active: { generateChatMention(image: TelegramThemeHooks.shared.image(.iconChatListPollBadge), backgroundColor: palette.background, border: palette.chatBackground == palette.background && palette.isDark ? palette.accentIcon : .clear, foregroundColor: palette.text) },
                              chat_header_close: { TelegramThemeHooks.shared.image(.iconPipClose).precomposed(palette.text) },
                              chat_header_back: { TelegramThemeHooks.shared.image(.iconChatNavigationBack).precomposed(palette.text) },
                              chat_header_search: { TelegramThemeHooks.shared.image(.iconSearchChatMessages).precomposed(palette.text) },
                              chat_header_voice_call: { TelegramThemeHooks.shared.image(.iconVoiceChatTitle).precomposed(palette.text) },
                              chat_header_call: { TelegramThemeHooks.shared.image(.iconCallNavigationHeader).precomposed(palette.text) },
                              chat_header_actions: { TelegramThemeHooks.shared.image(.iconChatActions).precomposed(palette.text) },
                              chat_header_done: { TelegramThemeHooks.shared.image(.iconChatDoneCheckbox).precomposed(palette.underSelectedColor) },
                              chat_header_secret_lock: { TelegramThemeHooks.shared.image(.iconSecretChatLock).precomposed(palette.text) },
                              chat_input_ai: { TelegramThemeHooks.shared.image(.iconAiInput).precomposed(palette.text) },
                              chat_header_dismiss: { TelegramThemeHooks.shared.image(.iconBrowserClose).precomposed(palette.text) },
                              chat_header_pinned_list: { TelegramThemeHooks.shared.image(.iconChatPinnedList).precomposed(palette.text) },
                              chat_header_translate: { TelegramThemeHooks.shared.image(.iconChatTranslate).precomposed(palette.text) },
                              chat_header_translate_actions: { TelegramThemeHooks.shared.image(.iconChatActionsActive).precomposed(palette.text) },
                              chat_header_bot_settings: { TelegramThemeHooks.shared.image(.iconBotManagerSettings).precomposed(palette.text) },
                              chat_header_story_close: { TelegramThemeHooks.shared.image(.iconStoryClose).precomposed(palette.text) },
                              chat_input_attach: { TelegramThemeHooks.shared.image(.iconChatAttach).precomposed(palette.text) },
                              chat_input_star: { TelegramThemeHooks.shared.image(.starSmall).precomposed(palette.underSelectedColor) },
                              chat_search_next: { TelegramThemeHooks.shared.image(.iconSearchArrow).precomposed(palette.text, flipVertical: true) },
                              chat_search_prev: { TelegramThemeHooks.shared.image(.iconSearchArrow).precomposed(palette.text) },
                              chat_search_calendar: { TelegramThemeHooks.shared.image(.iconCalendar).precomposed(palette.text) },
                              chat_search_cancel: { TelegramThemeHooks.shared.image(.iconPipClose).precomposed(palette.text) },
                              chat_search_from: { TelegramThemeHooks.shared.image(.iconChatSearchFrom).precomposed(palette.text) },
                              chat_search_premium_lock: { TelegramThemeHooks.shared.image(.iconPremiumLock).precomposed(palette.accent) },
                              chat_search_chevron: { TelegramThemeHooks.shared.image(.iconGeneralNext).precomposed(palette.text.withAlphaComponent(0.5)) },
                              chat_search_next_disabled: { TelegramThemeHooks.shared.image(.iconSearchArrow).precomposed(palette.text.withAlphaComponent(0.3), flipVertical: true) },
                              chat_search_prev_disabled: { TelegramThemeHooks.shared.image(.iconSearchArrow).precomposed(palette.text.withAlphaComponent(0.3)) },
                              chat_action_gigagroup_info: { TelegramThemeHooks.shared.image(.iconGigagroupInfo).precomposed(palette.text) },
                              chat_action_monoforum: { TelegramThemeHooks.shared.image(.iconChatInputMessageSuggestion).precomposed(palette.text) },
                              chat_action_gift: { TelegramThemeHooks.shared.image(.iconChannelGift).precomposed(palette.text) },
                              chat_input_record_voice: { TelegramThemeHooks.shared.image(.iconRecordVoice).precomposed(palette.text) },
                              chat_input_record_video: { TelegramThemeHooks.shared.image(.iconRecordVideoMessage).precomposed(palette.text) },
                              livePhotoBadge: { TelegramThemeHooks.shared.image(.iconLivePhotoBadge).precomposed(.white) },
                              galleryLivePhotoPlay: { TelegramThemeHooks.shared.image(.iconGalleryLivePhotoPlay).precomposed(.white) },
                              galleryLivePhotoPlaying: { TelegramThemeHooks.shared.image(.iconGalleryLivePhotoPlaying).precomposed(.white) }
    )
}


public func generateTheme(palette: ColorPalette, cloudTheme: TelegramTheme?, bubbled: Bool, fontSize: CGFloat, wallpaper: ThemeWallpaper, backgroundSize: NSSize = NSMakeSize(1040, 1580), liquidGlass: Bool = System.liquidGlass, scaleFactor: CGFloat = System.backingScale, contentFilter: ContentFilter = .none, fontFamily: ThemeFontFamily = .system) -> TelegramPresentationTheme {
    
    let monochrome = palette.parent.isMonochrome
    let chatList = TelegramChatListTheme(selectedBackgroundColor: palette.listSelectionBackground,
                                         singleLayoutSelectedBackgroundColor: palette.grayBackground,
                                         activeDraggingBackgroundColor: palette.border,
                                         contextMenuBackgroundColor: palette.background,
                                         textColor: palette.text,
                                         grayTextColor: palette.grayText,
                                         secretChatTextColor: palette.accent,
                                         peerTextColor: palette.text,
                                         activityColor: palette.accent,
                                         activitySelectedColor: palette.listSelectionText,
                                         badgeTextColor: palette.background,
                                         badgeBackgroundColor: palette.badge,
                                         badgeSelectedTextColor: palette.hasSubtleListSelection ? palette.background : palette.accentSelect,
                                         badgeSelectedBackgroundColor: palette.hasSubtleListSelection ? palette.badge : palette.underSelectedColor,
                                         badgeMutedTextColor: monochrome ? palette.text : palette.background,
                                         badgeMutedBackgroundColor: palette.badgeMuted)
    
    let tabBar = TelegramTabBarTheme(color: palette.grayIcon,
                                     selectedColor: palette.accentIcon,
                                     badgeTextColor: monochrome ? palette.underSelectedColor : .white,
                                     badgeColor: monochrome ? palette.badge : palette.redUI)
    return TelegramPresentationTheme(colors: palette, cloudTheme: cloudTheme, search: SearchTheme(palette.grayBackground, TelegramThemeHooks.shared.image(.iconSearchField).precomposed(palette.grayIcon), TelegramThemeHooks.shared.image(.iconSearchClear).precomposed(palette.grayIcon), { L.searchField.search }, palette.text, palette.grayText), chatList: chatList, tabBar: tabBar, icons: generateIcons(from: palette, bubbled: bubbled), bubbled: bubbled, fontSize: fontSize, wallpaper: wallpaper, generated: true, backgroundSize: backgroundSize, liquidGlass: liquidGlass, scaleFactor: scaleFactor, contentFilter: contentFilter, fonts: ThemeFonts(family: fontFamily))
}


public func updateTheme(with settings: ThemePaletteSettings, for window: Window? = nil, animated: Bool = false, resolvedSystemPalette: ColorPalette? = nil, scaleFactor: CGFloat = System.backingScale) -> TelegramPresentationTheme {
    let palette: ColorPalette
    switch settings.palette.name {
    case whitePalette.name:
        if settings.palette == whitePalette {
            palette = whitePalette
        } else {
            palette = settings.palette
        }
    case darkPalette.name:
        if settings.palette == darkPalette {
            palette = darkPalette
        } else {
            palette = settings.palette
        }
    case dayClassicPalette.name:
        if settings.palette == dayClassicPalette {
            palette = dayClassicPalette
        } else {
            palette = settings.palette
        }
    case nightAccentPalette.name:
        if settings.palette == nightAccentPalette {
            palette = nightAccentPalette
        } else {
            palette = settings.palette
        }
    case systemPalette.name:
        palette = resolvedSystemPalette ?? systemPalette.withUpdatedName(systemPalette.name)
    case monochromePalette.name where settings.palette.isNative && settings.cloudTheme == nil:
        palette = monochromePalette
    case monochromeDarkPalette.name where settings.palette.isNative && settings.cloudTheme == nil:
        palette = monochromeDarkPalette
    default:
        palette = settings.palette
    }
    let contentFilter = palette.parent.isMonochrome ? settings.contentFilter : .none
    return generateTheme(palette: palette, cloudTheme: settings.cloudTheme, bubbled: settings.bubbled, fontSize: settings.fontSize, wallpaper: settings.wallpaper, scaleFactor: scaleFactor, contentFilter: contentFilter, fontFamily: settings.fontFamily)
}

private let appearanceDisposable = MetaDisposable()

public func telegramUpdateTheme(_ theme: TelegramPresentationTheme, window: Window? = nil, animated: Bool, chatStyleChanged: Bool = false) {
    assertOnMainThread()
    let filterChanged = presentation.contentFilter != theme.contentFilter
    updateTheme(theme)
    if filterChanged {
        purgeImageCachesForMemoryPressure()
    }
    if let window = window {
        
        let interrupted = TelegramThemeHooks.cancelThemeTransition?(window) == true
        if animated, !interrupted, let contentView = window.contentView, window.isVisible, window.occlusionState.contains(.visible), window.windowNumber > 0 {

            let image = window.windowImageShot()
            if let image, TelegramThemeHooks.themeTransition?(window, image, theme.colors.isDark, chatStyleChanged ? theme.bubbled : nil) == true {
                appearanceDisposable.set(nil)
            } else {
                let imageView = ImageView()
                imageView.isAccessibilityDecorative = true
                imageView.image = image
                imageView.frame = window.bounds
                contentView.addSubview(imageView)

                let signal = Signal<Void, NoError>.single(Void()) |> afterDisposed { [weak imageView] in
                    if let imageView = imageView {
                        imageView.change(opacity: 0, animated: true, removeOnCompletion: false, duration: 0.2, completion: { [weak imageView] completed in
                            imageView?.removeFromSuperview()
                        })
                    }
                }

                appearanceDisposable.set(signal.start())
            }
        }
        window.contentView?.background = theme.colors.background
        window.contentView?.subviews.first?.background = theme.colors.background
        window.appearance = theme.appearance
        
        
        window.backgroundColor = theme.colors.grayBackground
        window.titlebarAppearsTransparent = true
        
    }
    _themeSignal.set(theme)
}

public func setDefaultTheme(for window: Window? = nil) {
    telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13.0, wallpaper: ThemeWallpaper()), window: window, animated: false)
}



#if !SHARE
public func generateSyntaxThemeParams(_ presentationTheme: TelegramPresentationTheme, bubbled: Bool, isIncoming: Bool) -> [String: NSColor] {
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
#endif
