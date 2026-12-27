import Foundation
import Localization

enum L {
    enum audio {
        static var untitledSong: String { Localization.translate(key: "Audio.UntitledSong", hash: 0x03d2258778e496db) }
    }

    enum audioController {
        static var videoMessage: String { Localization.translate(key: "AudioController.videoMessage", hash: 0x511a47f20202baf7) }
        static var voiceMessage: String { Localization.translate(key: "AudioController.voiceMessage", hash: 0xa84636425ab9b311) }
    }

    enum boostGroup {
        static var chatInputAction: String { Localization.translate(key: "BoostGroup.ChatInput.Action", hash: 0x676b5dd6a1873d06) }
    }

    enum channel {
        static var persmissionDeniedSendMessagesDefaultRestrictedText: String { Localization.translate(key: "Channel.Persmission.Denied.SendMessages.DefaultRestrictedText", hash: 0xd951f065210d0b8e) }
    }

    enum chat {
        static var commentsKicked: String { Localization.translate(key: "Chat.Comments.Kicked", hash: 0xe852993b0307511e) }
        static var disableAdTooltip: String { Localization.translate(key: "Chat.DisableAd.Tooltip", hash: 0x8a1d62821e909cf4) }
        static var inputClose: String { Localization.translate(key: "Chat.Input.Close", hash: 0x2da2cdedfae5edf7) }
        static var inputDelete: String { Localization.translate(key: "Chat.Input.Delete", hash: 0xb92f052b8888f7a0) }
        static var inputJoin: String { Localization.translate(key: "Chat.Input.Join", hash: 0xb0817d90043192e7) }
        static var inputMute: String { Localization.translate(key: "Chat.Input.Mute", hash: 0x4b581a5123fc03e0) }
        static func inputPremiumRequiredState(_ p1: String) -> String { Localization.translate(key: "Chat.Input.PremiumRequiredState", hash: 0xf60fe13790449955, [p1]) }
        static var inputReplyToAnswer: String { Localization.translate(key: "Chat.Input.ReplyToAnswer", hash: 0x55a979563a01937b) }
        static var inputReplyToAnswerMonoforumNew: String { Localization.translate(key: "Chat.Input.ReplyToAnswer.Monoforum_New", hash: 0x3149432df2e45f05) }
        static var inputReturn: String { Localization.translate(key: "Chat.Input.Return", hash: 0x8a349c2a134d30b1) }
        static func inputSecretChatWaitingToUserOnline(_ p1: String) -> String { Localization.translate(key: "Chat.Input.SecretChat.WaitingToUserOnline", hash: 0x6f0c4065d2e28c21, [p1]) }
        static var inputStartBot: String { Localization.translate(key: "Chat.Input.StartBot", hash: 0x74d7ef0ad3e6f419) }
        static var inputTopicClosed: String { Localization.translate(key: "Chat.Input.TopicClosed", hash: 0x2cfd3531740f7277) }
        static var inputUnblock: String { Localization.translate(key: "Chat.Input.Unblock", hash: 0xe735d306fb7117e2) }
        static var inputUnmute: String { Localization.translate(key: "Chat.Input.Unmute", hash: 0x9ff73752fbd87231) }
        static var pinnedDontShow: String { Localization.translate(key: "Chat.Pinned.DontShow", hash: 0xe5a9b422277f9cdd) }
        static func pinnedUnpinAll(_ p1: Int) -> String { Localization.translate(key: "Chat.Pinned.UnpinAll_other", pluralHashes: .init(zeroHolder: 0x89196916cd1428ae, zero: 0x003892bfbdf10a00, one: 0xb6e9ee5dac0fe376, two: 0xb046572bde062321, few: 0x6745423739756c1c, many: 0x96873405d1875be6, other: 0x6487d601f913e344), [p1]) }
        static func quickReplyMessageLimitReachedText(_ p1: Int) -> String { Localization.translate(key: "Chat.QuickReplyMessageLimitReachedText_other", pluralHashes: .init(zeroHolder: 0x3c20ef2c338099a6, zero: 0xa930ae4ff6aa0a14, one: 0xfcfe08b4a85bccda, two: 0xe6ae4fe868ded32c, few: 0x426789f9bde789d1, many: 0xc343cfe400baaebd, other: 0xcc8246691334fc9b), [p1]) }
        static var replyExpiredStoryError: String { Localization.translate(key: "Chat.Reply.ExpiredStory.Error", hash: 0x9a7622d6ccc8e7f2) }
        static var secretChatPreviewHeader: String { Localization.translate(key: "Chat.SecretChat.Preview.Header", hash: 0xd348bff5d2cf8edd) }
        static var secretChatPreviewNO: String { Localization.translate(key: "Chat.SecretChat.Preview.NO", hash: 0x0eb11c0cf5c9bf72) }
        static var secretChatPreviewOK: String { Localization.translate(key: "Chat.SecretChat.Preview.OK", hash: 0x8c69de4eea5e2632) }
        static var secretChatPreviewText: String { Localization.translate(key: "Chat.SecretChat.Preview.Text", hash: 0x685a543282d04049) }
        static var serviceItemEncryptedComment: String { Localization.translate(key: "Chat.ServiceItem.EncryptedComment", hash: 0x3db98e73ca1ac9ac) }
        static var serviceSuggestPostHeaderLabelPrice: String { Localization.translate(key: "Chat.Service.SuggestPost.Header.Label.Price", hash: 0x9f19bc8dd77f669d) }
        static var serviceSuggestPostHeaderLabelTime: String { Localization.translate(key: "Chat.Service.SuggestPost.Header.Label.Time", hash: 0x9a3e58e78bbc15c4) }
        static var serviceSuggestPostHeaderPriceFree: String { Localization.translate(key: "Chat.Service.SuggestPost.Header.Price.Free", hash: 0x9a24c930fbbcbb2a) }
        static var serviceSuggestPostHeaderTimeAnytime: String { Localization.translate(key: "Chat.Service.SuggestPost.Header.Time.Anytime", hash: 0x1f636be79bd98294) }
        static func serviceSuggestPostHeaderTitle(_ p1: String) -> String { Localization.translate(key: "Chat.Service.SuggestPost.Header.Title", hash: 0xc705b597cc395f08, [p1]) }
        static var serviceSuggestPostHeaderTitleYou: String { Localization.translate(key: "Chat.Service.SuggestPost.Header.Title.You", hash: 0x7e2fe4ae82ed0187) }
        static var stateHideOtherMessages: String { Localization.translate(key: "Chat.State.HideOtherMessages", hash: 0x97ae7afeafedf7c9) }
        static var stateShowOtherMessages: String { Localization.translate(key: "Chat.State.ShowOtherMessages", hash: 0x1e9bc27cfa5348f5) }
    }

