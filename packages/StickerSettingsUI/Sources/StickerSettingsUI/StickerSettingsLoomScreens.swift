import Foundation
import InputDataUI
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore

public enum StickerSettingsPackPreviewSource : Hashable {
    case stickers(StickerPackReference)
    case emoji(StickerPackReference)
}

public extension AppAction where Input == (PeerId?, [StickerSettingsPackPreviewSource]), Output == ModalViewController? {
    static var stickerSettingsMakeStickerPackPreview: Self { .init("stickerSettings.makeStickerPackPreview") }
}

public extension AppAction where Input == Void, Output == Void {
    static var stickerSettingsOpenStickersBot: Self { .init("stickerSettings.openStickersBot") }
}

public enum StickerSettingsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("stickers.archived", bundle: .module) { context, arguments in
            ArchivedStickerPacksLoomLibrary.make(
                context: context,
                archived: arguments.native("archived", as: [ArchivedStickerPackItem].self),
                updatedPacks: arguments.native("updatedPacks", as: (([ArchivedStickerPackItem]?) -> Void).self)
            )
        }
        LoomScreenRegistry.register("stickers.customEmoji", bundle: .module) { context, _ in
            CustomEmojiLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("stickers.featured", bundle: .module) { context, _ in
            FeaturedStickerPacksLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("stickers.installed", bundle: .module) { context, _ in
            InstalledStickerPacksLoomLibrary.make(context: context)
        }
    }
}
