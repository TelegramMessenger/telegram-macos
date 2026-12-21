import Foundation
import Localization

enum L {
    enum chat {
        static func reactionsDeleteAllFromPeerConfirm(_ p1: String) -> String { Localization.translate(key: "Chat.Reactions.DeleteAllFromPeerConfirm", hash: 0x08aa561c94b8e93f, [p1]) }
        static var richTextShowMore: String { Localization.translate(key: "Chat.RichText.ShowMore", hash: 0x50e1a5f1a9fced6f) }
    }

    enum voiceOver {
        static var chatMessage: String { Localization.translate(key: "VoiceOver.Chat.Message", hash: 0xd8f3d522fdb1224f) }
        static var messageContextReply: String { Localization.translate(key: "VoiceOver.MessageContextReply", hash: 0xf5ade79e63ec4084) }
    }

    enum welcomeMessage {
        static func onlyVisibleTo(_ p1: String) -> String { Localization.translate(key: "WelcomeMessage.OnlyVisibleTo", hash: 0x5bfe813f427698af, [p1]) }
        static var onlyVisibleToYou: String { Localization.translate(key: "WelcomeMessage.OnlyVisibleToYou", hash: 0xc1e29e620310a9bf) }
    }
}
