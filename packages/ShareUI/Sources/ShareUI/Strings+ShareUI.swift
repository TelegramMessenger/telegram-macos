import Foundation
import Localization

enum L {
    enum alert {
        static var learnMore: String { Localization.translate(key: "Alert.LearnMore", hash: 0x65c4288f70c31604) }
    }

    enum channel {
        static func slowModeToolTip(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Channel.SlowMode.ToolTip", hash: 0xac30f68c82d5cc5d, [p1, p2]) }
    }

    enum chat {
        static func payStarsConfirmMessages(_ p1: Int) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Messages_other", pluralHashes: .init(zeroHolder: 0x629207e6915081d7, zero: 0x22d3cc6251fda0fe, one: 0xac89d8da21780f1d, two: 0xecee7bdc6cba67e1, few: 0x42a1a7ecc4eebf77, many: 0xc4af51fa2d9bb015, other: 0x545267dc2cf144bc), [p1]) }
        static func payStarsConfirmPay(_ p1: Int) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Pay_other", pluralHashes: .init(zeroHolder: 0x63a09e82e7fad64b, zero: 0xd961d1787fd3215d, one: 0x086116200d946ca9, two: 0xb3dfecdf80bb4344, few: 0x71cbe029d47cdff4, many: 0x974aa59c01805cca, other: 0x406c3b48d982c102), [p1]) }
        static var payStarsConfirmTitle: String { Localization.translate(key: "Chat.PayStars.Confirm.Title", hash: 0x536320ff3079073b) }
        static var sendMessageErrorFlood: String { Localization.translate(key: "Chat.SendMessageErrorFlood", hash: 0x559dcd13a4f4d47d) }
        static var sendMessageSlowmodeError: String { Localization.translate(key: "Chat.SendMessageSlowmodeError", hash: 0xde2663fde5373615) }
        static var sendScheduledMessage: String { Localization.translate(key: "Chat.Send.ScheduledMessage", hash: 0xf6f884a5de399184) }
        static var sendWithoutSound: String { Localization.translate(key: "Chat.Send.WithoutSound", hash: 0xa4e9d0ea67db6ab5) }
    }

    enum chatList {
        static var filterAddDone: String { Localization.translate(key: "ChatList.Filter.Add.Done", hash: 0x9c422b0e9ca9e767) }
        static var filterAllChats: String { Localization.translate(key: "ChatList.Filter.AllChats", hash: 0x277433d809c3cc97) }
    }

    enum compose {
        static var selectSecretChat: String { Localization.translate(key: "Compose.Select.SecretChat", hash: 0x8543dc72c32abf59) }
    }

    enum modal {
        static var copyLink: String { Localization.translate(key: "Modal.CopyLink", hash: 0xb2f8f58f220c8c98) }
    }

    enum peer {
        static func forwardPremiumRequired(_ p1: String) -> String { Localization.translate(key: "Peer.Forward.PremiumRequired", hash: 0x2e82850dde49b82a, [p1]) }
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
    }

    enum poll {
        static var forwardError: String { Localization.translate(key: "Poll.Forward.Error", hash: 0x56608d36f9da2868) }
    }

    enum previewSender {
        static var commentPlaceholder: String { Localization.translate(key: "PreviewSender.CommentPlaceholder", hash: 0xfbc00381762d241d) }
    }

    enum requestJoin {
        static func listSearchEmpty(_ p1: String) -> String { Localization.translate(key: "RequestJoin.List.SearchEmpty", hash: 0x380c25550cde054d, [p1]) }
        static var listSearchEmptyHeader: String { Localization.translate(key: "RequestJoin.List.SearchEmpty.Header", hash: 0xa1862747d8b83e39) }
    }

    enum search {
        static var separatorPopular: String { Localization.translate(key: "Search.Separator.Popular", hash: 0xe121266258af629b) }
        static var separatorRecent: String { Localization.translate(key: "Search.Separator.Recent", hash: 0x838383040b871d23) }
    }

    enum share {
        static var incompleteDelivery: String { Localization.translate(key: "Share.IncompleteDelivery", hash: 0x5b39619ce847eb10) }
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
        static func payConfirmText(_ p1: String, _ p2: String, _ p3: String) -> String { Localization.translate(key: "Share.Pay.Confirm.Text", hash: 0x9b3ac4f5c3e8f17a, [p1, p2, p3]) }
        static func payConfirmUserCount(_ p1: Int) -> String { Localization.translate(key: "Share.Pay.Confirm.UserCount_other", pluralHashes: .init(zeroHolder: 0x5eb4ed05090b74cd, zero: 0x9488140ed6af3211, one: 0x8a8e4a94bc7badcc, two: 0x5fbe6b55f365980e, few: 0xa6e70b938d3543ac, many: 0xf0756ef650820425, other: 0xbea41f7dc49f3118), [p1]) }
    }

    enum shareAITargets {
        static var aiAgents: String { Localization.translate(key: "ShareAITargets.AIAgents", hash: 0x794d13d84526dfd7) }
    }

    enum shareModal {
        static var select: String { Localization.translate(key: "ShareModal.Select", hash: 0xca047fa592ac9efd) }
    }

    enum slowMode {
        static var forwardCommentError: String { Localization.translate(key: "SlowMode.ForwardComment.Error", hash: 0xf728dbba32b1747a) }
        static var multipleError: String { Localization.translate(key: "SlowMode.Multiple.Error", hash: 0x35bfa58081c4ceaa) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var commonBack: String { Localization.translate(key: "VoiceOver.Common.Back", hash: 0x7a0a692aacf27b5f) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
        static var commonFake: String { Localization.translate(key: "VoiceOver.Common.Fake", hash: 0x1d72907b93380dbe) }
        static var commonScam: String { Localization.translate(key: "VoiceOver.Common.Scam", hash: 0x0e8f5f6ef6cde2f2) }
        static var commonShare: String { Localization.translate(key: "VoiceOver.Common.Share", hash: 0x3efb8f7b007b259b) }
        static var commonVerified: String { Localization.translate(key: "VoiceOver.Common.Verified", hash: 0x6c71a8face0662fb) }
        static var messageContextSend: String { Localization.translate(key: "VoiceOver.MessageContextSend", hash: 0xdce2ee904c787857) }
    }
}
