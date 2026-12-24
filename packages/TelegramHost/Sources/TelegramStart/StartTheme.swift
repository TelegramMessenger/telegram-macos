import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TelegramEngineBackend
import TelegramTheme

enum StartTheme {
    static func install(liteMode: @escaping () -> LiteMode) {
        TelegramThemeHooks.install(TelegramThemeHooks(image: { TelegramVectorIcons.named($0.rawValue) ?? LoomImage(size: CGSize(width: 1, height: 1)) }, icons: generateIcons(from:bubbled:),
                                                      setDefaultTheme: setDefaultTheme(for:), liteMode: liteMode, darkAppearance: { theme }))
        setDefaultTheme()
    }

    static func look(_ theme: TelegramPresentationTheme) -> LoomTheme {
        let host = TelegramLoomImages.Host(upright: flipped, flipped: flipped, tinted: { LoomImage($0).precomposed($1) })
        let images = LoomThemeImages(TelegramLoomImages.resolver(theme, host: host))
        return LoomTheme.telegram(theme.colors, nextIcon: TelegramLoomImages.next(theme.colors), images: images.image)
    }

    static func facts(_ theme: TelegramPresentationTheme) -> LoomAppTheme {
        LoomAppTheme(dark: theme.colors.isDark, plainBackground: theme.controllerBackgroundMode == .plain, monochrome: theme.colors.parent.isMonochrome, name: theme.colors.name,
                     accent: LoomColorHex.clampedSRGB(theme.colors.accent, omittingOpaqueAlpha: true), bubbles: theme.bubbled, fontSize: Double(theme.fontSize), fontFamily: theme.fonts.id,
                     saturation: theme.contentFilter.saturation, tint: theme.contentFilter.tint.map { Int($0) })
    }

    private static func flipped(_ image: LoomPixelImage) -> LoomPixelImage? {
        let rows = (0..<image.height).reversed().flatMap { image.pixels[$0 * image.bytesPerRow..<($0 + 1) * image.bytesPerRow] }
        return LoomPixelImage(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, pixels: rows)
    }
}
