import Foundation
import Localization

enum L {
    enum chat {
        static var messageDeleteForAll: String { Localization.translate(key: "Chat.Message.DeleteForAll", hash: 0x4fb2d4e6d24e810e) }
        static func messageDeleteForMeAndPerson(_ p1: String) -> String { Localization.translate(key: "Chat.Message.DeleteForMeAndPerson", hash: 0x90c44c9fcff1f2ae, [p1]) }
    }

    enum confirm {
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum inApp {
        static var linksOpenLink: String { Localization.translate(key: "InApp.Links.OpenLink", hash: 0x78e2a747e716508c) }
        static var linksOpenLinkTitle: String { Localization.translate(key: "InApp.Links.OpenLinkTitle", hash: 0xeb10e8cc5797b9c2) }
    }

    enum lockdown {
        static var blockedBots: String { Localization.translate(key: "Lockdown.Blocked.Bots", hash: 0xf851775695ed014c) }
        static var blockedDestructiveActions: String { Localization.translate(key: "Lockdown.Blocked.DestructiveActions", hash: 0x1b0a53df01adf11b) }
        static var blockedLinks: String { Localization.translate(key: "Lockdown.Blocked.Links", hash: 0xeb51c22cd5b85241) }
        static var blockedNonContactChats: String { Localization.translate(key: "Lockdown.Blocked.NonContactChats", hash: 0x41a95ef43604d8ea) }
        static func chatConfirmationNonContactInfo(_ p1: String) -> String { Localization.translate(key: "Lockdown.ChatConfirmation.NonContactInfo", hash: 0xf1e4a4eb6f98fd39, [p1]) }
        static var chatConfirmationOpenChat: String { Localization.translate(key: "Lockdown.ChatConfirmation.OpenChat", hash: 0x53f1070c5b503068) }
        static var chatConfirmationOpenNonContactChatTitle: String { Localization.translate(key: "Lockdown.ChatConfirmation.OpenNonContactChatTitle", hash: 0x664eebf21835b42c) }
        static var chatConfirmationThisPerson: String { Localization.translate(key: "Lockdown.ChatConfirmation.ThisPerson", hash: 0x0898082fa43c4570) }
        static func confirmIsBot(_ p1: String) -> String { Localization.translate(key: "Lockdown.Confirm.IsBot", hash: 0xe37d7e6d4b9b187f, [p1]) }
        static var confirmOpenBotChatTitle: String { Localization.translate(key: "Lockdown.Confirm.OpenBotChatTitle", hash: 0xdcea67ef15df3218) }
    }

    enum peerHistory {
        static var alertsClearHistoryForEveryone: String { Localization.translate(key: "PeerHistory.Alerts.ClearHistoryForEveryone", hash: 0x55159683e58fc35e) }
        static var alertsClearHistoryForMe: String { Localization.translate(key: "PeerHistory.Alerts.ClearHistoryForMe", hash: 0x28a5cc8eeffb4d09) }
    }

    enum peerInfo {
        static var confirmClear: String { Localization.translate(key: "PeerInfo.Confirm.Clear", hash: 0xa31e99ee9dfc7abf) }
        static func confirmClearHistoryChannel(_ p1: String) -> String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.Channel", hash: 0xf1346717f3d5b80c, [p1]) }
        static var confirmClearHistoryGroup: String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.Group", hash: 0xcf247f5111ebe03c) }
        static var confirmClearHistorySavedMesssages: String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.SavedMesssages", hash: 0x4e206efe3df29b14) }
        static var confirmClearHistoryUser: String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.User", hash: 0x34f847f9b43daebc) }
        static var confirmClearHistoryUserBothSides: String { Localization.translate(key: "peerInfo.Confirm.ClearHistory.UserBothSides", hash: 0x222172004fd645f5) }
    }
}
