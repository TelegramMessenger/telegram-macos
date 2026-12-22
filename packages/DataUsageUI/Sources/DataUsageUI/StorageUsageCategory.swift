import Colors; import Foundation

public enum StorageUsageCategory: Int32 {
    case photos
    case videos
    case files
    case music
    case other
    case stickers
    case avatars
    case misc
    case stories
    public var color: PlatformColor {
        switch self {
        case .photos:
            return PlatformColor(rgb: 0x5AC8FA)
        case .videos:
            return PlatformColor(rgb: 0x3478F6)
        case .files:
            return PlatformColor(rgb: 0x34C759)
        case .music:
            return PlatformColor(rgb: 0xFF2D55)
        case .other:
            return PlatformColor(rgb: 0xC4C4C6)
        case .stickers:
            return PlatformColor(rgb: 0x5856D6)
        case .avatars:
            return PlatformColor(rgb: 0xAF52DE)
        case .misc:
            return PlatformColor(rgb: 0xFF9500)
        case .stories:
            return PlatformColor(rgb: 0x3478F6)
        }
    }
}
