import Cocoa
import ColorPalette
import TelegramTheme
import TGUIKit

var walletClassicAccent: NSColor {
    return walletDefaultAccent(for: theme.colors)
}

func walletGramColor(for palette: ColorPalette) -> NSColor {
    return NSColor(rgb: palette.isDark ? 0x30A1F5 : 0x0088ff)
}

func walletDefaultAccent(for palette: ColorPalette) -> NSColor {
    if palette.parent == .nightAccent {
        return nightAccentPalette.accent
    }
    return palette.isDark ? darkPalette.accent : dayClassicPalette.accent
}

var walletModalTheme: ModalViewController.Theme {
    return ModalViewController.Theme(accent: walletClassicAccent)
}

func walletAlertPalette(_ palette: ColorPalette) -> ColorPalette {
    return palette.withAccentColor(PaletteAccentColor(walletDefaultAccent(for: palette)), disableTint: true)
}

public var walletAlertPresentation: TelegramPresentationTheme {
    return theme.withUpdatedColors(walletAlertPalette(theme.colors))
}
