import Foundation
import Localization

enum L {
    enum accountSettings {
        static var addAccount: String { Localization.translate(key: "AccountSettings.AddAccount", hash: 0xce6c9f7330ac290f) }
    }

    enum peer {
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
    }

    enum quickSwitcher {
        static var description: String { Localization.translate(key: "QuickSwitcher.Description", hash: 0x0a8c1aab7018048d) }
        static var popular: String { Localization.translate(key: "QuickSwitcher.Popular", hash: 0x79ca0630bd4da784) }
        static var recently: String { Localization.translate(key: "QuickSwitcher.Recently", hash: 0x84c76ba9771386ea) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum voiceOver {
        static var altTabRecentChats: String { Localization.translate(key: "VoiceOver.AltTab.RecentChats", hash: 0x3132e5c0b66efa51) }
    }
}
