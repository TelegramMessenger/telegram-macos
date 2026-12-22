import Foundation
import ColorPalette
import TelegramTheme
import PlatformServices
import InputDataUI

var walletClassicAccent: PlatformColor {
    return walletDefaultAccent(for: theme.colors)
}

public func walletResourceURL(_ name: String, withExtension ext: String) -> URL? {
    return Bundle.module.url(forResource: name, withExtension: ext)
}

public func walletDefaultAccent(for palette: ColorPalette) -> PlatformColor {
    if palette.parent == .nightAccent {
        return nightAccentPalette.accent
    }
    return palette.isDark ? darkPalette.accent : dayClassicPalette.accent
}

var walletModalTheme: ModalTheme {
    return ModalTheme(accent: walletClassicAccent)
}

func walletAlertPalette(_ palette: ColorPalette) -> ColorPalette {
    return palette.withAccentColor(PaletteAccentColor(walletDefaultAccent(for: palette)), disableTint: true)
}

var walletAlertPresentation: TelegramPresentationTheme {
    return theme.withUpdatedColors(walletAlertPalette(theme.colors))
}
