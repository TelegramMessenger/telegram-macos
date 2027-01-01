import Foundation
import PlatformServices

public enum StorageUsageCategory: Int32, CaseIterable {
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
        let rgb: UInt32
        switch self {
        case .photos:
            rgb = 0x5AC8FA
        case .videos:
            rgb = 0x3478F6
        case .files:
            rgb = 0x34C759
        case .music:
            rgb = 0xFF2D55
        case .other:
            rgb = 0xC4C4C6
        case .stickers:
            rgb = 0x5856D6
        case .avatars:
            rgb = 0xAF52DE
        case .misc:
            rgb = 0xFF9500
        case .stories:
            rgb = 0x3478F6
        }
        return PlatformColor(red: CGFloat((rgb >> 16) & 0xff) / 255, green: CGFloat((rgb >> 8) & 0xff) / 255, blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
    }
}
