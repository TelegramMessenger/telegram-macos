import Foundation
import TelegramCore
import Postbox
import ColorPalette
import ApiCredentials
import LoomAppKit; import FoundationUtils; import Colors

extension WallpaperSettings {
    public var stringValue: String {
        var value = colors.count == 2 ? "ctop\(colors[0])cbottom\(colors[1])" : ""
        if let rotation {
            value += "rotation\(rotation)"
        }
        if blur {
            value += "blur"
        }
        return value
    }
}

func wallpaperPath(_ resource: TelegramMediaResource, palette: ColorPalette = theme.colors, settings: WallpaperSettings, gift: StarGift.UniqueGift? = nil) -> String {
    let directory = ApiEnvironment.containerURL!.appendingPathComponent("Wallpapers").path
    let suffix = gift.map { "-" + $0.slug } ?? ""
    return "\(directory)/\(resource.id.stringRepresentation)\(settings.stringValue)_isDark__\(palette.isDark ? 1 : 0)\(suffix).png"
}
