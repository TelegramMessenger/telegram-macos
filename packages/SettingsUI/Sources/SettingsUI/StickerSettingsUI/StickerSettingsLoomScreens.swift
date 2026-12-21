import InputDataUI

public enum StickerSettingsLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("stickers.archived", bundle: .module)
        LoomScreenRegistry.register("stickers.customEmoji", bundle: .module)
        LoomScreenRegistry.register("stickers.featured", bundle: .module)
        LoomScreenRegistry.register("stickers.installed", bundle: .module)
    }
}
