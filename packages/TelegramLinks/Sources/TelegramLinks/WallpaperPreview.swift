import AppKit
import Colors
import TelegramCore

public enum WallpaperPreview {
    case color(NSColor)
    case slug(String, WallpaperSettings)
    case gradient(Int64?, [NSColor], WallpaperSettings)
}

public extension ParsedWallpaperLink {
    var wallpaperPreview: WallpaperPreview {
        switch self {
        case let .slug(slug, settings):
            return .slug(slug, settings)
        case let .gradient(id, colors, settings):
            return .gradient(id, colors.map { NSColor(argb: $0) }, settings)
        }
    }
}
