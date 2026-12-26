import Postbox
import TelegramCore
import ThemeSettings

public enum WallpaperSource {
    case link(TelegramWallpaper)
    case chat(Peer, TelegramWallpaper?)
    case message(MessageId, TelegramWallpaper?)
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
        if case var .file(file) = original, file.slug == slug {
            file.settings = settings
            return .file(file)
        }
        return wallpaper.cloudWallpaper
    }

    public func withWallpaper(_ wallpaper: TelegramWallpaper) -> WallpaperSource {
        switch self {
        case .none: return .gallery(wallpaper)
        case let .message(messageId, _): return .message(messageId, wallpaper)
        case let .chat(peerId, _): return .chat(peerId, wallpaper)
        case .gallery: return .gallery(wallpaper)
        case .link: return .link(wallpaper)
        case .custom: return .custom(wallpaper)
        }
    }
}
