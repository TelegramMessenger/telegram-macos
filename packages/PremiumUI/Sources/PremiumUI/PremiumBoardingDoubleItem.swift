import Cocoa
import TGUIKit

public enum PremiumBoardingDoubleItem {
    case channels
    case pinnedChats
    case publicLinks
    case savedGifs
    case favoriteStickers
    case bio
    case captions
    case folders
    case chatsInFolder
    case accounts
    
    public static var all: [PremiumBoardingDoubleItem] {
        return [.channels,
                .pinnedChats,
                .publicLinks,
                .savedGifs,
                .favoriteStickers,
                .bio,
                .captions,
                .folders,
                .chatsInFolder,
                .accounts]
    }
    
    public var color: NSColor {
        switch self {
        case .channels:
            return NSColor(rgb: 0x5ba0ff)
        case .pinnedChats:
            return NSColor(rgb: 0x798aff)
        case .publicLinks:
            return NSColor(rgb: 0x9377ff)
        case .savedGifs:
            return NSColor(rgb: 0xac64f3)
        case .favoriteStickers:
            return NSColor(rgb: 0xc456ae)
        case .bio:
            return NSColor(rgb: 0xcf579a)
        case .captions:
            return NSColor(rgb: 0xdb5887)
        case .folders:
            return NSColor(rgb: 0xdb496f)
        case .chatsInFolder:
            return NSColor(rgb: 0xe95d44)
        case .accounts:
            return NSColor(rgb: 0xf2822a)
        }
    }
}
