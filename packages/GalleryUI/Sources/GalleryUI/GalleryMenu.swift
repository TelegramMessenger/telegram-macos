import Foundation
import ColorPalette
import InputDataUI
import LoomUI
import TelegramTheme
import PlatformServices

enum GalleryMenuPresentation {
    static func run(in view: LoomView, event: PlatformInputEvent, anchor: PlatformHost, betterInside: Bool = false, _ body: () -> Void) {
        run(in: view, options: LoomMenuOptions(event: event, anchor: anchor, betterInside: betterInside), body)
    }

    static func run(in view: LoomView, options: LoomMenuOptions, _ body: () -> Void) {
        var options = options
        options.presentation = darkPalette
        options.context = InputDataUIHooks.shared.loomEnvironment(theme.withUpdatedColors(darkPalette))?.context
        view.withMenu(options, body)
    }

    static func runInAppTheme(in view: LoomView, event: PlatformInputEvent, anchor: PlatformHost, _ body: () -> Void) {
        var options = LoomMenuOptions(event: event, anchor: anchor)
        options.presentation = theme.colors
        options.context = InputDataUIHooks.shared.loomEnvironment(theme)?.context
        view.withMenu(options, body)
    }

    static func event(at anchor: PlatformHost) -> PlatformInputEvent? {
        if let current = Platform.current.input.currentEvent, current.hostWindow === anchor.hostWindow {
            return current
        }
        return anchor.centeredMenuEvent()
    }
}
