import TelegramContext
import InputDataUI

public extension AppAction where Input == (String, () -> Void), Output == Void {
    static var widgetShowStickerPackPreview: Self { .init("widget.showStickerPackPreview") }
}

public enum WidgetLoomScreens {
    public static func register() {
        for (id, section) in [("widget.appicon", "dock"), ("widget.appearance", "defaults")] {
            LoomScreenRegistry.registerScreen(id, bundle: .module, requiresAccount: true) { _, arguments in
                LoomScreens.configuration("settings.appearance", account: arguments.context, native: ["themeSection": section])
            }
        }
        LoomScreenRegistry.registerScreen("widget.stickers", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            return LoomScreenConfiguration(configure: { controller in
                guard let screen = controller as? LoomScreenController else { return }
                screen.onPublish = { [weak screen] name in
                    AppActions.perform(.widgetShowStickerPackPreview, context, (name.text, { [weak screen] in _ = screen?.handle("packAdded", [name]) }))
                }
            })
        }
        LoomScreenRegistry.register("widget.recentpeers", bundle: .module)
        LoomScreenRegistry.register("widget.hiddenspace", bundle: .module)
    }
}
