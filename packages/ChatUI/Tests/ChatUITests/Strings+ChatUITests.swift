import Foundation
import Localization

enum L {
    enum chat {
        static var contactSendMessage: String { Localization.translate(key: "Chat.Contact.SendMessage", hash: 0x71646e3d2c620af9) }
        static var contextPeerOpenInfo: String { Localization.translate(key: "Chat.Context.Peer.OpenInfo", hash: 0x79ed272cbd95c5c0) }
        static func reactionsDeleteAllFromPeerConfirm(_ p1: String) -> String { Localization.translate(key: "Chat.Reactions.DeleteAllFromPeerConfirm", hash: 0x08aa561c94b8e93f, [p1]) }
        static var viewContact: String { Localization.translate(key: "Chat.ViewContact", hash: 0x2635fdb26b513b55) }
    }

    enum deleteGroupMessages {
        static var deleteAllReactions: String { Localization.translate(key: "DeleteGroupMessages.DeleteAllReactions", hash: 0x4d6dc24b10b6b43c) }
    }

    enum voiceOver {
        static var chatMessage: String { Localization.translate(key: "VoiceOver.Chat.Message", hash: 0xd8f3d522fdb1224f) }
    }

    enum welcomeMessage {
        static func onlyVisibleTo(_ p1: String) -> String { Localization.translate(key: "WelcomeMessage.OnlyVisibleTo", hash: 0x5bfe813f427698af, [p1]) }
        static var onlyVisibleToYou: String { Localization.translate(key: "WelcomeMessage.OnlyVisibleToYou", hash: 0xc1e29e620310a9bf) }
    }
}
