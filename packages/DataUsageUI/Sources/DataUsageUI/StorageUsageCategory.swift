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
    public var colorRGB: UInt32 {
        switch self {
        case .photos:
            return 0x5AC8FA
        case .videos:
            return 0x3478F6
        case .files:
            return 0x34C759
        case .music:
            return 0xFF2D55
        case .other:
            return 0xC4C4C6
        case .stickers:
            return 0x5856D6
        case .avatars:
            return 0xAF52DE
        case .misc:
            return 0xFF9500
        case .stories:
            return 0x3478F6
        }
    }
}
