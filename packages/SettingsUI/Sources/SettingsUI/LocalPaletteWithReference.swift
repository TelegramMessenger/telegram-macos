import ColorPalette
import TelegramCore

public struct LocalPaletteWithReference {
    public let palette: ColorPalette
    public let cloud: TelegramTheme?
    public init(palette: ColorPalette, cloud: TelegramTheme?) {
        self.palette = palette
        self.cloud = cloud
    }
    public func withAccentColor(_ color: PaletteAccentColor) -> LocalPaletteWithReference {
        return LocalPaletteWithReference(palette: self.palette.withAccentColor(color), cloud: self.cloud)
    }
}
