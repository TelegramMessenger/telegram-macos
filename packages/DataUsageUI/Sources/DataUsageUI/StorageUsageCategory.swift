import Cocoa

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
    public var color: NSColor {
        switch self {
        case .photos:
            return NSColor(rgb: 0x5AC8FA)
        case .videos:
            return NSColor(rgb: 0x3478F6)
        case .files:
            return NSColor(rgb: 0x34C759)
        case .music:
            return NSColor(rgb: 0xFF2D55)
        case .other:
            return NSColor(rgb: 0xC4C4C6)
        case .stickers:
            return NSColor(rgb: 0x5856D6)
        case .avatars:
            return NSColor(rgb: 0xAF52DE)
        case .misc:
            return NSColor(rgb: 0xFF9500)
        case .stories:
            return NSColor(rgb: 0x3478F6)
        }
    }
}
