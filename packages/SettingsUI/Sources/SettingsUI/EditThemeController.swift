import InputDataUI
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme

public func EditThemeController(context: any AccountContextProtocol, telegramTheme: TelegramTheme, presentation: TelegramPresentationTheme) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let editor = EditThemeLoomLibrary.make(context: context, telegramTheme: telegramTheme, presentation: presentation, environment: environment)
    return LoomScreens.make(
        .bundled(id: "appearance.edittheme", bundle: .module), environment: editor.environment, account: context,
        libraries: editor.libraries, media: editor.media, mediaMeasure: editor.measure
    ) as? ModalViewController
}
