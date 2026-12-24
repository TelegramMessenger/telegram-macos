import LoomCore; import Foundation
import ColorPalette
import ImageDecodeXPC
import SwiftSignalKit
import TelegramCore
import ThemeInk
import ThemeSettings
import LoomCore; import LoomUI; import PlatformServices; import Colors; import FoundationUtils

public func themeThumbnailBackground(palette: ColorPalette, bubbled: Bool, wallpaper: Wallpaper, emoticonThemes: [(ChatTheme, TelegramPresentationTheme)], source: AppearanceThumbSource = .general) -> Signal<LoomPixelImage, NoError> {
    let size = source == .widget ? CGSize(width: 132, height: 86) : CGSize(width: 80, height: 55)
    return thumbnailBackground(size, palette: palette, bubbled: bubbled) {
        guard bubbled else { return .color(color: palette.chatBackground.cgColor) }
        return decodedBackgroundMode(wallpaper, palette: palette, maxSize: size, emoticonThemes: emoticonThemes, forThumbnail: true)
            ?? TelegramPresentationTheme.defaultBackground(palette)
    } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue))
}

public func chatThemeThumbnailBackground(palette: ColorPalette, bubbled: Bool, backgroundMode: TableBackgroundMode) -> Signal<LoomPixelImage, NoError> {
    thumbnailBackground(CGSize(width: 70, height: 80), palette: palette, bubbled: bubbled) { backgroundMode }
    |> runOn(Queue.concurrentDefaultQueue())
}

private func thumbnailBackground(_ size: CGSize, palette: ColorPalette, bubbled: Bool, background: @escaping () -> TableBackgroundMode) -> Signal<LoomPixelImage, NoError> {
    Signal { subscriber in
        if let image = themeBackgroundImage(size, palette: palette, bubbled: bubbled, background: background()) { subscriber.putNext(image) }
        subscriber.putCompletion()
        return EmptyDisposable
    }
}

public func themeBackgroundImage(_ size: CGSize, scale: CGFloat = System.backingScale, palette: ColorPalette, bubbled: Bool, background: TableBackgroundMode) -> LoomPixelImage? {
    var drawing = LoomPictureDrawing(size: size, scale: scale, space: deviceColorSpace)
    drawing.drawBackground(background, isDark: palette.isDark, bubbled: bubbled)
    return drawing.image()
}

public func renderThemePreview(for palette: ColorPalette, wallpaper: Wallpaper, backgroundMode: TableBackgroundMode, artwork: (TelegramThemeImage) -> LoomImage) -> LoomPixelImage {
    let usesWallpaper: Bool
    switch wallpaper {
    case .builtin, .file, .color, .gradient:
        usesWallpaper = true
    default:
        usesWallpaper = false
    }
    let service = usesWallpaper ? themePreviewServiceColor(backgroundMode, palette: palette) : getAverageColor(palette.chatBackground)
    var theme = palette.isDark ? LoomTheme.dark : .light
    for (name, color) in ["canvas": palette.chatBackground, "bar": palette.background, "line": palette.border, "avatar": palette.grayForeground,
                          "service": service, "incoming": palette.bubbleBackground_incoming, "accent": palette.accentIcon, "icon": palette.grayIcon] {
        theme.colors["preview_" + name] = color.cgColor
    }
    var images: [String: LoomPixelImage] = [:], icons: [String: Value] = [:]
    for (name, icon) in [("actions", TelegramThemeImage.iconChatActions), ("attach", .iconChatAttach), ("voice", .iconRecordVoice)] {
        let image = artwork(icon).precomposed()
        images[name] = image
        icons[name] = .record(["width": .double(image.backingSize.width), "height": .double(image.backingSize.height)])
    }
    images["wallpaper"] = usesWallpaper ? themeBackgroundImage(CGSize(width: 320, height: 320), palette: palette, bubbled: true, background: backgroundMode) : nil
    let shape = MessageBubbleShape.current
    return ThemeInk.chatPreview.renderIfPossible(state: [
        "wallpaper": .bool(images["wallpaper"] != nil), "icons": .record(icons), "line": .double(Double(CGFloat.borderSize)),
        "outgoing": .list(palette.bubbleBackground_outgoing.map { .string($0.loomSRGBHex) }),
        "radius": .double(shape.radius), "tail": .string(shape.tail.rawValue)
    ], theme: theme, images: images) { $0.renderedImage(scale: System.backingScale, colorSpace: deviceColorSpace) }!
}

private func themePreviewServiceColor(_ background: TableBackgroundMode, palette: ColorPalette) -> PlatformColor {
    switch background {
    case let .background(image, _, colors, _):
        if let colors, !colors.isEmpty { return blendedThemeServiceTint(colors.map { PlatformColor($0) }) }
        return getAverageColor(image)
    case let .color(color):
        let color = PlatformColor(color)
        return color == palette.background ? color : getAverageColor(color)
    case let .gradient(colors, _):
        return blendedThemeServiceTint(colors.map { PlatformColor($0) })
    case let .tiled(image):
        return getAverageColor(image)
    case .plain:
        return palette.chatBackground
    }
}
