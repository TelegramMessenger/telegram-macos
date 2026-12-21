import Cocoa
#if !SHARE
import SceneEffects
import TelegramTheme
import StoriesUI
#endif
import LoomAppKit; import Colors
import TelegramIconsTheme
#if SHARE
import LoomUI
#endif

private func themeHookImage(_ image: TelegramThemeImage) -> NSImage {
    #if SHARE
    return shareThemeHookImage(image)
    #else
    return TelegramVectorIcons.named(image.rawValue) ?? Bundle(for: AppDelegate.self).image(forResource: NSImage.Name(image.rawValue)) ?? NSImage(size: NSMakeSize(1, 1))
    #endif
}

func installTelegramThemeHooks() {
    #if !SHARE
    TelegramThemeHooks.themeTransition = ThemeDissolve.start(in:snapshot:intoDark:bubbled:)
    TelegramThemeHooks.cancelThemeTransition = ThemeDissolve.cancel(in:)
    #else
    LoomImageNames.named = shareNamedImage
    #endif
    TelegramThemeHooks.install(TelegramThemeHooks(
        image: themeHookImage,
        icons: generateIcons(from:bubbled:),
        setDefaultTheme: setDefaultTheme(for:),
        liteMode: {
            #if !SHARE
            if let value = appDelegate?.sharedApplicationContextValue?.sharedContext.baseSettings.liteMode {
                return value
            }
            #endif
            return .standart
        },
        darkAppearance: {
            #if !SHARE
            return darkAppearance
            #else
            return theme
            #endif
        }
    ))
    installTelegramUtilsHooks()
}
