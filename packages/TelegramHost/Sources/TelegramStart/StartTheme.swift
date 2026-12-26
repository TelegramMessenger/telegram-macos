import AppWiring
import Foundation
import InAppSettings
import LocalAnimations
import InputDataUI
import LoomUI
import TelegramContext
import TelegramTheme

enum StartTheme {
    static let menuIcons = MenuIconFrames()

    static func install(liteMode: @escaping () -> LiteMode) {
        TelegramThemeHooks.install(TelegramThemeHooks(image: { TelegramVectorIcons.named($0.rawValue) ?? LoomImage(size: CGSize(width: 1, height: 1)) }, liteMode: liteMode))
        LoomImageNames.named = TelegramVectorIcons.bundledNamed
        setDefaultTheme()
        AppTheme.installHostFonts()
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
