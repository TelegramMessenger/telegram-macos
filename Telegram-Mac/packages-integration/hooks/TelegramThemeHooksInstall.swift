import Cocoa
#if !SHARE
import DustLayer
import AvatarUI
import TelegramTheme
import StoriesUI
#endif
import TGUIKit
import ColorPalette
import TelegramIconsTheme
import InAppSettings

private func themeHookImage(_ image: TelegramThemeImage) -> NSImage {
    #if SHARE
    return shareThemeHookImage(image)
    #else
    return Bundle(for: AppDelegate.self).image(forResource: NSImage.Name(image.rawValue))!
    #endif
}

func installTelegramThemeHooks() {
    #if !SHARE
    TelegramThemeHooks.themeTransition = ThemeDissolve.start(in:snapshot:intoDark:bubbled:)
    TelegramThemeHooks.cancelThemeTransition = ThemeDissolve.cancel(in:)
    #endif
    TelegramThemeHooks.install(TelegramThemeHooks(
        image: themeHookImage,
        icons: generateIcons(from:bubbled:),
        chatGroupToggleSelected: generateChatGroupToggleSelected(foregroundColor:backgroundColor:),
        chatGroupToggleUnselected: generateChatGroupToggleUnselected(foregroundColor:backgroundColor:),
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
        },
        liveStreamBadgeColor: {
            return AvatarStoryIndicatorComponent.ActiveColors.default.stream[0]
        }
    ))
    installTelegramUtilsHooks()
}
