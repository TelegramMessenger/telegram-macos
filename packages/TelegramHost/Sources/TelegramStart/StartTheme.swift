import AppWiring
import Foundation
import LocalAnimations
import InputDataUI
import LoomUI
import TelegramTheme

enum StartTheme {
    static let menuIcons = MenuIconFrames()

    static func install() {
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
