import Foundation
import Localization

enum L {
    enum lockdown {
        static var blockedBots: String { Localization.translate(key: "Lockdown.Blocked.Bots", hash: 0xf851775695ed014c) }
        static var blockedNonContactChats: String { Localization.translate(key: "Lockdown.Blocked.NonContactChats", hash: 0x41a95ef43604d8ea) }
        static func chatConfirmationNonContactInfo(_ p1: String) -> String { Localization.translate(key: "Lockdown.ChatConfirmation.NonContactInfo", hash: 0xf1e4a4eb6f98fd39, [p1]) }
        static var chatConfirmationOpenChat: String { Localization.translate(key: "Lockdown.ChatConfirmation.OpenChat", hash: 0x53f1070c5b503068) }
        static var chatConfirmationOpenNonContactChatTitle: String { Localization.translate(key: "Lockdown.ChatConfirmation.OpenNonContactChatTitle", hash: 0x664eebf21835b42c) }
        static var chatConfirmationThisPerson: String { Localization.translate(key: "Lockdown.ChatConfirmation.ThisPerson", hash: 0x0898082fa43c4570) }
        static func confirmIsBot(_ p1: String) -> String { Localization.translate(key: "Lockdown.Confirm.IsBot", hash: 0xe37d7e6d4b9b187f, [p1]) }
        static var confirmOpenBotChatTitle: String { Localization.translate(key: "Lockdown.Confirm.OpenBotChatTitle", hash: 0xdcea67ef15df3218) }
    }
}
