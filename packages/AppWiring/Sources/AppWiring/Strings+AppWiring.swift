import Foundation
import Localization

enum L {
    enum chatReaction {
        static var starsDisabled: String { Localization.translate(key: "ChatReaction.StarsDisabled", hash: 0x08d664cd9b305e27) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum lockdown {
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
    }

    enum peer {
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
    }

    enum peerInfo {
        static var confirmClear: String { Localization.translate(key: "PeerInfo.Confirm.Clear", hash: 0xa31e99ee9dfc7abf) }
    }
}
