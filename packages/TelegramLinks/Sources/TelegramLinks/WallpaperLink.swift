import Foundation
import TelegramCore

public enum ParsedWallpaperLink {
    case slug(String, WallpaperSettings)
    case gradient(Int64?, [UInt32], WallpaperSettings)
}
