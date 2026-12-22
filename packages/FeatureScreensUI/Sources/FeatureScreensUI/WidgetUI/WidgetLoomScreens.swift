import TelegramContext
import InputDataUI

public extension AppAction where Input == (String, () -> Void), Output == Void {
    static var widgetShowStickerPackPreview: Self { .init("widget.showStickerPackPreview") }
}

final class WidgetStickers: LoomBoundLibrary {
    private let context: any AccountContextProtocol
    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }
    func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [context, weak screen] name in
            AppActions.perform(.widgetShowStickerPackPreview, context, (name.text, { [weak screen] in _ = screen?.handle("packAdded", [name]) }))
        }
    }
}
