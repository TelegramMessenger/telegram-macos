import AppKit
import ColorPalette
import ImageDecodeXPC
import SwiftSignalKit
import TelegramCore
import ThemeSettings
import LoomAppKit; import Colors; import ColorEquality; import FoundationUtils

public func themeThumbnailBackground(palette: ColorPalette, bubbled: Bool, wallpaper: Wallpaper, emoticonThemes: [(ChatTheme, TelegramPresentationTheme)], source: AppearanceThumbSource = .general) -> Signal<CGImage, NoError> {
    let size = source == .widget ? CGSize(width: 132, height: 86) : CGSize(width: 80, height: 55)
    return thumbnailBackground(size, palette: palette, bubbled: bubbled) {
        guard bubbled else { return .color(color: palette.chatBackground) }
        return decodedBackgroundMode(wallpaper, palette: palette, maxSize: size, emoticonThemes: emoticonThemes, forThumbnail: true)
            ?? TelegramPresentationTheme.defaultBackground(palette)
    } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue))
}

public func chatThemeThumbnailBackground(palette: ColorPalette, bubbled: Bool, backgroundMode: TableBackgroundMode) -> Signal<CGImage, NoError> {
    thumbnailBackground(CGSize(width: 70, height: 80), palette: palette, bubbled: bubbled) { backgroundMode }
    |> runOn(Queue.concurrentDefaultQueue())
}

private func thumbnailBackground(_ size: CGSize, palette: ColorPalette, bubbled: Bool, background: @escaping () -> TableBackgroundMode) -> Signal<CGImage, NoError> {
    Signal { subscriber in
        let bitmap = CGContext.bitmap(size: size, scale: System.backingScale, clear: true)
        bitmap.withFlippedContext(vertical: true) { drawBg(background(), isDark: palette.isDark, bubbled: bubbled, rect: size.bounds, in: $0) }
        if let image = bitmap.displayImage() { subscriber.putNext(image) }
        subscriber.putCompletion()
        return EmptyDisposable
    }
}

