import Cocoa
import ColorPalette
import ThemeSettings
import TelegramTheme
import LoomAppKit; import Colors

func generateThemePreview(for palette: ColorPalette, wallpaper: Wallpaper, backgroundMode: TableBackgroundMode) -> CGImage {
    return renderThemePreview(for: palette, wallpaper: wallpaper, backgroundMode: backgroundMode) { TelegramThemeHooks.shared.image($0) }
}

func generateSyntaxThemeParams(_ presentationTheme: TelegramPresentationTheme, bubbled: Bool, isIncoming: Bool) -> [String: PlatformColor] {
    let adjust: (PlatformColor) -> PlatformColor = presentationTheme.colors.isDark ? { $0.lighter(amount: 0.05) } : { $0.darker(amount: 0.15) }
    let textColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).text)
    let grayColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).grayText)
    let redColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).redUI)
    let greenColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).greenUI)
    let blueColor = adjust(presentationTheme.chat.bubble(isIncoming, bubbled).link)
    let purpleColor = presentationTheme.colors.isDark ? adjust(presentationTheme.colors.peerAvatarVioletTop) : blueColor.darker(amount: 0.15)
    return [
        "comment": grayColor,
        "block-comment": grayColor,
        "prolog": grayColor,
        "doctype": grayColor,
        "cdata": grayColor,
        "punctuation": grayColor,
        "property": purpleColor,
        "tag": greenColor,
        "boolean": greenColor,
        "number": greenColor,
        "constant": redColor,
        "symbol": redColor,
        "deleted": redColor,
        "selector": redColor,
        "attr-name": redColor,
        "string": textColor,
        "char": purpleColor,
        "builtin": textColor,
        "inserted": greenColor,
        "operator": blueColor,
        "entity": blueColor,
        "url": blueColor,
        "atrule": textColor,
        "attr-value": blueColor,
        "keyword": blueColor,
        "function-definition": greenColor,
        "class-name": redColor
    ]
}
