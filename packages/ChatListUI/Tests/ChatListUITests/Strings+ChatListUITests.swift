import Foundation
import Localization

enum L {
    enum chatList {
        static var contextMaskAsRead: String { Localization.translate(key: "ChatList.Context.MaskAsRead", hash: 0xfdfeeb2037aa0391) }
        static var contextMaskAsUnread: String { Localization.translate(key: "ChatList.Context.MaskAsUnread", hash: 0x36e107b4eb0da184) }
        static var contextMute: String { Localization.translate(key: "ChatList.Context.Mute", hash: 0xbbe7c0116b638bd0) }
        static var contextPin: String { Localization.translate(key: "ChatList.Context.Pin", hash: 0xa6c9afe024ff50e6) }
        static var contextUnmute: String { Localization.translate(key: "ChatList.Context.Unmute", hash: 0x532aefe523b7a080) }
        static var contextUnpin: String { Localization.translate(key: "ChatList.Context.Unpin", hash: 0xc341becbcf34818c) }
        static var filterAddToFolder: String { Localization.translate(key: "ChatList.Filter.AddToFolder", hash: 0xdf843eda176a8262) }
    }

    enum exportedInvitation {
        static var contextOpenProfile: String { Localization.translate(key: "ExportedInvitation.Context.OpenProfile", hash: 0x52b5bab25cbc280d) }
    }

    enum search {
        static var popularDelete: String { Localization.translate(key: "Search.Popular.Delete", hash: 0x68ca0e7ee0498186) }
        static var removeFromRecent: String { Localization.translate(key: "Search.RemoveFromRecent", hash: 0x7c8f66fc6e0372d1) }
    }
}