    enum chatInput {
        static var openChat: String { Localization.translate(key: "ChatInput.OpenChat", hash: 0xa73f4b53b539659f) }
    }

    enum chatSend {
        static var failureChatWriteForbidden: String { Localization.translate(key: "ChatSend.Failure.ChatWriteForbidden", hash: 0x4e25722df961e0fc) }
    }

    enum chatService {
        static var giftUsedForCrafting: String { Localization.translate(key: "ChatService.GiftUsedForCrafting", hash: 0x6ba4c91ca25ba72b) }
    }

    enum gift {
        static var uniqueBackdrop: String { Localization.translate(key: "Gift.Unique.Backdrop", hash: 0xbe76dfb54d867161) }
        static var uniqueModel: String { Localization.translate(key: "Gift.Unique.Model", hash: 0x5f3c1181504b1f2f) }
        static var uniqueSymbol: String { Localization.translate(key: "Gift.Unique.Symbol", hash: 0xda0d82a80ae5dad2) }
    }

    enum messages {
        static func fileStateFetchingIn2(_ p1: String) -> String { Localization.translate(key: "Messages.File.State.FetchingIn_2", hash: 0x0eba8ef9c323febf, [p1]) }
        static func fileStateFetchingOut2(_ p1: String) -> String { Localization.translate(key: "Messages.File.State.FetchingOut_2", hash: 0x68cbde7c07e8851d, [p1]) }
        static var fileStateLocal: String { Localization.translate(key: "Messages.File.State.Local", hash: 0x2ec4353cd9b159ce) }
        static var fileStateRemote: String { Localization.translate(key: "Messages.File.State.Remote", hash: 0x2fe4c3b38ba34f0e) }
    }

    enum navigation {
        static var close: String { Localization.translate(key: "Navigation.Close", hash: 0x0f8046ea7253d2de) }
    }

    enum payments {
        static var invoiceNotExists: String { Localization.translate(key: "Payments.Invoice.NotExists", hash: 0x796b6db5285deb01) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
    }

    enum requestJoin {
        static var button: String { Localization.translate(key: "RequestJoin.Button", hash: 0x9c2772a3b308d876) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum slowMode {
        static var forwardCommentError: String { Localization.translate(key: "SlowMode.ForwardComment.Error", hash: 0xf728dbba32b1747a) }
        static var multipleError: String { Localization.translate(key: "SlowMode.Multiple.Error", hash: 0x35bfa58081c4ceaa) }
        static var tooLongError: String { Localization.translate(key: "SlowMode.TooLong.Error", hash: 0x8ffdcc24658324c1) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum welcomeMessage {
        static func limitReached(_ p1: Int) -> String { Localization.translate(key: "WelcomeMessage.LimitReached", hash: 0xb6eaa1d00dd23ac7, [p1]) }
    }
}
