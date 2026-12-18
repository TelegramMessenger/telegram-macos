import Foundation
import Localization

enum L {
    enum boostGroup {
        static var chatInputBoost: String { Localization.translate(key: "BoostGroup.ChatInput.Boost", hash: 0xdaa8224fb2ad4456) }
        static var chatInputSendMedia: String { Localization.translate(key: "BoostGroup.ChatInput.SendMedia", hash: 0x9fcf4e7da76111d0) }
    }

    enum chat {
        static var contextMessageEffectAdd: String { Localization.translate(key: "Chat.Context.MessageEffect.Add", hash: 0x983d30a98fb5f1b9) }
        static func inputErrorMessageTooLong(_ p1: Int) -> String { Localization.translate(key: "Chat.Input.Error.MessageTooLong_other", pluralHashes: .init(zeroHolder: 0xef224df0aa3cade6, zero: 0x8c9a10a51405f103, one: 0x49c445734a3e50b4, two: 0x9ecbeaf7065e01da, few: 0x96b314a87b4edf9a, many: 0x467dcf8907763040, other: 0x7abe3d1c1605ff01), [p1]) }
        static var payStarsConfirmCheckbox: String { Localization.translate(key: "Chat.PayStars.Confirm.Checkbox", hash: 0x11b83931343927c1) }
        static func payStarsConfirmMedias(_ p1: Int) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Medias_other", pluralHashes: .init(zeroHolder: 0x8a89b74057a9e9bc, zero: 0x3cdfa849c1c556bb, one: 0x19f1f5651243751f, two: 0xb7c7a3a701a84089, few: 0xbacb60f811a4b1d6, many: 0x47c095b478269bb5, other: 0xc720304a264a58ba), [p1]) }
        static func payStarsConfirmPayMedia(_ p1: Int) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Pay.Media_other", pluralHashes: .init(zeroHolder: 0xfc35ad519d04461a, zero: 0x640d107b96205ad9, one: 0xac7c004a8fcc0d32, two: 0x1a93a262181709ce, few: 0x2be1da2e23bbe653, many: 0x72c5cd48d66f43a2, other: 0x9622c4156823f72a), [p1]) }
        static func payStarsConfirmText(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Text", hash: 0xd18683b82f8d00e0, [p1, p2, p3, p4]) }
        static var payStarsConfirmTitle: String { Localization.translate(key: "Chat.PayStars.Confirm.Title", hash: 0x536320ff3079073b) }
        static var sendScheduledMessage: String { Localization.translate(key: "Chat.Send.ScheduledMessage", hash: 0xf6f884a5de399184) }
        static var sendSendWhenOnline: String { Localization.translate(key: "Chat.Send.SendWhenOnline", hash: 0xdb6ec8fdcbc6dae2) }
        static var sendSetReminder: String { Localization.translate(key: "Chat.Send.SetReminder", hash: 0xd859acfc45e52cb1) }
        static var sendWithoutSound: String { Localization.translate(key: "Chat.Send.WithoutSound", hash: 0xa4e9d0ea67db6ab5) }
    }

    enum generalSettings {
        static var sendLargePhotos: String { Localization.translate(key: "GeneralSettings.SendLargePhotos", hash: 0x4e06db9c1b32e2f0) }
        static var sendLargePhotosTooltipDisabled: String { Localization.translate(key: "GeneralSettings.SendLargePhotos.Tooltip.Disabled", hash: 0xa88343470dc0523a) }
        static var sendLargePhotosTooltipEnabled: String { Localization.translate(key: "GeneralSettings.SendLargePhotos.Tooltip.Enabled", hash: 0x9df3dced8a0ddeed) }
    }

    enum mediaSender {
        static var discardChangesHeader: String { Localization.translate(key: "MediaSender.DiscardChanges.Header", hash: 0xdd4d7deab46fa7ba) }
        static var discardChangesOK: String { Localization.translate(key: "MediaSender.DiscardChanges.OK", hash: 0xccf03b376ba4ca56) }
        static var discardChangesText: String { Localization.translate(key: "MediaSender.DiscardChanges.Text", hash: 0x2b68eb8fdb714bd7) }
    }

    enum message {
        static var statusArchiveFailed: String { Localization.translate(key: "Message.Status.Archive.Failed", hash: 0xe8eb227588301791) }
    }

    enum modal {
        static var remove: String { Localization.translate(key: "Modal.Remove", hash: 0x36265c7df589e997) }
    }

    enum paidMedia {
        static var header: String { Localization.translate(key: "PaidMedia.Header", hash: 0x08f7f2298fcf287f) }
        static var info: String { Localization.translate(key: "PaidMedia.Info", hash: 0x76e0cd988c9bff9a) }
        static var ok: String { Localization.translate(key: "PaidMedia.Ok", hash: 0x6f929ec42cbe01c2) }
        static var placeholder: String { Localization.translate(key: "PaidMedia.Placeholder", hash: 0x988fbe29d92a0d33) }
        static var title: String { Localization.translate(key: "PaidMedia.Title", hash: 0xb6aae3ec3115b9ed) }
    }

    enum peerMedia {
        static func titleSearchFiles(_ p1: Int) -> String { Localization.translate(key: "PeerMedia.Title.Search.Files_other", pluralHashes: .init(zeroHolder: 0x1b9af213811e211f, zero: 0xbaaa912f1a39c634, one: 0xb58d17990f2e0a1d, two: 0x787ce7503c07700e, few: 0x38124c4d263f2275, many: 0xd9e4785833906ebc, other: 0xf322c2f934e7d0da), [p1]) }
        static func titleSearchMedia(_ p1: Int) -> String { Localization.translate(key: "PeerMedia.Title.Search.Media_other", pluralHashes: .init(zeroHolder: 0x4804471706cfe4d7, zero: 0x1dd5aec9be6326c5, one: 0x0cfe1494e753e4a1, two: 0x389fe68b9ea8ee62, few: 0x6b1b22e529a54699, many: 0x4964a45604e0ab60, other: 0x7ec31523d7ec7e36), [p1]) }
    }

