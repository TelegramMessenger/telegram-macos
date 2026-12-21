import AppKit
import ColorPalette
import InputDataUI
import LoomUI
import TelegramTheme
import LoomAppKit

enum GalleryMenuPresentation {
    static func run(in view: LoomView, event: NSEvent, anchor: NSView, betterInside: Bool = false, _ body: () -> Void) {
        run(in: view, options: LoomMenuOptions(event: event, anchor: anchor, betterInside: betterInside), body)
    }

    static func run(in view: LoomView, options: LoomMenuOptions, _ body: () -> Void) {
        var options = options
        options.presentation = darkPalette
        options.context = InputDataUIHooks.shared.loomEnvironment(theme.withUpdatedColors(darkPalette))?.context
        view.withMenu(options, body)
    }

    static func runInAppTheme(in view: LoomView, event: NSEvent, anchor: NSView, _ body: () -> Void) {
        var options = LoomMenuOptions(event: event, anchor: anchor)
        options.presentation = theme.colors
        options.context = InputDataUIHooks.shared.loomEnvironment(theme)?.context
        view.withMenu(options, body)
    }

    static func event(at anchor: NSView) -> NSEvent? {
        if let current = Platform.current.input.nativeEvent, current.window === anchor.window {
            return current
        }
        guard let window = anchor.window else { return nil }
        return NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: anchor.convert(NSPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )
    }
}
