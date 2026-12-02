import Foundation
import Localization

enum L {
    enum alert {
        static var cancel: String { Localization.translate(key: "Alert.Cancel", hash: 0x3ba0fae77bb80253) }
        static var discard: String { Localization.translate(key: "Alert.Discard", hash: 0x63936fe1ce2f8a8c) }
        static var no: String { Localization.translate(key: "Alert.NO", hash: 0x44ee7d2e409db80c) }
    }

    enum audio {
        static var playlistAlertAddedToProfile: String { Localization.translate(key: "Audio.Playlist.Alert.AddedToProfile", hash: 0x73099c41bf398b48) }
        static var playlistAlertSavedSuccess: String { Localization.translate(key: "Audio.Playlist.Alert.SavedSuccess", hash: 0x22c5b5ebe14f352e) }
    }

    enum audioRecord {
        static var helpFixed: String { Localization.translate(key: "AudioRecord.Help.Fixed", hash: 0x16790d15b0327544) }
        static var helpPlain: String { Localization.translate(key: "AudioRecord.Help.Plain", hash: 0xfa8c803a2b3050da) }
    }

    enum chat {
        static var contextEdit1: String { Localization.translate(key: "Chat.Context.Edit1", hash: 0xc17017102527d99a) }
        static var openMessageNotExist: String { Localization.translate(key: "Chat.Open.MessageNotExist", hash: 0x7255546afa46b759) }
        static var payStarsConfirmCheckbox: String { Localization.translate(key: "Chat.PayStars.Confirm.Checkbox", hash: 0x11b83931343927c1) }
        static func payStarsConfirmMessages(_ p1: Int) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Messages_other", pluralHashes: .init(zeroHolder: 0x629207e6915081d7, zero: 0x22d3cc6251fda0fe, one: 0xac89d8da21780f1d, two: 0xecee7bdc6cba67e1, few: 0x42a1a7ecc4eebf77, many: 0xc4af51fa2d9bb015, other: 0x545267dc2cf144bc), [p1]) }
        static func payStarsConfirmPay(_ p1: Int) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Pay_other", pluralHashes: .init(zeroHolder: 0x63a09e82e7fad64b, zero: 0xd961d1787fd3215d, one: 0x086116200d946ca9, two: 0xb3dfecdf80bb4344, few: 0x71cbe029d47cdff4, many: 0x974aa59c01805cca, other: 0x406c3b48d982c102), [p1]) }
        static func payStarsConfirmText(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Chat.PayStars.Confirm.Text", hash: 0xd18683b82f8d00e0, [p1, p2, p3, p4]) }
        static var payStarsConfirmTitle: String { Localization.translate(key: "Chat.PayStars.Confirm.Title", hash: 0x536320ff3079073b) }
        static var recordingCancel: String { Localization.translate(key: "Chat.Recording.Cancel", hash: 0xd0287b771733e51a) }
        static var richTextShowMore: String { Localization.translate(key: "Chat.RichText.ShowMore", hash: 0x50e1a5f1a9fced6f) }
        static func sendVoicePrivacyError(_ p1: String) -> String { Localization.translate(key: "Chat.SendVoice.PrivacyError", hash: 0x0cc460c8560f6cf4, [p1]) }
    }

    enum chatList {
        static func archiveStoryCount(_ p1: Int) -> String { Localization.translate(key: "ChatList.ArchiveStory.Count_other", pluralHashes: .init(zeroHolder: 0xe46d64d65e554156, zero: 0x408a009cdc397ed4, one: 0xf775a54575a3e18f, two: 0x9a5f9216690b150c, few: 0x88a8b87f4e47d442, many: 0x021dbfbb9347b460, other: 0xeaaa08f0c3324ab8), [p1]) }
    }

    enum emojiPack {
        static var premiumAlert: String { Localization.translate(key: "EmojiPack.PremiumAlert", hash: 0x112be67b99a3080d) }
    }

    enum inAppLinks {
        static var confirmOpenExternalOK: String { Localization.translate(key: "InAppLinks.Confirm.OpenExternal.OK", hash: 0xbd07a9a13acda299) }
    }

    enum locationPreview {
        static func distanceAway(_ p1: String) -> String { Localization.translate(key: "LocationPreview.DistanceAway", hash: 0xbdbff2b095e5efdd, [p1]) }
        static var location: String { Localization.translate(key: "LocationPreview.Location", hash: 0x3969a5e4bce95cbd) }
        static var openInMaps: String { Localization.translate(key: "LocationPreview.OpenInMaps", hash: 0xda661f66acb2d0f1) }
    }

    enum login {
        static var connectionErrorTryAgain: String { Localization.translate(key: "Login.ConnectionError.TryAgain", hash: 0x8022f5609f16c126) }
    }

    enum mediaCell {
        static var unsupported: String { Localization.translate(key: "MediaCell.Unsupported", hash: 0x4e557f7d3a92fa26) }
    }

    enum message {
        static var contextDelete: String { Localization.translate(key: "Message.Context.Delete", hash: 0x98a7312a9c7af11b) }
        static var contextPin: String { Localization.translate(key: "Message.Context.Pin", hash: 0xcda5d2986dc8b6ce) }
        static var contextSelect: String { Localization.translate(key: "Message.Context.Select", hash: 0xb5ea8fb04be1be8d) }
        static var contextUnpin: String { Localization.translate(key: "Message.Context.Unpin", hash: 0x13ef4fb4aa5339d4) }
    }

    enum messages {
        static var placeholderSentMessageSmall: String { Localization.translate(key: "Messages.Placeholder.SentMessage.Small", hash: 0xe783d3a43bd61425) }
    }

    enum modal {
        static var cancel: String { Localization.translate(key: "Modal.Cancel", hash: 0x52e26c86dec9f437) }
        static var copyLink: String { Localization.translate(key: "Modal.CopyLink", hash: 0xb2f8f58f220c8c98) }
        static var delete: String { Localization.translate(key: "Modal.Delete", hash: 0x5a8739a5da0f2975) }
        static var done: String { Localization.translate(key: "Modal.Done", hash: 0xfe2c5945525e8101) }
        static var share: String { Localization.translate(key: "Modal.Share", hash: 0xf70fa54a581bb2f4) }
    }

    enum navigation {
        static var done: String { Localization.translate(key: "Navigation.Done", hash: 0x229df821c93d785c) }
        static var next: String { Localization.translate(key: "Navigation.Next", hash: 0xc0c0e8a8b69c8b4c) }
    }

    enum previewSender {
        static var captionPlaceholder: String { Localization.translate(key: "PreviewSender.CaptionPlaceholder", hash: 0x1f75759db94addbf) }
    }

    enum report {
        static var complicatedStoryTitle: String { Localization.translate(key: "Report.Complicated.Story.Title", hash: 0xec6716c8c2305796) }
    }

    enum reportReason {
        static var report: String { Localization.translate(key: "ReportReason.Report", hash: 0x7f759f4ff7ab302c) }
    }

    enum searchField {
        static var search: String { Localization.translate(key: "SearchField.Search", hash: 0x558e93b602a1505a) }
    }

