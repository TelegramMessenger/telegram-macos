import Foundation
import Localization

enum L {
    enum alert {
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum chat {
        static var inputDictationStart: String { Localization.translate(key: "Chat.Input.Dictation.Start", hash: 0xc8767caf6fe68df9) }
        static func inputStateContainersAddedToChatsConfirmation(_ p1: String) -> String { Localization.translate(key: "Chat.InputStateContainers.AddedToChatsConfirmation", hash: 0x03743cbd984c381c, [p1]) }
        static func inputStateContainersAddedToNewsConfirmation(_ p1: String) -> String { Localization.translate(key: "Chat.InputStateContainers.AddedToNewsConfirmation", hash: 0x1cb74e19a1cdba97, [p1]) }
        static func inputStateContainersRemovedFromChatsConfirmation(_ p1: String) -> String { Localization.translate(key: "Chat.InputStateContainers.RemovedFromChatsConfirmation", hash: 0x0155fcdee5c63da2, [p1]) }
        static func inputStateContainersRemovedFromNewsConfirmation(_ p1: String) -> String { Localization.translate(key: "Chat.InputStateContainers.RemovedFromNewsConfirmation", hash: 0xf6fa786931fd9015, [p1]) }
        static var sendJoinRequestInfo: String { Localization.translate(key: "Chat.SendJoinRequest.Info", hash: 0xbe135cb1ad6ff0c0) }
        static var sendJoinRequestTitle: String { Localization.translate(key: "Chat.SendJoinRequest.Title", hash: 0x3e8ddea15bbaa7dc) }
    }

    enum chatInput {
        static var emptyMessageError: String { Localization.translate(key: "ChatInput.EmptyMessageError", hash: 0x58d40e89590ac32b) }
    }

    enum chatInputAccessory {
        static var hideSenderPremium: String { Localization.translate(key: "ChatInputAccessory.HideSenderPremium", hash: 0xf7d0524336653ab6) }
    }

    enum confirm {
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum premium {
        static var getPremiumDouble: String { Localization.translate(key: "Premium.GetPremium.Double", hash: 0xccfa28699a6e6493) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }
}