    enum premium {
        static var getPremiumDouble: String { Localization.translate(key: "Premium.GetPremium.Double", hash: 0xccfa28699a6e6493) }
    }

    enum preview {
        static func draggingAddItems(_ p1: Int) -> String { Localization.translate(key: "Preview.Dragging.AddItems_other", pluralHashes: .init(zeroHolder: 0xd1456bdc5b602aa7, zero: 0xf992eb8f041e532c, one: 0x82ea45fab98bb865, two: 0xc66c9420adbcd63b, few: 0x09d79e91a425528d, many: 0xf48c7ab621323b6a, other: 0x0adc349db88acd91), [p1]) }
    }

    enum previewSender {
        static var archive: String { Localization.translate(key: "PreviewSender.Archive", hash: 0x96f55661254ff9e3) }
        static var captionPlaceholder: String { Localization.translate(key: "PreviewSender.CaptionPlaceholder", hash: 0x1f75759db94addbf) }
        static var changeVideoCover: String { Localization.translate(key: "PreviewSender.ChangeVideoCover", hash: 0xfd9ecd6f1f010606) }
        static var commentPlaceholder: String { Localization.translate(key: "PreviewSender.CommentPlaceholder", hash: 0xfbc00381762d241d) }
        static var grouped: String { Localization.translate(key: "PreviewSender.Grouped", hash: 0x5de7c98bf0bc24f3) }
        static var makePaid: String { Localization.translate(key: "PreviewSender.MakePaid", hash: 0x71f3ada1a6c47e89) }
        static var moveTextDown: String { Localization.translate(key: "PreviewSender.MoveTextDown", hash: 0x893a2e12690c9fe4) }
        static var moveTextUp: String { Localization.translate(key: "PreviewSender.MoveTextUp", hash: 0x92e991da3a3f2ff2) }
        static var removePaid: String { Localization.translate(key: "PreviewSender.RemovePaid", hash: 0x77cdab0bc0b64017) }
        static var removeVideoCover: String { Localization.translate(key: "PreviewSender.RemoveVideoCover", hash: 0x2f8ad2066e5f8919) }
        static var sendAsFile: String { Localization.translate(key: "PreviewSender.SendAsFile", hash: 0x8caa7d4db51a4f41) }
        static var sendAsMedia: String { Localization.translate(key: "PreviewSender.SendAsMedia", hash: 0xc3465600650e23cf) }
        static var sendAsSpoiler: String { Localization.translate(key: "PreviewSender.SendAsSpoiler", hash: 0x87b1b7dae6328966) }
        static var spoilerTooltipDisable: String { Localization.translate(key: "PreviewSender.SpoilerTooltip.Disable", hash: 0xc69b8d18def258e0) }
        static var spoilerTooltipEnable: String { Localization.translate(key: "PreviewSender.SpoilerTooltip.Enable", hash: 0x908fa8ee46a80053) }
        static var titleArchive: String { Localization.translate(key: "PreviewSender.Title.Archive", hash: 0x538bc182fe45455a) }
        static var ungrouped: String { Localization.translate(key: "PreviewSender.Ungrouped", hash: 0xc41c7bd5477ed91d) }
        static var uploadVideoCover: String { Localization.translate(key: "PreviewSender.UploadVideoCover", hash: 0xee164d950e6607bf) }
    }

    enum slowMode {
        static var multipleError: String { Localization.translate(key: "SlowMode.Multiple.Error", hash: 0x35bfa58081c4ceaa) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum voiceOver {
        static var commonCancel: String { Localization.translate(key: "VoiceOver.Common.Cancel", hash: 0x80d05453abbc7f4d) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonCrop: String { Localization.translate(key: "VoiceOver.Common.Crop", hash: 0xa082b611cf9e57e6) }
        static var commonDelete: String { Localization.translate(key: "VoiceOver.Common.Delete", hash: 0x3498d28c1a529313) }
        static var commonDraw: String { Localization.translate(key: "VoiceOver.Common.Draw", hash: 0x829ad2e280acd248) }
        static var commonEdit: String { Localization.translate(key: "VoiceOver.Common.Edit", hash: 0xad7e1f22bfa8834f) }
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
        static var commonFile: String { Localization.translate(key: "VoiceOver.Common.File", hash: 0x9918581b0ebd50e4) }
        static func commonItemOf(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "VoiceOver.Common.ItemOf", hash: 0xc70a73818aabb338, [p1, p2]) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonMoveEarlier: String { Localization.translate(key: "VoiceOver.Common.MoveEarlier", hash: 0xd5c8a57ee45676dd) }
        static var commonMoveLater: String { Localization.translate(key: "VoiceOver.Common.MoveLater", hash: 0x09b33225ceb8417a) }
        static var commonMusic: String { Localization.translate(key: "VoiceOver.Common.Music", hash: 0xe1c35924079ff4b0) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static var commonSticker: String { Localization.translate(key: "VoiceOver.Common.Sticker", hash: 0x061db21fe4377450) }
        static var commonVideo: String { Localization.translate(key: "VoiceOver.Common.Video", hash: 0x8cfd3c0833120ebe) }
        static var commonVoiceMessage: String { Localization.translate(key: "VoiceOver.Common.VoiceMessage", hash: 0x2b00799f801419c1) }
        static var messageContextSend: String { Localization.translate(key: "VoiceOver.MessageContextSend", hash: 0xdce2ee904c787857) }
    }
}
