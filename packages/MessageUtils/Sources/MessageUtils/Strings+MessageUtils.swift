import Foundation
import Localization

enum L {
    enum chat {
        static var messageSuggestMarkupApprove: String { Localization.translate(key: "Chat.Message.Suggest.Markup.Approve", hash: 0x672958bfce3fdeba) }
        static var messageSuggestMarkupDecline: String { Localization.translate(key: "Chat.Message.Suggest.Markup.Decline", hash: 0x0cd9c87193c78dca) }
        static var messageSuggestMarkupEdit: String { Localization.translate(key: "Chat.Message.Suggest.Markup.Edit", hash: 0x9cabb2d663a7df64) }
        static var messageSuggestMarkupSuggestChanges: String { Localization.translate(key: "Chat.Message.Suggest.Markup.SuggestChanges", hash: 0xd7ce8a7d04c7cc0d) }
    }
}
