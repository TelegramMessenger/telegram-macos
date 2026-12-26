import Foundation
#if !SHARE
import TelegramTheme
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
        liteMode: {
            #if !SHARE
            if let value = appDelegate?.sharedApplicationContextValue?.sharedContext.baseSettings.liteMode {
                return value
            }
            #endif
            return .standart
        }
    ))
    installTelegramUtilsHooks()
}