public func renderThemePreview(for palette: ColorPalette, wallpaper: Wallpaper, backgroundMode: TableBackgroundMode, artwork: (TelegramThemeImage) -> NSImage) -> CGImage {
    let usesWallpaper: Bool
    switch wallpaper {
    case .builtin, .file, .color, .gradient:
        usesWallpaper = true
    default:
        usesWallpaper = false
    }

    return LoomRaster.image(in: CGSize(width: 320, height: 320).bounds, scale: System.backingScale, flipped: true, space: deviceColorSpace, draw: { [size = CGSize(width: 320, height: 320)] context in
        let rect = size.bounds
        context.clear(rect)
        context.setFillColor(palette.chatBackground.cgColor)
        context.fill(rect)

        if usesWallpaper {
            context.saveGState()
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: 1, y: -1)
            context.translateBy(x: -size.width / 2, y: -size.height / 2)
            drawBg(backgroundMode, isDark: palette.isDark, bubbled: true, rect: rect, in: context)
            context.restoreGState()
        }

        for y in [CGFloat.zero, rect.height - 50] {
            context.setFillColor(palette.background.cgColor)
            context.fill(CGRect(x: 0, y: y, width: rect.width, height: 50))
        }
        for y in [CGFloat(50), rect.height - 50] {
            context.setFillColor(palette.border.cgColor)
            context.fill(CGRect(x: 0, y: y, width: rect.width, height: .borderSize))
        }
        context.setFillColor(palette.grayForeground.cgColor)
        context.fillEllipse(in: CGRect(x: 20, y: 7, width: 36, height: 36))

        let chatAction = artwork(.iconChatActions).precomposed(palette.accentIcon)
        let actionSize = chatAction.backingSize
        context.draw(chatAction, in: CGRect(x: rect.width - 20 - actionSize.width, y: (50 - actionSize.height) / 2, width: actionSize.width, height: actionSize.height))
        let inputAttach = artwork(.iconChatAttach).precomposed(palette.grayIcon, flipVertical: true)
        let attachSize = inputAttach.backingSize
        context.draw(inputAttach, in: CGRect(x: 20, y: rect.height - 50 + ((50 - attachSize.height) / 2), width: attachSize.width, height: attachSize.height))
        let micro = artwork(.iconRecordVoice).precomposed(palette.grayIcon, flipVertical: true)
        let microSize = micro.backingSize
        context.draw(micro, in: CGRect(x: rect.width - 20 - attachSize.width, y: rect.height - 50 + (50 - microSize.height) / 2, width: microSize.width, height: microSize.height))

        let serviceColor = usesWallpaper ? themePreviewServiceColor(backgroundMode, palette: palette) : getAverageColor(palette.chatBackground)
        context.setFillColor(serviceColor.cgColor)
        let path = CGMutablePath()
        path.addRoundedRect(in: CGRect(x: rect.width / 2 - 30, y: rect.height - 150, width: 60, height: 20), cornerWidth: 10, cornerHeight: 10)
        context.addPath(path)
        context.closePath()
        context.fillPath()

        CATransaction.begin()
        let colors = palette.bubbleBackground_outgoing
        let outgoingOrigin = CGPoint(x: 160, y: 230)
        let solidOutgoing = colors.count == 1 && colors.first?.alphaComponent == 1 ? colors.first : nil
        if solidOutgoing == nil, !colors.isEmpty {
            let outgoing = themePreviewBubble(incoming: false, color: palette.blendedOutgoingColors)
            let mask = LoomRaster.image(in: themePreviewBubbleSize.bounds, scale: System.backingScale, flipped: true, space: deviceColorSpace, draw: { [size = themePreviewBubbleSize] context in
                context.clear(size.bounds)
                outgoing.render(in: context)
            })!
            let outgoingRect = CGRect(origin: outgoingOrigin, size: themePreviewBubbleSize)
            context.saveGState()
            context.clip(to: outgoingRect, mask: mask)
            if colors.count > 1 {
                let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map { $0.withAlphaComponent(1).cgColor } as CFArray, locations: nil)!
                context.drawLinearGradient(gradient, start: outgoingOrigin, end: CGPoint(x: outgoingRect.minX, y: outgoingRect.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            } else if let color = colors.first {
                context.setFillColor(color.withAlphaComponent(1).cgColor)
                context.fill(outgoingRect)
            }
            context.restoreGState()
        }
        for incoming in [false, true] {
            guard let color = incoming ? palette.bubbleBackground_incoming : solidOutgoing else { continue }
            let origin = incoming ? CGPoint(x: 10, y: 200) : outgoingOrigin
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y + themePreviewBubbleSize.height)
            context.scaleBy(x: 1, y: -1)
            themePreviewBubble(incoming: incoming, color: color).render(in: context)
            context.restoreGState()
        }
        CATransaction.commit()
    })!
}

private let themePreviewBubbleSize = CGSize(width: 150, height: 30)

private func themePreviewBubble(incoming: Bool, color: NSColor) -> CALayer {
    let (image, insets) = messageBubbleImageModern(incoming: incoming, fillColor: color, neighbors: .none)
    let layer = CALayer()
    layer.frame = themePreviewBubbleSize.bounds
    layer.contentsScale = 2
    layer.contentsGravity = .resize
    let size = image.backingSize
    layer.contentsCenter = CGRect(
        x: (insets.left + 0.49) / size.width,
        y: (insets.top + 0.49) / size.height,
        width: (size.width - (insets.left + insets.right + 1) + 0.02) / size.width,
        height: (size.height - (insets.top + insets.bottom + 1) + 0.02) / size.height
    )
    layer.contents = image
    return layer
}

private func themePreviewServiceColor(_ background: TableBackgroundMode, palette: ColorPalette) -> NSColor {
    switch background {
    case let .background(image, _, colors, _):
        if let colors, !colors.isEmpty { return blendedThemeServiceTint(colors) }
        return getAverageColor(image)
    case let .color(color):
        return color == palette.background ? color : getAverageColor(color)
    case let .gradient(colors, _):
        return blendedThemeServiceTint(colors)
    case let .tiled(image):
        return getAverageColor(image)
    case .plain:
        return palette.chatBackground
    }
}
