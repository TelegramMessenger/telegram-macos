import FeatureNavigation
import TelegramContext
import InputDataUI

final class WidgetStickers: LoomBoundLibrary {
    private let context: any AccountContextProtocol
    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        self.context = context
    }
    func attach(_ screen: LoomScreenController) {
        screen.onPublish = { [context, weak screen] name in
            context.showStickerPacks([.stickers(.name(name.text))]) { [weak screen] in _ = screen?.handle("packAdded", [name]) }
        }
    }
}
