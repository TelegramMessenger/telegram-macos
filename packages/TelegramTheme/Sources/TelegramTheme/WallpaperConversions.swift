import Cocoa
import TelegramCore
import Postbox
import ColorPalette
import LoomAppKit; import Colors
import ThemeSettings

public extension TelegramBaseTheme {
    var palette: ColorPalette {
        switch self {
        case .classic: return dayClassicPalette
        case .day: return whitePalette
        case .night, .tinted: return nightAccentPalette
        }
    }
}

public extension TelegramThemeSettings {
    var palette: ColorPalette {
        return baseTheme.palette.withAccentColor(accent)
    }

    var accent: PaletteAccentColor {
        let messages = messageColors.map { NSColor(rgb: UInt32(bitPattern: $0)) }
        return PaletteAccentColor(NSColor(rgb: UInt32(bitPattern: accentColor)), messages)
    }

    var background: TelegramWallpaper? {
        return wallpaper ?? (baseTheme == .classic ? .builtin(WallpaperSettings()) : nil)
    }
}

public extension TelegramWallpaper {
    func uiWallpaper(_ gift: StarGift.UniqueGift? = nil) -> Wallpaper {
        return Wallpaper(self, gift: gift)
    }
}

public extension Wallpaper {
    var cloudWallpaper: TelegramWallpaper? {
        switch self {
        case .builtin:
            return .builtin(WallpaperSettings())
        case let .color(color):
            return .color(color)
        case let .gradient(id, colors, rotation):
            return .gradient(.init(id: id, colors: colors, settings: WallpaperSettings(rotation: rotation)))
        case let .file(slug, file, settings, isPattern, _):
            return cloudFileWallpaper(slug: slug, file: file, settings: settings, isPattern: isPattern)
        case let .image(representations, settings):
            let last = representations.last!
            let id = (last.resource as? LocalFileMediaResource)?.fileId ?? 0
            let file = TelegramMediaFile(
                fileId: MediaId(namespace: 0, id: id), partialReference: nil, resource: last.resource,
                previewRepresentations: representations, videoThumbnails: [], immediateThumbnailData: nil,
                mimeType: "image/jpeg", size: nil, attributes: [.ImageSize(size: last.dimensions)], alternativeRepresentations: []
            )
            return cloudFileWallpaper(slug: "", file: file, settings: settings, isPattern: false)
        default:
            return nil
        }
    }
}

private func cloudFileWallpaper(slug: String, file: TelegramMediaFile, settings: WallpaperSettings, isPattern: Bool) -> TelegramWallpaper {
    return .file(.init(id: file.fileId.id, accessHash: 0, isCreator: true, isDefault: false, isPattern: isPattern,
                       isDark: false, slug: slug, file: file, settings: settings))
}
