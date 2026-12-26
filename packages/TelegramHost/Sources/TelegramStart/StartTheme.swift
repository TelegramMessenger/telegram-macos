import AppWiring
import Foundation
import InAppSettings
import LocalAnimations
import InputDataUI
import LoomSignalBridge
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import ThemeSettings

enum StartTheme {
    static let menuIcons = MenuIconFrames()

    static func install(liteMode: @escaping () -> LiteMode) {
        TelegramThemeHooks.install(TelegramThemeHooks(image: { TelegramVectorIcons.named($0.rawValue) ?? LoomImage(size: CGSize(width: 1, height: 1)) }, liteMode: liteMode))
        LoomImageNames.named = TelegramVectorIcons.bundledNamed
        setDefaultTheme()
    }

    static func follow(_ themes: Signal<(ThemePaletteSettings, CGFloat), NoError>, in window: PortableWindow) -> Disposable {
        var shown: ThemePaletteSettings?
        return themes.start(next: { settings, scale in
            let previous = shown ?? settings, animated = settings.changesLook(from: previous)
            let commit = {
                telegramUpdateTheme(updateTheme(with: settings, resolvedSystemPalette: settings.palette, scaleFactor: scale), window: window, animated: animated,
                                    chatStyleChanged: settings.bubbled != previous.bubbled)
            }
            shown = settings
            if animated { LoomAppearance.change(commit) } else { commit() }
        })
    }

    static func environment(for presentation: TelegramPresentationTheme, app: LoomUIEnvironment) -> LoomUIEnvironment {
        guard presentation !== theme else { return app }
        return app.derived {
            var context = app.context
            context.theme = AppTheme.loomTheme(presentation)
            return context
        }
    }
}
