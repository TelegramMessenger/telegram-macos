import Foundation
import Localization

enum L {
    enum alert {
        static var discard: String { Localization.translate(key: "Alert.Discard", hash: 0x63936fe1ce2f8a8c) }
        static var no: String { Localization.translate(key: "Alert.NO", hash: 0x44ee7d2e409db80c) }
    }

    enum chat {
        static var contextEdit1: String { Localization.translate(key: "Chat.Context.Edit1", hash: 0xc17017102527d99a) }
        static var payStarsConfirmCheckbox: String { Localization.translate(key: "Chat.PayStars.Confirm.Checkbox", hash: 0x11b83931343927c1) }
        static func payStarsConfirmMessages(_ p1: Int) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Messages_other", pluralHashes: .init(zeroHolder: 0x629207e6915081d7, zero: 0x22d3cc6251fda0fe, one: 0xac89d8da21780f1d, two: 0xecee7bdc6cba67e1, few: 0x42a1a7ecc4eebf77, many: 0xc4af51fa2d9bb015, other: 0x545267dc2cf144bc), [p1]) }
        static func payStarsConfirmPay(_ p1: Int) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Pay_other", pluralHashes: .init(zeroHolder: 0x63a09e82e7fad64b, zero: 0xd961d1787fd3215d, one: 0x086116200d946ca9, two: 0xb3dfecdf80bb4344, few: 0x71cbe029d47cdff4, many: 0x974aa59c01805cca, other: 0x406c3b48d982c102), [p1]) }
        static func payStarsConfirmText(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Text", hash: 0xd18683b82f8d00e0, [p1, p2, p3, p4]) }
        static var payStarsConfirmTitle: String { Localization.translate(key: "Chat.PayStars.Confirm.Title", hash: 0x536320ff3079073b) }
        static var recordingCancel: String { Localization.translate(key: "Chat.Recording.Cancel", hash: 0xd0287b771733e51a) }
    }

    enum emojiPack {
        static var premiumAlert: String { Localization.translate(key: "EmojiPack.PremiumAlert", hash: 0x112be67b99a3080d) }
    }

    enum previewSender {
        static var captionPlaceholder: String { Localization.translate(key: "PreviewSender.CaptionPlaceholder", hash: 0x1f75759db94addbf) }
    }

    enum report {
        static var complicatedStoryTitle: String { Localization.translate(key: "Report.Complicated.Story.Title", hash: 0xec6716c8c2305796) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum story {
        static var controlsVideoNoSound: String { Localization.translate(key: "Story.Controls.VideoNoSound", hash: 0xae8beb03d6584db2) }
        static var creationViewStoryCaption: String { Localization.translate(key: "Story.CreationView.StoryCaption", hash: 0x7b87d08949e6e8d6) }
        static var liveStreamAdditionalActions: String { Localization.translate(key: "Story.LiveStream.AdditionalActions", hash: 0xc3741629e04aebbc) }
        static var liveStreamDeleteMessage: String { Localization.translate(key: "Story.LiveStream.DeleteMessage", hash: 0x371ecac9a2ea8535) }
        static var liveStreamMessageAdmin: String { Localization.translate(key: "Story.LiveStream.Message.Admin", hash: 0x75a10d40bb9bc491) }
        static var liveStreamProceed: String { Localization.translate(key: "Story.LiveStream.Proceed", hash: 0x24898e9950f22d83) }
        static var notConfirmed: String { Localization.translate(key: "Story.NotConfirmed", hash: 0xfa10c9c0db9466e3) }
    }

    enum storyItem {
        static var textShowMore: String { Localization.translate(key: "StoryItem.Text.ShowMore", hash: 0x310fc9dc7e3e9d7a) }
    }

    enum storyMedia {
        static var albumContextMenuAddFolder: String { Localization.translate(key: "StoryMedia.Album.ContextMenu.AddFolder", hash: 0x623de69ced687a82) }
    }

    enum supergroup {
        static var deleteRestrictionBanUser: String { Localization.translate(key: "Supergroup.DeleteRestriction.BanUser", hash: 0x7691f50721cef064) }
        static var deleteRestrictionDeleteAllMessages: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteAllMessages", hash: 0xeff648c2a0b16818) }
        static var deleteRestrictionReportSpam: String { Localization.translate(key: "Supergroup.DeleteRestriction.ReportSpam", hash: 0x8df4636fb1bc2b8b) }
    }

    enum voiceOver {
        static func commonPhotoOf(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Common.PhotoOf", hash: 0xf9a43771abb20431, [p1]) }
        static var commonStars: String { Localization.translate(key: "VoiceOver.Common.Stars", hash: 0xc152b814d0e17735) }
        static var commonStory: String { Localization.translate(key: "VoiceOver.Common.Story", hash: 0xb0338633ada8cbbc) }
        static var commonVolume: String { Localization.translate(key: "VoiceOver.Common.Volume", hash: 0x36955108677e1f2b) }
    }
}
