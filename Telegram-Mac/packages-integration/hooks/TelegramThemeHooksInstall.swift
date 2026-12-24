import Foundation
#if !SHARE
import TelegramTheme
import StoriesUI
#endif
import Colors
import TelegramIconsTheme
import LoomUI; import PlatformServices

private func themeHookImage(_ image: TelegramThemeImage) -> LoomImage {
    #if SHARE
    return shareThemeHookImage(image)
    #else
    return TelegramVectorIcons.named(image.rawValue) ?? LoomImage(named: image.rawValue, in: Bundle(for: AppDelegate.self)) ?? LoomImage(size: CGSize(width: 1, height: 1))
    #endif
}

func installTelegramThemeHooks() {
    #if SHARE
    LoomImageNames.named = shareNamedImage
    #endif
    TelegramThemeHooks.platformImage = PlatformImage.init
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
