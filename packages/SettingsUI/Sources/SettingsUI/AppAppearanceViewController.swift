import Cocoa
import TGUIKit
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore

public enum ThemeSettingsEntryTag: String, ItemListItemTag {
    case fontSize = "theme_text_size"
    case theme = "theme_list"
    case autoNight = "theme_auto_night"
    case chatMode = "theme_chat_mode"
    case accentColor = "theme_accent_list"

    public func isEqual(to other: ItemListItemTag) -> Bool {
        return (other as? ThemeSettingsEntryTag) == self
    }
}

public func AppAppearanceViewController(context: any AccountContextProtocol, focusOnItemTag: ThemeSettingsEntryTag? = nil) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let library = AppAppearanceLoomLibrary.make(context: context)
    return LoomScreens.make(settingsLoomScreen("settings.appearance"), environment: environment, account: context, state: ["focus": .string(focusOnItemTag?.rawValue ?? "")], libraries: library.libraries, media: library.media, mediaMeasure: library.measure, images: library.images)
}
