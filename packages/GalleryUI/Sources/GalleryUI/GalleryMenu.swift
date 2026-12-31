import Foundation
import ColorPalette
import InputDataUI
import LoomUI
import TelegramTheme
import PlatformServices

enum GalleryMenuPresentation {
    static func run(in view: any LoomPageView, options: LoomMenuOptions, theme: TelegramPresentationTheme = theme.withUpdatedColors(darkPalette), _ body: () -> Void) {
        var options = options
        options.presentation = theme.colors
        options.context = InputDataUIHooks.loomEnvironment(theme)?.context
        view.withMenu(options, body)
    }

    static func event(at anchor: PlatformHost) -> PlatformInputEvent? {
        Platform.current.input.currentEvent.flatMap { $0.hostWindow === anchor.hostWindow ? $0 : nil } ?? anchor.centeredMenuEvent()
    }
}
