import TelegramCore
import ThemeSettings

public enum WallpaperSource {
    case link(TelegramWallpaper)
    case chat(EnginePeer)
    case message(EngineMessage.Id)
    case gallery(TelegramWallpaper)
    case none
    case custom(TelegramWallpaper?)

    public var keepsImageAspect: Bool {
        switch self {
        case .none, .gallery, .link: return true
        case .chat, .message, .custom: return false
        }
    }

    public func cloudWallpaperToInstall(_ wallpaper: Wallpaper) -> TelegramWallpaper? {
        let original: TelegramWallpaper
        switch self {
        case let .gallery(value), let .link(value): original = value
        default: return nil
        }
        guard case let .file(slug, _, settings, _, _) = wallpaper, !slug.isEmpty else { return nil }
        if case let .file(file) = original, file.slug == slug { return original.withUpdatedSettings(settings) }
        return wallpaper.cloudWallpaper
    }
}
