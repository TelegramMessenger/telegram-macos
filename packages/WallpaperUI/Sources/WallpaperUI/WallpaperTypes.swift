import Cocoa
import Postbox
import TelegramCore

public enum WallpaperColorSelectMode: Equatable {
    case single(NSColor)
    case gradient([NSColor], Int, Int32?)

    public var colors: [NSColor] {
        switch self {
        case let .single(color):
            return [color]
        case let .gradient(colors, _, _):
            return colors
        }
    }

    public var rotation: Int32? {
        switch self {
        case .single:
            return nil
        case let .gradient(_, _, rotation):
            return rotation
        }
    }

    public func withRemovedColor(_ index: Int) -> WallpaperColorSelectMode {
        switch self {
        case .single:
            return self
        case let .gradient(colors, selected, rotation):
            var colors = colors
            if colors.count == 1 {
                return .gradient(colors, 0, rotation)
            }
            colors.remove(at: index)
            return .gradient(colors, min(selected, colors.count - 1), rotation)
        }
    }

    public func withAddedColor(_ color: NSColor, at index: Int) -> WallpaperColorSelectMode {
        switch self {
        case let .single(current):
            return .gradient([current, color], 1, nil)
        case let .gradient(colors, _, rotation):
            var colors = colors
            colors.insert(color, at: index)
            return .gradient(colors, index + 1, rotation)
        }
    }

    public func withUpdatedColor(_ color: NSColor) -> WallpaperColorSelectMode {
        switch self {
        case .single:
            return .single(color)
        case let .gradient(colors, index, rotation):
            var colors = colors
            colors[index] = color
            return .gradient(colors, index, rotation)
        }
    }

    public func withUpdatedIndex(_ index: Int) -> WallpaperColorSelectMode {
        switch self {
        case let .single(current):
            return .single(current)
        case let .gradient(colors, _, rotation):
            return .gradient(colors, index, rotation)
        }
    }
}

public enum WallpaperSource {
    case link(TelegramWallpaper)
    case chat(Peer, TelegramWallpaper?)
    case message(MessageId, TelegramWallpaper?)
    case gallery(TelegramWallpaper)
    case none
    case custom(TelegramWallpaper?)

    public var peerId: PeerId? {
        switch self {
        case let .chat(peer, _):
            return peer.id
        case let .message(messageId, _):
            return messageId.peerId
        default:
            return nil
        }
    }

    var keepsImageAspect: Bool {
        switch self {
        case .none, .gallery, .link:
            return true
        case .chat, .message, .custom:
            return false
        }
    }

    public func withWallpaper(_ wallpaper: TelegramWallpaper) -> WallpaperSource {
        switch self {
        case .none:
            return .gallery(wallpaper)
        case let .message(messageId, _):
            return .message(messageId, wallpaper)
        case let .chat(peerId, _):
            return .chat(peerId, wallpaper)
        case .gallery:
            return .gallery(wallpaper)
        case .link:
            return .link(wallpaper)
        case .custom:
            return .custom(wallpaper)
        }
    }
}
