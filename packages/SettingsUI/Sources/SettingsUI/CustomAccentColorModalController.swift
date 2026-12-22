import ColorPalette
import InputDataUI
import LoomCore
import LoomUI; import Colors
import TelegramContext
import TelegramTheme

func showAccentPicker(context: any AccountContextProtocol, updateColor: @escaping (PaletteAccentColor) -> Void) {
    let preview = AppearancePreviewRows(context: context, sampleAuthor: true)
    var presentation = theme
    let backdrop = presentation.colors.chatBackground.argb
    preview.update(presentation: presentation)

    func palette() -> Value {
        let colors = presentation.colors
        return [
            "ready": true, "bubbled": .bool(presentation.bubbled),
            "supportsTransparentFontDrawing": .bool(System.supportsTransparentFontDrawing),
            "backdrop": .int(Int(backdrop)), "accent": AccentTint.components(colors.accent),
            "outgoing": .list(colors.bubbleBackground_outgoing.map(AccentTint.components)),
            "palette": [
                "background": AccentTint.hex(colors.background), "border": AccentTint.hex(colors.border),
                "text": AccentTint.hex(colors.text), "listGrayText": AccentTint.hex(colors.listGrayText),
                "grayBackground": AccentTint.hex(colors.grayBackground)
            ]
        ]
    }

    guard let modal = LoomScreens.modal("settings.accent_color", context: context, state: ["data": palette()], native: ["media": preview.media, "mediaMeasure": preview.measure]) else { return }
    modal.screen.modalBottomInset = 0
    modal.screen.onPublish = { [weak modal] value in
        let colors = presentation.colors
        if value == .string("save") {
            updateColor(PaletteAccentColor(colors.accent, colors.bubbleBackground_outgoing))
        } else if let draft = value.asList, draft.count == 2, let components = draft[1].asList,
                  let accent = AccentTint.accent(colors, messages: draft[0].isTruthy, components: components) {
            presentation = presentation.withUpdatedColors(colors.withoutAccentColor().withAccentColor(accent, disableTint: false))
            preview.update(presentation: presentation)
            modal?.updateLocalizationAndTheme(theme: presentation)
            modal?.screen.set("data", palette())
        }
    }
    LoomScreens.present(modal, for: context.window)
}
