import AppWiring
import ColorPalette
import Foundation
import LocalAnimations
import InputDataUI
import LoomUI
import PlatformServices
import TelegramTheme

enum StartTheme {
    static let menuIcons = MenuIconFrames()

    static func install(isDark: Bool? = nil) {
        LoomImageNames.named = TelegramVectorIcons.bundledNamed
        LoomPicture.applyContentFilter = { ContentFilter.current.applyBGRA(&$0, width: $1, height: $2, bytesPerRow: $3) }
        telegramUpdateTheme(updateTheme(with: .defaultTheme.withUpdatedToDefault(dark: isDark ?? (Platform.current.application.effectiveAppearance == .dark))), animated: false)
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
