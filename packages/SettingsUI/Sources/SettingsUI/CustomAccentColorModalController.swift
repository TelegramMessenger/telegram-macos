import Cocoa
import TGUIKit
import ColorPalette
import TelegramContext
import InputDataUI
import LoomCore

public func CustomAccentColorModalController(context: any AccountContextProtocol, updateColor: @escaping (PaletteAccentColor) -> Void) -> ModalViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let content = CustomAccentColorLoomLibrary.make(context: context, updateColor: updateColor)
    let accentEnvironment = environment.derived {
        var local = environment.refreshTheme()
        let colors = content.session.presentation.colors
        local.theme.colors["accentModalBackground"] = local.theme.colors["card"]
        local.theme.colors["card"] = colors.background.cgColor
        local.theme.colors["separator"] = colors.border.cgColor
        local.theme.colors["text"] = colors.text.cgColor
        local.theme.colors["listGray"] = colors.listGrayText.cgColor
        local.theme.colors["accentStrip"] = colors.grayBackground.cgColor
        return local
    }
    return LoomScreens.make(settingsLoomScreen("settings.accent_color"), environment: accentEnvironment, account: context, libraries: content.libraries, media: content.media, mediaMeasure: content.measure, modal: { screen, defaultInteractions, size in
        let session = content.session
        let interactions = ModalInteractions(acceptTitle: screen.localize("Modal.Set"), accept: { [weak screen] in
            screen?.handle("primary")
        }, height: defaultInteractions?.height ?? 50, customTheme: { .init(presentation: session.presentation) })
        interactions.shadowAsContentMask = false
        interactions.showsShadow = false
        let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
        screen.modalBottomInset = 0
        session.modal = modal
        return modal
    }) as? ModalViewController
}
