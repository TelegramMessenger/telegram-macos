import Foundation
import Localization

enum L {
    enum aiSummary {
        static var clickToSeeOriginal: String { Localization.translate(key: "AISummary.ClickToSeeOriginal", hash: 0xbe7f9a72b944f3ab) }
        static var title: String { Localization.translate(key: "AISummary.Title", hash: 0xc401a1ee9aec4155) }
    }

    enum chat {
        static var adminBadge: String { Localization.translate(key: "Chat.AdminBadge", hash: 0xdc7b23bbb578b1d6) }
        static var discussionMessageDeleted: String { Localization.translate(key: "Chat.Discussion.MessageDeleted", hash: 0xc222e2537a4b3614) }
        static var headerPinnedMessage: String { Localization.translate(key: "Chat.Header.PinnedMessage", hash: 0x01882e82ba23e48c) }
        static var openMessageNotExist: String { Localization.translate(key: "Chat.Open.MessageNotExist", hash: 0x7255546afa46b759) }
        static var ownerBadge: String { Localization.translate(key: "Chat.OwnerBadge", hash: 0x7aab114b4d98863f) }
        static var replyExpiredStory: String { Localization.translate(key: "Chat.Reply.ExpiredStory", hash: 0xb4608568ab086982) }
        static func replyMessagePanelTitle(_ p1: String) -> String { Localization.translate(key: "Chat.ReplyMessagePanelTitle", hash: 0x804362abee88e3fe, [p1]) }
        static func replyQuotePanelTitle(_ p1: String) -> String { Localization.translate(key: "Chat.ReplyQuotePanelTitle", hash: 0x3497244807097a2d, [p1]) }
        static var topicBadge: String { Localization.translate(key: "Chat.TopicBadge", hash: 0xfe126cd642193ccc) }
        static var videoProccessingService: String { Localization.translate(key: "Chat.VideoProccessing.Service", hash: 0x0a1581672ab607e6) }
    }

    enum chatHistory {
        static func diceWonOther(_ p1: String, _ p2: String) -> String { Localization.translate(key: "ChatHistory.DiceWonOther", hash: 0x31512893eb2aa50f, [p1, p2]) }
        static func diceWonYou(_ p1: String) -> String { Localization.translate(key: "ChatHistory.DiceWonYou", hash: 0x930a7accadbf0c6e, [p1]) }
    }

    enum chatList {
        static var story: String { Localization.translate(key: "ChatList.Story", hash: 0x9282e78ae9813c4b) }
        static var storyUnsupported: String { Localization.translate(key: "ChatList.Story.Unsupported", hash: 0x486e7099ac9b100c) }
    }

    enum chatSend {
        static var failureTopicDeleted: String { Localization.translate(key: "ChatSend.Failure.TopicDeleted", hash: 0x86b9c03c345ab167) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

    enum messages {
        static var deletedMessage: String { Localization.translate(key: "Messages.DeletedMessage", hash: 0xecad611965d69a7c) }
        static var replyLoadingLoading: String { Localization.translate(key: "Messages.ReplyLoading.Loading", hash: 0xcb8b9f3ff575c5b4) }
    }

    enum notification {
        static func paidMessage(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.PaidMessage", hash: 0x0d29c6c33af90356, [p1, p2]) }
        static func paidMessageMany(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Notification.PaidMessageMany", hash: 0x39b78c86f1d105a4, [p1, p2, p3]) }
        static func paidMessageYou(_ p1: String) -> String { Localization.translate(key: "Notification.PaidMessageYou", hash: 0xe3f6600af0e8cde2, [p1]) }
        static func paidMessageYouMany(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Notification.PaidMessageYouMany", hash: 0x042c504ce7bd4eb9, [p1, p2]) }
        static func paidMessages(_ p1: Int) -> String { Localization.translate(key: "Notification.PaidMessages_other", pluralHashes: .init(zeroHolder: 0x7f892f6f37cf5798, zero: 0xdfcec5442ec25e0d, one: 0x3441a146fa2f1129, two: 0x8163118a4dbf7f38, few: 0xe77ae935cc6bd7b1, many: 0x2b6223530125831a, other: 0x4396eaa0beaee708), [p1]) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum welcomeMessage {
        static var serviceDelete: String { Localization.translate(key: "WelcomeMessage.Service.Delete", hash: 0xc273df40f2b4839c) }
        static var serviceInfo: String { Localization.translate(key: "WelcomeMessage.Service.Info", hash: 0x6ef018237eecc093) }
    }
}
