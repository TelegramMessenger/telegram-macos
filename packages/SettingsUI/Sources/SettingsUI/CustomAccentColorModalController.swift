import ColorPalette
import InputDataUI
import LoomCore
import LoomUI; import Colors
import SwiftSignalKit
import TelegramContext
import TelegramTheme

func showAccentPicker(context: any AccountContextProtocol, updateColor: @escaping (PaletteAccentColor) -> Void) {
    let preview = AppearancePreviewRows(context: context, sampleAuthor: true)
    var basePresentation = theme
    var presentation = basePresentation
    var draftAccent: PaletteAccentColor?
    var revision = 0
    preview.update(presentation: presentation)

    func palette() -> Value {
        let colors = presentation.colors
        return [
            "ready": true, "bubbled": .bool(presentation.bubbled),
            "supportsTransparentFontDrawing": .bool(System.supportsTransparentFontDrawing),
            "revision": .int(revision),
            "backdrop": .int(Int(presentation.colors.chatBackground.argb)), "accent": AccentTint.components(colors.accent),
            "outgoing": .list(colors.bubbleBackground_outgoing.map(AccentTint.components)),
            "palette": [
                "background": AccentTint.hex(colors.background), "border": AccentTint.hex(colors.border),
                "text": AccentTint.hex(colors.text), "listGrayText": AccentTint.hex(colors.listGrayText),
                "grayBackground": AccentTint.hex(colors.grayBackground)
            ]
        ]
    }

    func apply(_ base: TelegramPresentationTheme, _ accent: PaletteAccentColor?) -> TelegramPresentationTheme {
        guard let accent else { return base }
        return base.withUpdatedColors(base.colors.withoutAccentColor().withAccentColor(accent, disableTint: false))
    }

    guard let modal = LoomScreens.modal("settings.accent_color", context: context, state: ["data": palette()], native: ["media": preview.media, "mediaMeasure": preview.measure]) else { return }
    modal.screen.modalBottomInset = 0
    let appearanceDisposable = (appearanceSignal |> deliverOnMainQueue).start(next: { [weak modal] appearance in
        guard appearance.presentation !== basePresentation else { return }
        basePresentation = appearance.presentation
        presentation = apply(basePresentation, draftAccent)
        revision += 1
        preview.update(presentation: presentation)
        modal?.screen.set("data", palette())
    })
    let previousDeinit = modal.onDeinit
    modal.onDeinit = {
        appearanceDisposable.dispose()
        previousDeinit?()
    }
    modal.screen.onPublish = { [weak modal] value in
        let colors = presentation.colors
        if value == .string("save") {
            updateColor(PaletteAccentColor(colors.accent, colors.bubbleBackground_outgoing))
        } else if let draft = value.asList, draft.count == 2, let components = draft[1].asList,
                  let accent = AccentTint.accent(colors, messages: draft[0].isTruthy, components: components) {
            draftAccent = accent
            presentation = apply(basePresentation, accent)
            preview.update(presentation: presentation)
            modal?.screen.set("data", palette())
        }
    }
    LoomScreens.present(modal, for: context.window)
}
