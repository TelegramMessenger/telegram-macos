import ColorPalette
import InputDataUI
import LoomApp; import Colors
import SwiftSignalKit
import TelegramContext
import TelegramTheme

func showAccentPicker(context: any AccountContextProtocol, updateColor: @escaping (PaletteAccentColor) -> Void) {
    let preview = AppearancePreviewRows(context: context, sampleAuthor: true)
    var base = theme, draftAccent: PaletteAccentColor?, revision = 0
    var presentation = base
    preview.update(presentation: presentation)

    func palette() -> Value {
        let colors = presentation.colors, skins = TelegramSkins.shared
        return [
            "ready": true, "bubbled": .bool(presentation.bubbled),
            "supportsTransparentFontDrawing": .bool(System.supportsTransparentFontDrawing && !skins.variants.contains { $0.name == colors.name }),
            "revision": .int(revision), "backdrop": .int(Int(presentation.colors.chatBackground.argb)), "accent": AccentTint.components(skins.accent(of: colors)),
            "outgoing": .list(colors.bubbleBackground_outgoing.map(AccentTint.components)),
            "palette": [
                "background": AccentTint.hex(colors.background), "border": AccentTint.hex(colors.border),
                "text": AccentTint.hex(colors.text), "listGrayText": AccentTint.hex(colors.listGrayText),
                "grayBackground": AccentTint.hex(colors.grayBackground)
            ]
        ]
    }

    let configuration = preview.configuration
    guard let media = configuration.media, let measure = configuration.mediaMeasure,
          let modal = LoomScreens.modal("settings.accent_color", context: context, state: ["data": palette()], native: ["media": media, "mediaMeasure": measure]) else { return }
    modal.screen.modalBottomInset = 0
    let refresh = { [weak modal] in
        presentation = draftAccent.map { base.withUpdatedColors(TelegramSkins.shared.tinted(base.colors, accent: $0.accent) ?? base.colors.withoutAccentColor().withAccentColor($0, disableTint: false)) } ?? base
        preview.update(presentation: presentation)
        modal?.screen.set("data", palette())
    }
    let appearance = (appearanceSignal |> deliverOnMainQueue).start(next: { appearance in
        guard appearance.presentation !== base else { return }
        (base, revision) = (appearance.presentation, revision + 1)
        refresh()
    })
    let onDeinit = modal.onDeinit
    modal.onDeinit = {
        appearance.dispose()
        onDeinit?()
    }
    modal.screen.onPublish = { value in
        let colors = presentation.colors
        if value == .string("save") {
            updateColor(PaletteAccentColor(TelegramSkins.shared.accent(of: colors), colors.bubbleBackground_outgoing))
        } else if let draft = value.asList, draft.count == 2, let components = draft[1].asList,
                  let accent = AccentTint.accent(colors, messages: draft[0].isTruthy, components: components) {
            draftAccent = accent
            refresh()
        }
    }
    LoomScreens.present(modal, for: context.window)
}
