import ColorPalette
import InputDataUI
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

public extension AppAction where Input == (TelegramTheme, ColorPalette?, Bool), Output == Signal<Never, Void> {
    static var widgetDownloadAndApplyCloudTheme: Self { .init("widget.downloadAndApplyCloudTheme") }
}

public extension AppAction where Input == (String, () -> Void), Output == Void {
    static var widgetShowStickerPackPreview: Self { .init("widget.showStickerPackPreview") }
}

public extension AppAction where Input == Void, Output == Void {
    static var widgetOpenAppearance: Self { .init("widget.openAppearance") }
    static var widgetOpenQuickSwitcher: Self { .init("widget.openQuickSwitcher") }
}

public extension AppAction where Input == (Bool, ColorPalette, ThemeSource), Output == Signal<TransformImageResult, NoError> {
    static var widgetThemeAppearanceThumb: Self { .init("widget.themeAppearanceThumb") }
}

public enum WidgetLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("widget.hiddenspace", bundle: .module) { _, arguments in
            guard let card = arguments.native("card", as: WidgetHiddenSpaceCard.self) else {
                return nil
            }
            return WidgetHiddenSpaceLoomLibrary.make(card: card)
        }
    }
}