    enum selectStory {
        static var accept: String { Localization.translate(key: "SelectStory.Accept", hash: 0x534505b14f2a137f) }
        static var limitReached: String { Localization.translate(key: "SelectStory.LimitReached", hash: 0x25122b0d7c2b3737) }
        static var title: String { Localization.translate(key: "SelectStory.Title", hash: 0xab68d0b02f69978e) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum star {
        static func listItemCount(_ p1: Int) -> String { Localization.translate(key: "Star.List.Item.Count_other", pluralHashes: .init(zeroHolder: 0x563f1baa1ff6ca0b, zero: 0x356a81d55e161954, one: 0x9a33c4f8a275f873, two: 0x2a77301738cc54ea, few: 0xc4b02c38c2d142c5, many: 0xe168436bcde7cda7, other: 0x421702dcfa8bf6fe), [p1]) }
    }

    enum stories {
        static func foundListFromLocation(_ p1: Int) -> String { Localization.translate(key: "Stories.FoundList.FromLocation_other", pluralHashes: .init(zeroHolder: 0xc12bc937a420cb9e, zero: 0x803f1c5033fa7820, one: 0x8fe586e2a2f42b8a, two: 0x48f7c7ca614146a0, few: 0x07322c3548f99b95, many: 0x64046d191724b5ff, other: 0x129b431229316a81), [p1]) }
        static var foundListFromLocationZeroValueHolder: String { Localization.translate(key: "Stories.FoundList.FromLocation_ZeroValueHolder", hash: 0xc12bc937a420cb9e) }
        static var foundListNotFound: String { Localization.translate(key: "Stories.FoundList.NotFound", hash: 0x102792cafa19ae37) }
    }

    enum story {
        static var alertNoReactionsChannels: String { Localization.translate(key: "Story.Alert.NoReactions.Channels", hash: 0xa2b1119c4942990b) }
        static var alertNoViews: String { Localization.translate(key: "Story.Alert.NoViews", hash: 0x6751b74b70e4ae01) }
        static var alertViewsExpired: String { Localization.translate(key: "Story.Alert.ViewsExpired", hash: 0x255cb18f609856b2) }
        static var avatarContextOpenChannel: String { Localization.translate(key: "Story.AvatarContext.OpenChannel", hash: 0x2fad5bdcccdc660d) }
        static var avatarContextSendMessage: String { Localization.translate(key: "Story.AvatarContext.SendMessage", hash: 0x4528bad9058977e3) }
        static var channelInputRemoveFromProfile: String { Localization.translate(key: "Story.ChannelInput.RemoveFromProfile", hash: 0xf7ecc171ecb80441) }
        static var channelInputSaveToProfile: String { Localization.translate(key: "Story.ChannelInput.SaveToProfile", hash: 0xb590710f98dea92d) }
        static var confirmDelete: String { Localization.translate(key: "Story.Confirm.Delete", hash: 0x36af8f7aa5fae4b5) }
        static var contextIncreaseQuality: String { Localization.translate(key: "Story.Context.IncreaseQuality", hash: 0xa24bd6dc87eae87e) }
        static var contextIncreaseQualityTooltipText: String { Localization.translate(key: "Story.Context.IncreaseQuality.Tooltip.Text", hash: 0x8de5b887371b40d5) }
        static var contextIncreaseQualityTooltipTitle: String { Localization.translate(key: "Story.Context.IncreaseQuality.Tooltip.Title", hash: 0x53df515977b2e555) }
        static var contextLowerQuality: String { Localization.translate(key: "Story.Context.LowerQuality", hash: 0xae876368c3a0e33a) }
        static var contextLowerQualityTooltipText: String { Localization.translate(key: "Story.Context.LowerQuality.Tooltip.Text", hash: 0x5312863eb443568b) }
        static var contextLowerQualityTooltipTitle: String { Localization.translate(key: "Story.Context.LowerQuality.Tooltip.Title", hash: 0x641a257e9b2173d4) }
        static var controlsEdited: String { Localization.translate(key: "Story.Controls.Edited", hash: 0x99aa2c70d3316808) }
        static var controlsLiveStreamLoading: String { Localization.translate(key: "Story.Controls.LiveStream.Loading", hash: 0xb4e46ca372667f44) }
        static func controlsLiveStreamWatching(_ p1: Int) -> String { Localization.translate(key: "Story.Controls.LiveStream.Watching_other", pluralHashes: .init(zeroHolder: 0x09ab33be40353e3d, zero: 0x0bda4644b7011905, one: 0x186c7d042c211c9f, two: 0x47906bc21b8dcc50, few: 0xbd9d30d1f64cbb8f, many: 0x8f9e91f98370cfb9, other: 0x212e53f53ae54e1f), [p1]) }
        static var controlsMenuArchive: String { Localization.translate(key: "Story.Controls.Menu.Archive", hash: 0xc4046da7dcec952f) }
        static var controlsMenuCopyLink: String { Localization.translate(key: "Story.Controls.Menu.CopyLink", hash: 0xd6fd9ff29ac4ed4c) }
        static var controlsMenuReport: String { Localization.translate(key: "Story.Controls.Menu.Report", hash: 0x1530b5b0b13b7e0e) }
        static var controlsMenuShare: String { Localization.translate(key: "Story.Controls.Menu.Share", hash: 0x75e5ab1eb10a48f2) }
        static var controlsMenuStatistics: String { Localization.translate(key: "Story.Controls.Menu.Statistics", hash: 0x0cf26716e96e2fc1) }
        static var controlsMenuStealtMode: String { Localization.translate(key: "Story.Controls.Menu.StealtMode", hash: 0xe588a517c1636826) }
        static var controlsMenuUnarchive: String { Localization.translate(key: "Story.Controls.Menu.Unarchive", hash: 0x1d240706ae5f6bbc) }
        static var controlsVideoNoSound: String { Localization.translate(key: "Story.Controls.VideoNoSound", hash: 0xae8beb03d6584db2) }
        static var controlsYourStory: String { Localization.translate(key: "Story.Controls.YourStory", hash: 0x9006df576da761a7) }
        static var creationRenderingAll: String { Localization.translate(key: "Story.CreationRendering.All", hash: 0x9970986ff50945c1) }
        static var creationRenderingBlue: String { Localization.translate(key: "Story.CreationRendering.Blue", hash: 0x03d8ab5f89981ea4) }
        static var creationRenderingBrightness: String { Localization.translate(key: "Story.CreationRendering.Brightness", hash: 0xfe6e5f6cd51bd3ab) }
        static var creationRenderingContrast: String { Localization.translate(key: "Story.CreationRendering.Contrast", hash: 0x65d8ee6dfc88bd8e) }
        static var creationRenderingEnhance: String { Localization.translate(key: "Story.CreationRendering.Enhance", hash: 0xae03d9f88e9e15bc) }
        static var creationRenderingFade: String { Localization.translate(key: "Story.CreationRendering.Fade", hash: 0x10b233911b552528) }
        static var creationRenderingGrain: String { Localization.translate(key: "Story.CreationRendering.Grain", hash: 0x9fd71ebc435223f1) }
        static var creationRenderingGreen: String { Localization.translate(key: "Story.CreationRendering.Green", hash: 0x2dff4fec042dee23) }
        static var creationRenderingHighlights: String { Localization.translate(key: "Story.CreationRendering.Highlights", hash: 0x1e4395a5596e5a8e) }
        static var creationRenderingLinear: String { Localization.translate(key: "Story.CreationRendering.Linear", hash: 0x2f7ce54c5676addd) }
        static var creationRenderingOff: String { Localization.translate(key: "Story.CreationRendering.Off", hash: 0x7404a9c6ad25e42d) }
        static var creationRenderingRadial: String { Localization.translate(key: "Story.CreationRendering.Radial", hash: 0x6880e5f1a62d8127) }
        static var creationRenderingRed: String { Localization.translate(key: "Story.CreationRendering.Red", hash: 0x9d845b0fb008707b) }
        static var creationRenderingSaturation: String { Localization.translate(key: "Story.CreationRendering.Saturation", hash: 0xd4571450dfd65cdc) }
        static var creationRenderingShadows: String { Localization.translate(key: "Story.CreationRendering.Shadows", hash: 0xeb67ac6f463b81f8) }
        static var creationRenderingVignette: String { Localization.translate(key: "Story.CreationRendering.Vignette", hash: 0x743f079991966ad5) }
        static var creationRenderingWarmth: String { Localization.translate(key: "Story.CreationRendering.Warmth", hash: 0x2f1560a2dbcd7798) }
        static var creationViewAdjustments: String { Localization.translate(key: "Story.CreationView.Adjustments", hash: 0xde797dbe6fa6547c) }
        static var creationViewCaptureMode: String { Localization.translate(key: "Story.CreationView.CaptureMode", hash: 0x1f8c4c44ff024c3c) }
        static var creationViewChooseMedia: String { Localization.translate(key: "Story.CreationView.ChooseMedia", hash: 0xcc564fa9514c0446) }
        static var creationViewClipVolume: String { Localization.translate(key: "Story.CreationView.ClipVolume", hash: 0x0bba2b996d87e24f) }
        static var creationViewCollage: String { Localization.translate(key: "Story.CreationView.Collage", hash: 0xc083488e15b28194) }
        static func creationViewCollageProgress(_ p1: Int, _ p2: Int) -> String { Localization.translate(key: "Story.CreationView.CollageProgress_other", pluralHashes: .init(zeroHolder: 0x6487cae4ac81932f, zero: 0x918d003dd14db55e, one: 0xec7f4d12a31da9a1, two: 0x460296d5c0f03307, few: 0xf639619af4b86237, many: 0x4177b2bdaf02fdc0, other: 0x6519a9146f29f85c), [p1, p2]) }
        static var creationViewCrop: String { Localization.translate(key: "Story.CreationView.Crop", hash: 0xf9edaf35e267fcbe) }
        static var creationViewDrafts: String { Localization.translate(key: "Story.CreationView.Drafts", hash: 0x20a72a6bf1275b95) }
        static var creationViewDragTilesToReorder: String { Localization.translate(key: "Story.CreationView.DragTilesToReorder", hash: 0x6bf11a37931b26b7) }
        static var creationViewDraw: String { Localization.translate(key: "Story.CreationView.Draw", hash: 0xb25acef9d2f023be) }
        static var creationViewDropMediaToImport: String { Localization.translate(key: "Story.CreationView.DropMediaToImport", hash: 0xe58c88f4f7468e73) }
        static var creationViewDualCamera: String { Localization.translate(key: "Story.CreationView.DualCamera", hash: 0xc23689af9ca00608) }
        static var creationViewEditCollage: String { Localization.translate(key: "Story.CreationView.EditCollage", hash: 0x7516fe970ea8d367) }
        static var creationViewEnableCamera: String { Localization.translate(key: "Story.CreationView.EnableCamera", hash: 0x8d6de81abeed8c84) }
        static func creationViewEnhanceValue(_ p1: Int) -> String { Localization.translate(key: "Story.CreationView.EnhanceValue_other", pluralHashes: .init(zeroHolder: 0x2aaa12d65c827d91, zero: 0x3f41758abf3d31b9, one: 0xe50f7cc0f611a7e9, two: 0x30aa1d3c8c896a7e, few: 0x2cbae77a879ddbff, many: 0xfc290086afffad7e, other: 0xa8e95dbd802b6db0), [p1]) }
        static var creationViewMute: String { Localization.translate(key: "Story.CreationView.Mute", hash: 0x7aa0414d185c51ff) }
        static var creationViewPause: String { Localization.translate(key: "Story.CreationView.Pause", hash: 0x319c955fbda761a8) }
        static var creationViewPauseClip: String { Localization.translate(key: "Story.CreationView.PauseClip", hash: 0x8edba9f77b54db96) }
        static var creationViewPlay: String { Localization.translate(key: "Story.CreationView.Play", hash: 0x34cb2adeba6aadd1) }
        static var creationViewPlayClip: String { Localization.translate(key: "Story.CreationView.PlayClip", hash: 0x79f30b3164c1111f) }
        static var creationViewPositionAndZoom: String { Localization.translate(key: "Story.CreationView.PositionAndZoom", hash: 0xbc0d290630dfc4c0) }
        static var creationViewRecordVideoNote: String { Localization.translate(key: "Story.CreationView.RecordVideoNote", hash: 0x79e88bc14ca1ede1) }
        static var creationViewRemoveVideoNote: String { Localization.translate(key: "Story.CreationView.RemoveVideoNote", hash: 0x4cd0bc15be2409b1) }
        static var creationViewSaveMedia: String { Localization.translate(key: "Story.CreationView.SaveMedia", hash: 0x765d9d9aa9a9c268) }
        static var creationViewSoundtrackVolume: String { Localization.translate(key: "Story.CreationView.SoundtrackVolume", hash: 0x6ef44af4a3545619) }
        static var creationViewStickers: String { Localization.translate(key: "Story.CreationView.Stickers", hash: 0x504eef2436c27934) }
        static var creationViewStopVideoNote: String { Localization.translate(key: "Story.CreationView.StopVideoNote", hash: 0xa23641e80e4d3aa3) }
        static var creationViewStoryCaption: String { Localization.translate(key: "Story.CreationView.StoryCaption", hash: 0x7b87d08949e6e8d6) }
        static var creationViewStoryDuration: String { Localization.translate(key: "Story.CreationView.StoryDuration", hash: 0x0b56500d497e107c) }
        static var creationViewStoryPreview: String { Localization.translate(key: "Story.CreationView.StoryPreview", hash: 0x3de8d9e1db897fdf) }
        static var creationViewSwitchCamera: String { Localization.translate(key: "Story.CreationView.SwitchCamera", hash: 0x4b90da7e1a332f25) }
        static var creationViewText: String { Localization.translate(key: "Story.CreationView.Text", hash: 0x890837cc423fcb4e) }
        static var creationViewUnmute: String { Localization.translate(key: "Story.CreationView.Unmute", hash: 0x16dba572d68facac) }
        static var inputAttach: String { Localization.translate(key: "Story.Input.Attach", hash: 0xcf16ee5f90f373b0) }
        static var inputCantShare: String { Localization.translate(key: "Story.Input.CantShare", hash: 0xd5a563e6c3a43a72) }
        static var inputEmojiLimitReached: String { Localization.translate(key: "Story.Input.EmojiLimitReached", hash: 0xfedbccc073d16bff) }
        static var inputFile: String { Localization.translate(key: "Story.Input.File", hash: 0x1c57fb5b100210cc) }
        static var inputGroupPlaceholder: String { Localization.translate(key: "Story.Input.Group.Placeholder", hash: 0xd210981a5e19dc38) }
        static var inputPlaceholder: String { Localization.translate(key: "Story.Input.Placeholder", hash: 0x89c3fda1b62b5682) }
        static var listViewCannotBeShared: String { Localization.translate(key: "Story.ListView.CannotBeShared", hash: 0x2784d1fa8001bc4e) }
        static var liveStreamAdditionalActions: String { Localization.translate(key: "Story.LiveStream.AdditionalActions", hash: 0xc3741629e04aebbc) }
        static var liveStreamDeleteMessage: String { Localization.translate(key: "Story.LiveStream.DeleteMessage", hash: 0x371ecac9a2ea8535) }
        static var liveStreamInputCommentsDisabled: String { Localization.translate(key: "Story.LiveStream.Input.CommentsDisabled", hash: 0x121920b5746e9d1f) }
        static var liveStreamInputEdit: String { Localization.translate(key: "Story.LiveStream.Input.Edit", hash: 0xeb9e0da189e06cb1) }
        static var liveStreamInputEmojiLimitReached: String { Localization.translate(key: "Story.LiveStream.Input.EmojiLimitReached", hash: 0x02e3761ad66a10a4) }
        static var liveStreamInputLimitReached: String { Localization.translate(key: "Story.LiveStream.Input.LimitReached", hash: 0x32698aa145577e88) }
        static var liveStreamInputReset: String { Localization.translate(key: "Story.LiveStream.Input.Reset", hash: 0x5b135a38553d298e) }
        static var liveStreamInputSend: String { Localization.translate(key: "Story.LiveStream.Input.Send", hash: 0x62f2d65b301dc97a) }
        static var liveStreamMessageAdmin: String { Localization.translate(key: "Story.LiveStream.Message.Admin", hash: 0x75a10d40bb9bc491) }
        static var liveStreamProceed: String { Localization.translate(key: "Story.LiveStream.Proceed", hash: 0x24898e9950f22d83) }
        static func liveStreamStarMessageAdd(_ p1: String) -> String { Localization.translate(key: "Story.LiveStream.StarMessage.Add", hash: 0xd4495e9c4e7fe8db, [p1]) }
        static var liveStreamStarMessageCharacters: String { Localization.translate(key: "Story.LiveStream.StarMessage.Characters", hash: 0x85ba19644bc3597e) }
        static var liveStreamStarMessageEmoji: String { Localization.translate(key: "Story.LiveStream.StarMessage.Emoji", hash: 0x466f1c86f0e32935) }
        static var liveStreamStarMessageHighlightAndPin: String { Localization.translate(key: "Story.LiveStream.StarMessage.HighlightAndPin", hash: 0x0491f7bb286d5797) }
        static func liveStreamStarMessageHighlightInfo(_ p1: String) -> String { Localization.translate(key: "Story.LiveStream.StarMessage.HighlightInfo", hash: 0xaf44173c886a8eb3, [p1]) }
        static var liveStreamStarMessagePinInChat: String { Localization.translate(key: "Story.LiveStream.StarMessage.PinInChat", hash: 0xa0d6feb066b4dbd6) }
        static var locationTitle: String { Localization.translate(key: "Story.Location.Title", hash: 0x31e24859a07bd409) }
        static var mediaUnsupported: String { Localization.translate(key: "Story.Media.Unsupported", hash: 0xb510f7ba5e16f09a) }
        static var myInputCopyLink: String { Localization.translate(key: "Story.MyInput.CopyLink", hash: 0x3e041f145541e5fd) }
        static func myInputLikes(_ p1: Int) -> String { Localization.translate(key: "Story.MyInput.Likes_other", pluralHashes: .init(zeroHolder: 0xd485ab6d2ae08f6e, zero: 0x1fbcf6c579220261, one: 0x3f901723cbd94e5f, two: 0x0279d82d83fb4b8b, few: 0xa955737593886cd2, many: 0x886e9f357fad02c4, other: 0xf922b401eb14f4f6), [p1]) }
        static var myInputRemoveFromProfile: String { Localization.translate(key: "Story.MyInput.RemoveFromProfile", hash: 0xa7289edbf84f2343) }
        static var myInputSaveMedia: String { Localization.translate(key: "Story.MyInput.SaveMedia", hash: 0xf1743102b5db7bd4) }
        static var myInputSaveToProfile: String { Localization.translate(key: "Story.MyInput.SaveToProfile", hash: 0x2a99bac3a6253044) }
        static var myInputShare: String { Localization.translate(key: "Story.MyInput.Share", hash: 0xad9bb98ad9780fac) }
        static func myInputViews(_ p1: Int) -> String { Localization.translate(key: "Story.MyInput.Views_other", pluralHashes: .init(zeroHolder: 0x71b4f9b3fbb89727, zero: 0xf3a656d1037148f9, one: 0x67e9964cfc901b01, two: 0xe89ee7941d6827b9, few: 0x29d2b811c4771677, many: 0xfa2ceb19adc4184a, other: 0xf0c31326329587be), [p1]) }
        static var noReplyInputNoReply: String { Localization.translate(key: "Story.NoReplyInput.NoReply", hash: 0x8fbf6b05d411a076) }
        static var privacyModalControllerActiveLimitReached: String { Localization.translate(key: "Story.PrivacyModalController.ActiveLimitReached", hash: 0xe5592a12d62aa4be) }
        static func privacyModalControllerCaptionLimit(_ p1: Int) -> String { Localization.translate(key: "Story.PrivacyModalController.CaptionLimit_other", pluralHashes: .init(zeroHolder: 0x48fe737a395fdf01, zero: 0xcf77ad896d0d745c, one: 0xefea3f9db1f944bf, two: 0x30972a78e27f463d, few: 0x78d05c6745ae4341, many: 0x30555dc4b4980a2d, other: 0xbcbb06ec2df29e18), [p1]) }
        static func privacyModalControllerKeepOnProfile(_ p1: String) -> String { Localization.translate(key: "Story.PrivacyModalController.KeepOnProfile", hash: 0xd4c80037dad15eb3, [p1]) }
        static var privacyModalControllerMediaPreparationFailed: String { Localization.translate(key: "Story.PrivacyModalController.MediaPreparationFailed", hash: 0x7427f5c2a3e89ec6) }
        static var privacyModalControllerMonthlyLimitReached: String { Localization.translate(key: "Story.PrivacyModalController.MonthlyLimitReached", hash: 0x7ffb7598787d466c) }
        static func privacyModalControllerRemainingStories(_ p1: Int) -> String { Localization.translate(key: "Story.PrivacyModalController.RemainingStories_other", pluralHashes: .init(zeroHolder: 0x6e9b653a4a90368a, zero: 0x7a2b63ee30c30cec, one: 0xb41df3f26c64956f, two: 0x88538fbbe81c9ccf, few: 0x0f2e4602080c9af3, many: 0x041fde23dd4c4e82, other: 0xc0f8ac83caf26392), [p1]) }
        static var privacyModalControllerUploadingStory: String { Localization.translate(key: "Story.PrivacyModalController.UploadingStory", hash: 0xe12de0d0d039213b) }
        static var privacyModalControllerWeeklyLimitReached: String { Localization.translate(key: "Story.PrivacyModalController.WeeklyLimitReached", hash: 0xd5e73bdef7b2e61c) }
        static func slowModePlaceholder(_ p1: String) -> String { Localization.translate(key: "Story.SlowMode.Placeholder", hash: 0xf314f7cec1cadbe0, [p1]) }
        static func stealthModeButtonAvailable(_ p1: String) -> String { Localization.translate(key: "Story.StealthMode.Button.Available", hash: 0x4c7be7eed4d082b5, [p1]) }
        static var stealthModeButtonEnable: String { Localization.translate(key: "Story.StealthMode.Button.Enable", hash: 0x3a2d63b771f254d2) }
        static var stealthModeButtonUnlock: String { Localization.translate(key: "Story.StealthMode.Button.Unlock", hash: 0x5a68d8c86729ef23) }
        static var stealthModeFirstInfo: String { Localization.translate(key: "Story.StealthMode.First.Info", hash: 0x2ef8c474a2c8352a) }
        static var stealthModeFirstTitle: String { Localization.translate(key: "Story.StealthMode.First.Title", hash: 0xcaefdccb4924560d) }
        static var stealthModeInfoSubscribe: String { Localization.translate(key: "Story.StealthMode.Info.Subscribe", hash: 0xbc46ba83ef3a72b8) }
        static var stealthModeInfoText: String { Localization.translate(key: "Story.StealthMode.Info.Text", hash: 0xe8a31c805b8c718f) }
        static func stealthModePlaceholder(_ p1: String) -> String { Localization.translate(key: "Story.StealthMode.Placeholder", hash: 0xaf77a76b37f6cfc5, [p1]) }
        static var stealthModeSecondInfo: String { Localization.translate(key: "Story.StealthMode.Second.Info", hash: 0x24aeea7d491bb76b) }
        static var stealthModeSecondTitle: String { Localization.translate(key: "Story.StealthMode.Second.Title", hash: 0x108572e1ee64fd8e) }
        static var stealthModeTitle: String { Localization.translate(key: "Story.StealthMode.Title", hash: 0x7ec5ebc952e915ce) }
        static func tooltipArchive(_ p1: String) -> String { Localization.translate(key: "Story.Tooltip.Archive", hash: 0xdd9569fc30659dca, [p1]) }
        static var tooltipAudioSent: String { Localization.translate(key: "Story.Tooltip.AudioSent", hash: 0xaf9610af596ce5b4) }
        static var tooltipButtonViewInChat: String { Localization.translate(key: "Story.Tooltip.Button.ViewInChat", hash: 0xc9a4408b0b4f846a) }
        static func tooltipCloseFriends(_ p1: String) -> String { Localization.translate(key: "Story.Tooltip.CloseFriends", hash: 0x2e7c6193231ba648, [p1]) }
        static func tooltipContacts(_ p1: String) -> String { Localization.translate(key: "Story.Tooltip.Contacts", hash: 0xe57737d7f11c1ec9, [p1]) }
        static var tooltipGifSent: String { Localization.translate(key: "Story.Tooltip.GifSent", hash: 0x5a7787daef20820b) }
        static var tooltipLinkCopied: String { Localization.translate(key: "Story.Tooltip.LinkCopied", hash: 0x490329a8e900bcc7) }
        static var tooltipMediaSent: String { Localization.translate(key: "Story.Tooltip.MediaSent", hash: 0xed7fc20360e49edf) }
        static var tooltipMessageSent: String { Localization.translate(key: "Story.Tooltip.MessageSent", hash: 0x7212680a24540932) }
        static var tooltipPhotoSent: String { Localization.translate(key: "Story.Tooltip.PhotoSent", hash: 0xe24a7f76b7795ec2) }
        static var tooltipReactionSent: String { Localization.translate(key: "Story.Tooltip.ReactionSent", hash: 0xa5ebbc9dc87b45c2) }
        static var tooltipRemovedFromProfile: String { Localization.translate(key: "Story.Tooltip.RemovedFromProfile", hash: 0x9210c669502f6577) }
        static var tooltipRemovedFromProfileChannel: String { Localization.translate(key: "Story.Tooltip.RemovedFromProfile.Channel", hash: 0x0a237465d8ab30e4) }
        static var tooltipRemovedTitle: String { Localization.translate(key: "Story.Tooltip.Removed.Title", hash: 0x94c61af46bd25ab2) }
        static var tooltipSaveToGalleryPremium: String { Localization.translate(key: "Story.Tooltip.SaveToGallery.Premium", hash: 0x829c3b00718bedb9) }
        static var tooltipSavedTitle: String { Localization.translate(key: "Story.Tooltip.Saved.Title", hash: 0xf2fe234bb26081d6) }
        static var tooltipSavedToProfile: String { Localization.translate(key: "Story.Tooltip.SavedToProfile", hash: 0xd905c1cc02f02142) }
        static var tooltipSavedToProfileChannel: String { Localization.translate(key: "Story.Tooltip.SavedToProfile.Channel", hash: 0x2fd9730a50e07a40) }
        static func tooltipSelectedContacts(_ p1: String) -> String { Localization.translate(key: "Story.Tooltip.SelectedContacts", hash: 0x16ead9f32a6fb306, [p1]) }
        static func tooltipStealthModeActivate(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Story.Tooltip.StealthMode.Activate", hash: 0xdd123be376e2b8e2, [p1, p2]) }
        static func tooltipStealthModeActive(_ p1: String) -> String { Localization.translate(key: "Story.Tooltip.StealthMode.Active", hash: 0x2034fa9ffdfab07b, [p1]) }
        static var tooltipStickerSent: String { Localization.translate(key: "Story.Tooltip.StickerSent", hash: 0xbcff3aa16deeec33) }
        static func tooltipUnarchive(_ p1: String) -> String { Localization.translate(key: "Story.Tooltip.Unarchive", hash: 0x335cc8336b97a384, [p1]) }
        static var tooltipVideoSent: String { Localization.translate(key: "Story.Tooltip.VideoSent", hash: 0xf3ec7b08d2eac1c4) }
        static var widgetOpenGift: String { Localization.translate(key: "Story.Widget.OpenGift", hash: 0xd95587c7fcd09b2a) }
    }

    enum storyChatListView {
        static var newStory: String { Localization.translate(key: "StoryChatListView.NewStory", hash: 0x612ac8574e37766e) }
    }

    enum storyCreationAdjustmentsView {
        static var adjust: String { Localization.translate(key: "StoryCreationAdjustmentsView.Adjust", hash: 0x00972a7223b0eda6) }
        static var blue: String { Localization.translate(key: "StoryCreationAdjustmentsView.Blue", hash: 0xce5203b6ef450f4b) }
        static var blur: String { Localization.translate(key: "StoryCreationAdjustmentsView.Blur", hash: 0x826fea857bbfb370) }
        static var blurIntensity: String { Localization.translate(key: "StoryCreationAdjustmentsView.BlurIntensity", hash: 0x6cf6502a59280873) }
        static var curves: String { Localization.translate(key: "StoryCreationAdjustmentsView.Curves", hash: 0x3fe61f93b4ee52ea) }
        static var cyan: String { Localization.translate(key: "StoryCreationAdjustmentsView.Cyan", hash: 0x83e8e958e7d48f30) }
        static var green: String { Localization.translate(key: "StoryCreationAdjustmentsView.Green", hash: 0x14ca178436b6b46a) }
        static var none: String { Localization.translate(key: "StoryCreationAdjustmentsView.None", hash: 0xcffbd6472a2aa3e4) }
        static var orange: String { Localization.translate(key: "StoryCreationAdjustmentsView.Orange", hash: 0x23d354484542d5dd) }
        static var purple: String { Localization.translate(key: "StoryCreationAdjustmentsView.Purple", hash: 0xac1554c61b344630) }
        static var red: String { Localization.translate(key: "StoryCreationAdjustmentsView.Red", hash: 0xc4156a002cae4509) }
        static var tint: String { Localization.translate(key: "StoryCreationAdjustmentsView.Tint", hash: 0x0f2e7c9f3b8c0120) }
        static var tintIntensity: String { Localization.translate(key: "StoryCreationAdjustmentsView.TintIntensity", hash: 0x5fbb5c4abc435549) }
        static var yellow: String { Localization.translate(key: "StoryCreationAdjustmentsView.Yellow", hash: 0xfb8341b8a7ee3d2d) }
    }

    enum storyCreationCamera {
        static var dragLeftToLock: String { Localization.translate(key: "StoryCreationCamera.DragLeftToLock", hash: 0x400914ec9b459fa0) }
        static var dragRightToSwitchCamera: String { Localization.translate(key: "StoryCreationCamera.DragRightToSwitchCamera", hash: 0x5d0eb04be761e451) }
        static var dragUpToZoom: String { Localization.translate(key: "StoryCreationCamera.DragUpToZoom", hash: 0xa17d1ae2a12a5a17) }
        static var recordVideo: String { Localization.translate(key: "StoryCreationCamera.RecordVideo", hash: 0x2fe29ca367e9b34e) }
        static var recordingDuration: String { Localization.translate(key: "StoryCreationCamera.RecordingDuration", hash: 0x8c9bf7f2bba5ce85) }
        static var releaseToLock: String { Localization.translate(key: "StoryCreationCamera.ReleaseToLock", hash: 0x0424ed3d36352f59) }
        static var stopRecording: String { Localization.translate(key: "StoryCreationCamera.StopRecording", hash: 0x0fee09c303c1a744) }
        static var takePhoto: String { Localization.translate(key: "StoryCreationCamera.TakePhoto", hash: 0x6fb49248cd86d2fa) }
    }

    enum storyCreationController {
        static var addAudio: String { Localization.translate(key: "StoryCreationController.AddAudio", hash: 0x716b3b7a3ffc0ab5) }
        static var audioOpenFailed: String { Localization.translate(key: "StoryCreationController.AudioOpenFailed", hash: 0xe386e2fdd7892da5) }
        static var cameraAccessOff: String { Localization.translate(key: "StoryCreationController.CameraAccessOff", hash: 0xa16c591ab372a2b5) }
        static var cameraAccessRequired: String { Localization.translate(key: "StoryCreationController.CameraAccessRequired", hash: 0x36cd0a759f77c86e) }
        static var chooseFiles: String { Localization.translate(key: "StoryCreationController.ChooseFiles", hash: 0xa79319110b0e9fa9) }
        static var chooseFromPhotos: String { Localization.translate(key: "StoryCreationController.ChooseFromPhotos", hash: 0xd8340fe03ff50218) }
        static var collageClipTrim: String { Localization.translate(key: "StoryCreationController.CollageClipTrim", hash: 0x02ada413ccac2ba8) }
        static var collageFileLimit: String { Localization.translate(key: "StoryCreationController.CollageFileLimit", hash: 0x56e65f325047c20a) }
        static func columns(_ p1: Int) -> String { Localization.translate(key: "StoryCreationController.Columns_other", pluralHashes: .init(zeroHolder: 0x9518a48c7d12954b, zero: 0xa81f8267beb46f91, one: 0xdf85daff36dea930, two: 0x1e472f79456f29b6, few: 0xe4dc5e14e4badc18, many: 0xb748d17c6ec3e370, other: 0xb91ee19a769e235b), [p1]) }
        static var combineCamerasFailed: String { Localization.translate(key: "StoryCreationController.CombineCamerasFailed", hash: 0xfb350810948a0e4b) }
        static var connectDualCamera: String { Localization.translate(key: "StoryCreationController.ConnectDualCamera", hash: 0x5db36b8b32393781) }
        static var discardCollage: String { Localization.translate(key: "StoryCreationController.DiscardCollage", hash: 0x6f9cb698537e73ed) }
        static var discardStoryConfirmation: String { Localization.translate(key: "StoryCreationController.DiscardStoryConfirmation", hash: 0x03417ed864f7d38a) }
        static var dualCamera: String { Localization.translate(key: "StoryCreationController.DualCamera", hash: 0x3637bc0bf4d16d64) }
        static var dualCameraOpenFailed: String { Localization.translate(key: "StoryCreationController.DualCameraOpenFailed", hash: 0x224abe1154f64416) }
        static var editAudio: String { Localization.translate(key: "StoryCreationController.EditAudio", hash: 0xfe67dac7a5f94bad) }
        static var editCameraInset: String { Localization.translate(key: "StoryCreationController.EditCameraInset", hash: 0xaeb745fc57a53adc) }
        static func editTile(_ p1: Int) -> String { Localization.translate(key: "StoryCreationController.EditTile_other", pluralHashes: .init(zeroHolder: 0x00f377f6a9d88430, zero: 0x505cddbf22e101eb, one: 0xd2a0cc831199ffad, two: 0x852899409874cc67, few: 0x5071b9fec7fc7d9f, many: 0x482a2a3326fffc45, other: 0x3f0f28ea1ff543bd), [p1]) }
        static var enableCameraOrChooseMedia: String { Localization.translate(key: "StoryCreationController.EnableCameraOrChooseMedia", hash: 0xd4c4d5c4da9865a2) }
        static var joinRecordingsFailed: String { Localization.translate(key: "StoryCreationController.JoinRecordingsFailed", hash: 0xaa8b42747caf16e1) }
        static var link: String { Localization.translate(key: "StoryCreationController.Link", hash: 0xd47ad0c5d10c0aee) }
        static var mediaOpenFailed: String { Localization.translate(key: "StoryCreationController.MediaOpenFailed", hash: 0xc2a940137a3c1350) }
        static var moveAudioToPlayhead: String { Localization.translate(key: "StoryCreationController.MoveAudioToPlayhead", hash: 0x148f8f745ee7b514) }
        static var noCameraAvailable: String { Localization.translate(key: "StoryCreationController.NoCameraAvailable", hash: 0x348167bcbec53d02) }
        static var off: String { Localization.translate(key: "StoryCreationController.Off", hash: 0x77e70e60bbc4fbf9) }
        static var on: String { Localization.translate(key: "StoryCreationController.On", hash: 0x70a0e61688d1f395) }
        static var openingCamera: String { Localization.translate(key: "StoryCreationController.OpeningCamera", hash: 0xa16218c13c4e94c4) }
        static var photo: String { Localization.translate(key: "StoryCreationController.Photo", hash: 0x4886479b1e96f7d4) }
        static var photosImportFailed: String { Localization.translate(key: "StoryCreationController.PhotosImportFailed", hash: 0x1afe79ec9f481a57) }
        static var photosImportPartiallyFailed: String { Localization.translate(key: "StoryCreationController.PhotosImportPartiallyFailed", hash: 0x994acaa1b9ae3f1c) }
        static var recordingZoomFailed: String { Localization.translate(key: "StoryCreationController.RecordingZoomFailed", hash: 0x44a00426d55b96af) }
        static var removeAudio: String { Localization.translate(key: "StoryCreationController.RemoveAudio", hash: 0xea57d11a4614b9b9) }
        static var removeCameraInset: String { Localization.translate(key: "StoryCreationController.RemoveCameraInset", hash: 0x1830d480213f1014) }
        static var removeLastTile: String { Localization.translate(key: "StoryCreationController.RemoveLastTile", hash: 0xd22a988b6ae78b67) }
        static var removeVideoNote: String { Localization.translate(key: "StoryCreationController.RemoveVideoNote", hash: 0x918f6d20cbeb5f77) }
        static var replaceAudio: String { Localization.translate(key: "StoryCreationController.ReplaceAudio", hash: 0xc9714161b3b78a07) }
        static var restoreCameraInset: String { Localization.translate(key: "StoryCreationController.RestoreCameraInset", hash: 0x31f18e90a4c454ee) }
        static func rows(_ p1: Int) -> String { Localization.translate(key: "StoryCreationController.Rows_other", pluralHashes: .init(zeroHolder: 0x48f369e5a45baa34, zero: 0xebb1d2600474dc0c, one: 0xaf084c89c2a849fa, two: 0x0c3d0f1db86af94f, few: 0xef82e690cb28e496, many: 0x863c492597b3b41d, other: 0xfcc7c19ff4e037a2), [p1]) }
        static var saveDraft: String { Localization.translate(key: "StoryCreationController.SaveDraft", hash: 0x0bcde54749b813cb) }
        static var saveDraftConfirmation: String { Localization.translate(key: "StoryCreationController.SaveDraftConfirmation", hash: 0xa2a87da8522f27d8) }
        static var saveDraftFailed: String { Localization.translate(key: "StoryCreationController.SaveDraftFailed", hash: 0xe5f7d95c33c09fdb) }
        static var soundtrackTrim: String { Localization.translate(key: "StoryCreationController.SoundtrackTrim", hash: 0x01e7eb09701063e4) }
        static var video: String { Localization.translate(key: "StoryCreationController.Video", hash: 0x1b20f2443d7f2e7e) }
        static var videoNoteCameraAccessRequired: String { Localization.translate(key: "StoryCreationController.VideoNoteCameraAccessRequired", hash: 0x018658ab8a44200f) }
        static var videoNoteCameraUnavailable: String { Localization.translate(key: "StoryCreationController.VideoNoteCameraUnavailable", hash: 0xf358a85432b5f139) }
        static var videoNoteRecordingFailed: String { Localization.translate(key: "StoryCreationController.VideoNoteRecordingFailed", hash: 0x89482cd79c68e361) }
        static var videoNoteTimeline: String { Localization.translate(key: "StoryCreationController.VideoNoteTimeline", hash: 0x7fa02ae925fa7c1b) }
        static var videoRecordingFailed: String { Localization.translate(key: "StoryCreationController.VideoRecordingFailed", hash: 0x267017b77d92bceb) }
    }

    enum storyInput {
        static func premiumRequiredState(_ p1: String) -> String { Localization.translate(key: "StoryInput.PremiumRequiredState", hash: 0x60212b91bb524042, [p1]) }
    }

    enum storyItem {
        static var textShowMore: String { Localization.translate(key: "StoryItem.Text.ShowMore", hash: 0x310fc9dc7e3e9d7a) }
    }

    enum storyList {
        static var contextArchive: String { Localization.translate(key: "StoryList.Context.Archive", hash: 0x872a20e07f1e5635) }
        static var contextArchivedStories: String { Localization.translate(key: "StoryList.Context.ArchivedStories", hash: 0x17e62e15dd241ccd) }
        static var contextOpenChannel: String { Localization.translate(key: "StoryList.Context.OpenChannel", hash: 0x8d0b82c6503b0587) }
        static var contextSavedStories: String { Localization.translate(key: "StoryList.Context.SavedStories", hash: 0x9f601da63f544a2a) }
        static var contextSendMessage: String { Localization.translate(key: "StoryList.Context.SendMessage", hash: 0xb767ec81502ae8a4) }
        static var contextUnarchive: String { Localization.translate(key: "StoryList.Context.Unarchive", hash: 0x4bde9d6d524a3ec3) }
        static var contextViewProfile: String { Localization.translate(key: "StoryList.Context.ViewProfile", hash: 0xab09facbff4e151c) }
        static func tooltipArchive(_ p1: String) -> String { Localization.translate(key: "StoryList.TooltipArchive", hash: 0x722844ba422d4d04, [p1]) }
        static func tooltipUnarchive(_ p1: String) -> String { Localization.translate(key: "StoryList.TooltipUnarchive", hash: 0xba19cac8caf30a80, [p1]) }
    }

    enum storyListView {
        static var addToProfile: String { Localization.translate(key: "StoryListView.AddToProfile", hash: 0x6c55c20b81f3b32c) }
        static var addToSavedMessages: String { Localization.translate(key: "StoryListView.AddToSavedMessages", hash: 0xc0b3e578228ce0c7) }
    }

    enum storyMedia {
        static var albumAdd: String { Localization.translate(key: "StoryMedia.Album.Add", hash: 0x50cbbf0b0fa84e63) }
        static func albumAlertAdded(_ p1: String) -> String { Localization.translate(key: "StoryMedia.Album.Alert.Added", hash: 0xdb84fb52a45c3ed8, [p1]) }
        static func albumAlertRemoved(_ p1: String) -> String { Localization.translate(key: "StoryMedia.Album.Alert.Removed", hash: 0x6712f6a3ef005d5c, [p1]) }
        static var albumAll: String { Localization.translate(key: "StoryMedia.Album.All", hash: 0x9222b3142f4bec3f) }
        static var albumButtonAddStories: String { Localization.translate(key: "StoryMedia.Album.Button.AddStories", hash: 0x9264762eb55ffd70) }
        static var albumContextMenuAddFolder: String { Localization.translate(key: "StoryMedia.Album.ContextMenu.AddFolder", hash: 0x623de69ced687a82) }
        static var albumContextMenuAddStories: String { Localization.translate(key: "StoryMedia.Album.ContextMenu.AddStories", hash: 0x7bab80b7e4203e81) }
        static var albumContextMenuAddToAlbum: String { Localization.translate(key: "StoryMedia.Album.ContextMenu.AddToAlbum", hash: 0x8f78b24d568b898f) }
        static var albumContextMenuDelete: String { Localization.translate(key: "StoryMedia.Album.ContextMenu.Delete", hash: 0x3a014ac6bb8d6129) }
        static func albumContextMenuDeleteConfirm(_ p1: String) -> String { Localization.translate(key: "StoryMedia.Album.ContextMenu.Delete.Confirm", hash: 0x377c783861f23ce0, [p1]) }
        static var albumContextMenuNewAlbum: String { Localization.translate(key: "StoryMedia.Album.ContextMenu.NewAlbum", hash: 0x70d394f4fffa11f1) }
        static var albumContextMenuRename: String { Localization.translate(key: "StoryMedia.Album.ContextMenu.Rename", hash: 0x98230f04bca4f4ee) }
        static var albumEmptyAction: String { Localization.translate(key: "StoryMedia.Album.Empty.Action", hash: 0x2bf143bfc0111b77) }
        static var albumEmptyHeader: String { Localization.translate(key: "StoryMedia.Album.Empty.Header", hash: 0x4944891d2849b5c2) }
        static var albumEmptyText: String { Localization.translate(key: "StoryMedia.Album.Empty.Text", hash: 0x7d048110d5812ae0) }
        static var albumNewInfo: String { Localization.translate(key: "StoryMedia.Album.New.Info", hash: 0xec81cffe0e2a71d9) }
        static var albumNewOk: String { Localization.translate(key: "StoryMedia.Album.New.Ok", hash: 0x07dc194043c678f0) }
        static var albumNewPlaceholder: String { Localization.translate(key: "StoryMedia.Album.New.Placeholder", hash: 0x7d33f894742b68f2) }
        static var albumNewTitle: String { Localization.translate(key: "StoryMedia.Album.New.Title", hash: 0xa5dc0fc829c11229) }
        static var albumUpdateInfo: String { Localization.translate(key: "StoryMedia.Album.Update.Info", hash: 0xd25369cd880ffcb0) }
        static var albumUpdateOk: String { Localization.translate(key: "StoryMedia.Album.Update.Ok", hash: 0xc60e2919ff313f77) }
        static var albumUpdatePlaceholder: String { Localization.translate(key: "StoryMedia.Album.Update.Placeholder", hash: 0x16a4ea4fd853eaed) }
        static var albumUpdateSuccess: String { Localization.translate(key: "StoryMedia.Album.Update.Success", hash: 0x80b5ef7379b9025f) }
        static var albumUpdateTitle: String { Localization.translate(key: "StoryMedia.Album.Update.Title", hash: 0x896b9f3c034e2872) }
        static var archive: String { Localization.translate(key: "StoryMedia.Archive", hash: 0x0ad871b44119c95f) }
        static var archiveEmptyText: String { Localization.translate(key: "StoryMedia.Archive.Empty.Text", hash: 0x50effb8c22b7bdb2) }
        static var archiveEmptyTitle: String { Localization.translate(key: "StoryMedia.Archive.Empty.Title", hash: 0x62be7014f0413f71) }
        static var archiveText: String { Localization.translate(key: "StoryMedia.ArchiveText", hash: 0x13dae29ce7b04d4e) }
        static var contextArchive: String { Localization.translate(key: "StoryMedia.Context.Archive", hash: 0x7e0d94593bef5fcd) }
        static func deleteConfirm(_ p1: Int) -> String { Localization.translate(key: "StoryMedia.DeleteConfirm_other", pluralHashes: .init(zeroHolder: 0xe885be10f0cf2b9d, zero: 0xed9ee784028adccf, one: 0xc156ac7577f71e18, two: 0xbf6f27e61f64807f, few: 0xce1a57d1121e57a0, many: 0x7bf8ee3e4b5d0be1, other: 0x6dfbef744b160ec4), [p1]) }
        static var done: String { Localization.translate(key: "StoryMedia.Done", hash: 0xcb86a860bf808a45) }
        static var emptyOpen: String { Localization.translate(key: "StoryMedia.Empty.Open", hash: 0x58a413123721fd8f) }
        static var emptyText: String { Localization.translate(key: "StoryMedia.Empty.Text", hash: 0xfed02a26086c1d05) }
        static var emptyTitle: String { Localization.translate(key: "StoryMedia.Empty.Title", hash: 0xf4782d003d80ae7b) }
        static var select: String { Localization.translate(key: "StoryMedia.Select", hash: 0x5dc68dce56df8fca) }
        static var titleArchive: String { Localization.translate(key: "StoryMedia.Title.Archive", hash: 0x7793918d8acd1168) }
        static var titleMyStories: String { Localization.translate(key: "StoryMedia.Title.MyStories", hash: 0xa11ee7fa68b09450) }
        static func tooltipLimit(_ p1: Int) -> String { Localization.translate(key: "StoryMedia.Tooltip.Limit_other", pluralHashes: .init(zeroHolder: 0xb2bd40011a2aff67, zero: 0x7e5a4033d4b6414b, one: 0x7e9b02a7ed507325, two: 0xa9f129da3ecf20e1, few: 0x65b6daffaed952db, many: 0xc407eca1d6371953, other: 0xe520adf2c71bf4b9), [p1]) }
        static func tooltipPinned(_ p1: Int) -> String { Localization.translate(key: "StoryMedia.Tooltip.Pinned_other", pluralHashes: .init(zeroHolder: 0x68393f050275ba1b, zero: 0x835d508e37679e01, one: 0xa38a1d74b4e76303, two: 0x9f1d069e32518318, few: 0x317a0e1943352606, many: 0x227b89b95ace3caa, other: 0xc9dc252ed71e4b9b), [p1]) }
        static func tooltipUnpinned(_ p1: Int) -> String { Localization.translate(key: "StoryMedia.Tooltip.Unpinned_other", pluralHashes: .init(zeroHolder: 0x5fac1c9a8c8b107e, zero: 0x627b55c3dc1af541, one: 0x059a79d6dda8529b, two: 0x27ddb6476114dc7a, few: 0x05e0787f7a99502c, many: 0x49895ede066d0f4a, other: 0x73dd6a4489cce477), [p1]) }
        static var unarchive: String { Localization.translate(key: "StoryMedia.Unarchive", hash: 0x1452f32d2e9dbafa) }
    }

    enum storyPrivacy {
        static var allowScreenshot: String { Localization.translate(key: "StoryPrivacy.AllowScreenshot", hash: 0xf8bfc24fbdd786bd) }
        static var basicInfo: String { Localization.translate(key: "StoryPrivacy.BasicInfo", hash: 0xaecc599f45e2029f) }
        static var choose: String { Localization.translate(key: "StoryPrivacy.Choose", hash: 0x1b98a6bf9f6f592b) }
        static var closeFriends: String { Localization.translate(key: "StoryPrivacy.CloseFriends", hash: 0x1ba8d426f2bdbc4b) }
        static var contacts: String { Localization.translate(key: "StoryPrivacy.Contacts", hash: 0xdf71358840170326) }
        static var contextPostAs: String { Localization.translate(key: "StoryPrivacy.Context.PostAs", hash: 0x8df195254413ef3a) }
        static var editList: String { Localization.translate(key: "StoryPrivacy.EditList", hash: 0x0272ccbabbebb261) }
        static var everyone: String { Localization.translate(key: "StoryPrivacy.Everyone", hash: 0x9397755b42f467bc) }
        static func exceptPeople(_ p1: String) -> String { Localization.translate(key: "StoryPrivacy.ExceptPeople", hash: 0x0f23a81a6212cb4a, [p1]) }
        static var excludePeople: String { Localization.translate(key: "StoryPrivacy.ExcludePeople", hash: 0x829defa6ad81e765) }
        static func grayListMain(_ p1: String) -> String { Localization.translate(key: "StoryPrivacy.GrayList_Main", hash: 0x9564d98067dae87b, [p1]) }
        static var grayListPart1: String { Localization.translate(key: "StoryPrivacy.GrayList_Part1", hash: 0xf0d63e771b0f32b7) }
        static func grayListPerson(_ p1: Int) -> String { Localization.translate(key: "StoryPrivacy.GrayListPerson_other", pluralHashes: .init(zeroHolder: 0xae836472de8f98d8, zero: 0x0a18526348d3f420, one: 0xb406b830b7114a4e, two: 0x61dc207facb49c1f, few: 0x81f51901acdf13b4, many: 0x099bd0d708fd2590, other: 0xf879013e267be1a9), [p1]) }
        static func peopleList(_ p1: Int) -> String { Localization.translate(key: "StoryPrivacy.PeopleList_other", pluralHashes: .init(zeroHolder: 0xd2df90e07162e55d, zero: 0x35b28d2f72fe5342, one: 0x04be862f5745e71b, two: 0x3cdd601ddc39b5fe, few: 0x72588ff4b5478755, many: 0xc289425269d1f549, other: 0x645aab31acc2457a), [p1]) }
        static var personalAccount: String { Localization.translate(key: "StoryPrivacy.PersonalAccount", hash: 0x69d3a4e0e5d7656c) }
        static var postStoryAs: String { Localization.translate(key: "StoryPrivacy.PostStoryAs", hash: 0x835d18a62961b9dd) }
        static var postToMyProfile: String { Localization.translate(key: "StoryPrivacy.PostToMyProfile", hash: 0x00b61527059065b7) }
        static var revealInfo: String { Localization.translate(key: "StoryPrivacy.Reveal.Info", hash: 0x16e08e42d18f7f41) }
        static var revealTitle: String { Localization.translate(key: "StoryPrivacy.Reveal.Title", hash: 0xec271be324ba46f8) }
        static var savePrivacy: String { Localization.translate(key: "StoryPrivacy.Save.Privacy", hash: 0x6c427bc6958c3f2c) }
        static var saveRepost: String { Localization.translate(key: "StoryPrivacy.Save.Repost", hash: 0xfbb44241dd9f7e8e) }
        static var selectHideFrom: String { Localization.translate(key: "StoryPrivacy.Select.HideFrom", hash: 0x82224bf623d7b097) }
        static var selectTitleCloseFriends: String { Localization.translate(key: "StoryPrivacy.Select.Title.CloseFriends", hash: 0xf099588488ab16c4) }
        static var selectTitleContacts: String { Localization.translate(key: "StoryPrivacy.Select.Title.Contacts", hash: 0x9d4acaaf98c9ff63) }
        static var selectTitleNobody: String { Localization.translate(key: "StoryPrivacy.Select.Title.Nobody", hash: 0x8a2cad2f636ea4af) }
        static var selectUsers: String { Localization.translate(key: "StoryPrivacy.SelectUsers", hash: 0x9b226d60574efb0d) }
        static var titlePrivacy: String { Localization.translate(key: "StoryPrivacy.Title.Privacy", hash: 0xaad14d422263f2b2) }
        static var titleRepost: String { Localization.translate(key: "StoryPrivacy.Title.Repost", hash: 0x5571abd6232e4ad4) }
        static var whoCanViewStory: String { Localization.translate(key: "StoryPrivacy.WhoCanViewStory", hash: 0xc909ecea27ad24c1) }
    }

    enum storySearch {
        static func subtitle(_ p1: Int) -> String { Localization.translate(key: "StorySearch.Subtitle_other", pluralHashes: .init(zeroHolder: 0x8ff60599af2f8053, zero: 0x399b43800d84e99f, one: 0xc8396750b429196b, two: 0x478ae2689396aec5, few: 0xdcb8172b2d380cac, many: 0x4b4bd531b1be6ed8, other: 0x167343f06f27b5be), [p1]) }
    }

    enum storyView {
        static var contextMenuBlock: String { Localization.translate(key: "StoryView.ContextMenu.Block", hash: 0x76a605cc88d7a1d0) }
        static var contextMenuDeleteContact: String { Localization.translate(key: "StoryView.ContextMenu.DeleteContact", hash: 0xb5f27c6530e6b546) }
        static func contextMenuHideMyStories(_ p1: String) -> String { Localization.translate(key: "StoryView.ContextMenu.HideMyStories", hash: 0x0d5506f6c0e31555, [p1]) }
        static func contextMenuShowMyStories(_ p1: String) -> String { Localization.translate(key: "StoryView.ContextMenu.ShowMyStories", hash: 0xd3fff1c970a99c02, [p1]) }
        static var contextMenuUnblock: String { Localization.translate(key: "StoryView.ContextMenu.Unblock", hash: 0x0ffe33768e6ef861) }
        static var mediaAreaOpenUrl: String { Localization.translate(key: "StoryView.MediaArea.OpenUrl", hash: 0x7c2bdbd908066de2) }
        static var mediaAreaViewLocation: String { Localization.translate(key: "StoryView.MediaArea.ViewLocation", hash: 0xc5128cea5982ff93) }
        static var mediaAreaViewMessage: String { Localization.translate(key: "StoryView.MediaArea.ViewMessage", hash: 0x4cc4e94e2a4e3f26) }
    }

    enum storyViewers {
        static var all: String { Localization.translate(key: "StoryViewers.All", hash: 0x1923a73da2d93ee8) }
        static var contacts: String { Localization.translate(key: "StoryViewers.Contacts", hash: 0x45e4adac11b94fa1) }
        static var notRecorded: String { Localization.translate(key: "StoryViewers.NotRecorded", hash: 0xd0b353f93e005011) }
        static var premiumLearnMore: String { Localization.translate(key: "StoryViewers.Premium.LearnMore", hash: 0xf2559f465f8174e4) }
        static var premiumUnlock: String { Localization.translate(key: "StoryViewers.Premium.Unlock", hash: 0xca686e6b999c1ef5) }
        static var viewers: String { Localization.translate(key: "StoryViewers.Viewers", hash: 0x2dfd190f9c72e1de) }
    }

    enum storyViews {
        static func title(_ p1: Int) -> String { Localization.translate(key: "StoryViews.Title_other", pluralHashes: .init(zeroHolder: 0x2e0622ce7f44276c, zero: 0x9830c6d02e235944, one: 0x568d261d135384dc, two: 0x072044041cc78b7e, few: 0xb973b5d4ffd3164d, many: 0xaf2c7e4cfbb267b0, other: 0x172fde8e6ece3722), [p1]) }
        static var titleChannel: String { Localization.translate(key: "StoryViews.Title.Channel", hash: 0x9e34579c3701915d) }
    }

    enum supergroup {
        static var deleteRestrictionBanUser: String { Localization.translate(key: "Supergroup.DeleteRestriction.BanUser", hash: 0x7691f50721cef064) }
        static var deleteRestrictionDeleteAllMessages: String { Localization.translate(key: "Supergroup.DeleteRestriction.DeleteAllMessages", hash: 0xeff648c2a0b16818) }
        static var deleteRestrictionReportSpam: String { Localization.translate(key: "Supergroup.DeleteRestriction.ReportSpam", hash: 0x8df4636fb1bc2b8b) }
    }

    enum text {
        static var copyText: String { Localization.translate(key: "Text.CopyText", hash: 0x965b32076d873ab7) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static func hours(_ p1: Int) -> String { Localization.translate(key: "Timer.Hours_other", pluralHashes: .init(zeroHolder: 0x027a7538094b6c13, zero: 0xbad01ae23959881e, one: 0x6e51fd4a86daeaeb, two: 0x30f4a25d1e12b502, few: 0x28fecccd33337207, many: 0xe844070881e4392d, other: 0x0d90ede52f20c040), [p1]) }
        static func weeks(_ p1: Int) -> String { Localization.translate(key: "Timer.Weeks_other", pluralHashes: .init(zeroHolder: 0x49245a0568a97151, zero: 0x497b5dfff7c8aa50, one: 0x1fdf7b0e78d2817b, two: 0xe157b51c829b016f, few: 0x7d0da76277328b93, many: 0x7b03888db4dcbcc5, other: 0x7be20bc51259c6bc), [p1]) }
    }

    enum unscoped {
        static var bullet: String { Localization.translate(key: "bullet", hash: 0xc20177218d1f4d87) }
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum voiceOver {
        static var attachMedia: String { Localization.translate(key: "VoiceOver.AttachMedia", hash: 0x58db88fc18f1cecf) }
        static func chatForwardedFrom(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Chat.ForwardedFrom", hash: 0x8e87799da87857a0, [p1]) }
        static func chatMusicTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "VoiceOver.Chat.MusicTitle", hash: 0xa29274fde7c46969, [p1, p2]) }
        static var chatRecordModeVideoMessage: String { Localization.translate(key: "VoiceOver.Chat.RecordModeVideoMessage", hash: 0xe664a3f96fdc761f) }
        static var chatRecordModeVoiceMessage: String { Localization.translate(key: "VoiceOver.Chat.RecordModeVoiceMessage", hash: 0xe61eff5716edf5b7) }
        static var commonBack: String { Localization.translate(key: "VoiceOver.Common.Back", hash: 0x7a0a692aacf27b5f) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonDelete: String { Localization.translate(key: "VoiceOver.Common.Delete", hash: 0x3498d28c1a529313) }
        static var commonEmoji: String { Localization.translate(key: "VoiceOver.Common.Emoji", hash: 0xd701160e404c01cc) }
        static var commonExpand: String { Localization.translate(key: "VoiceOver.Common.Expand", hash: 0xe03d74a2edd97911) }
        static var commonFilter: String { Localization.translate(key: "VoiceOver.Common.Filter", hash: 0xeddc373a1c42e2ed) }
        static var commonHide: String { Localization.translate(key: "VoiceOver.Common.Hide", hash: 0x6213a2b54d9898ef) }
        static var commonLike: String { Localization.translate(key: "VoiceOver.Common.Like", hash: 0x9b9c98982ddf5db0) }
        static var commonLoading: String { Localization.translate(key: "VoiceOver.Common.Loading", hash: 0xfe3db62f295b4297) }
        static var commonMore: String { Localization.translate(key: "VoiceOver.Common.More", hash: 0x62096189281b71e8) }
        static var commonMute: String { Localization.translate(key: "VoiceOver.Common.Mute", hash: 0x9842d6f6fb72bc0b) }
        static var commonNext: String { Localization.translate(key: "VoiceOver.Common.Next", hash: 0x8cf8e5905ed1a643) }
        static func commonPhotoOf(_ p1: String) -> String { Localization.translate(key: "VoiceOver.Common.PhotoOf", hash: 0xf9a43771abb20431, [p1]) }
        static var commonPin: String { Localization.translate(key: "VoiceOver.Common.Pin", hash: 0x954746f75a5f6722) }
        static var commonPlaybackPosition: String { Localization.translate(key: "VoiceOver.Common.PlaybackPosition", hash: 0x8e12d421c098b79d) }
        static var commonPrevious: String { Localization.translate(key: "VoiceOver.Common.Previous", hash: 0x918e25905fd8ba9d) }
        static var commonRepost: String { Localization.translate(key: "VoiceOver.Common.Repost", hash: 0xc2351fdbc07d0e47) }
        static var commonRetry: String { Localization.translate(key: "VoiceOver.Common.Retry", hash: 0xca005a3ce8b3ca49) }
        static var commonSetPrice: String { Localization.translate(key: "VoiceOver.Common.SetPrice", hash: 0x8a54b99d884ab95a) }
        static var commonShare: String { Localization.translate(key: "VoiceOver.Common.Share", hash: 0x3efb8f7b007b259b) }
        static var commonShow: String { Localization.translate(key: "VoiceOver.Common.Show", hash: 0x1deee0079c6148d3) }
        static var commonSort: String { Localization.translate(key: "VoiceOver.Common.Sort", hash: 0x95fb44833527d7b8) }
        static var commonStars: String { Localization.translate(key: "VoiceOver.Common.Stars", hash: 0xc152b814d0e17735) }
        static var commonStories: String { Localization.translate(key: "VoiceOver.Common.Stories", hash: 0xa65a1dc21dbeab92) }
        static var commonStory: String { Localization.translate(key: "VoiceOver.Common.Story", hash: 0xb0338633ada8cbbc) }
        static var commonUnmute: String { Localization.translate(key: "VoiceOver.Common.Unmute", hash: 0x5ee547b2d7d04079) }
        static var commonUnread: String { Localization.translate(key: "VoiceOver.Common.Unread", hash: 0x1a7f5ae7e0a4d7c3) }
        static var commonVolume: String { Localization.translate(key: "VoiceOver.Common.Volume", hash: 0x36955108677e1f2b) }
        static var messageContextSend: String { Localization.translate(key: "VoiceOver.MessageContextSend", hash: 0xdce2ee904c787857) }
    }
}
