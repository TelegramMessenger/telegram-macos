import Foundation
import Localization

enum L {
    enum alert {
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
        static var yes: String { Localization.translate(key: "Alert.Yes", hash: 0xba3abfa11edadfbc) }
    }

    enum autoDownloadSettings {
        static var delimeter: String { Localization.translate(key: "AutoDownloadSettings.Delimeter", hash: 0xe8d5282202f7c337) }
        static var lastDelimeter: String { Localization.translate(key: "AutoDownloadSettings.LastDelimeter", hash: 0xc67c68f0ce48ba96) }
        static var offForAll: String { Localization.translate(key: "AutoDownloadSettings.OffForAll", hash: 0xe1f54e22336dbf81) }
        static func onFor(_ p1: String) -> String { Localization.translate(key: "AutoDownloadSettings.OnFor", hash: 0x2addf38cd4d9fd91, [p1]) }
        static var onForAll: String { Localization.translate(key: "AutoDownloadSettings.OnForAll", hash: 0x17a15000a5c130cd) }
        static var typeChannels: String { Localization.translate(key: "AutoDownloadSettings.TypeChannels", hash: 0x5522f537d400722f) }
        static var typeGroupChats: String { Localization.translate(key: "AutoDownloadSettings.TypeGroupChats", hash: 0x0459f45405998e53) }
        static var typePrivateChats: String { Localization.translate(key: "AutoDownloadSettings.TypePrivateChats", hash: 0xafa3434b1ace3871) }
        static func upToFor(_ p1: String, _ p2: String) -> String { Localization.translate(key: "AutoDownloadSettings.UpToFor", hash: 0x1caff9119d969c9a, [p1, p2]) }
        static func upToForAll(_ p1: String) -> String { Localization.translate(key: "AutoDownloadSettings.UpToForAll", hash: 0x1b1570c90596f4b0, [p1]) }
    }

    enum chat {
        static var listGIF: String { Localization.translate(key: "Chat.List.GIF", hash: 0x9dc0a6b38d860c86) }
    }

    enum dataAndStorage {
        static var autoSaveFiles: String { Localization.translate(key: "DataAndStorage.AutoSaveFiles", hash: 0x2ffa2f61c9954cbf) }
        static var autoSaveFilesDesc: String { Localization.translate(key: "DataAndStorage.AutoSaveFiles.Desc", hash: 0xb1a4aacd0a55c04b) }
        static var automaticDownload: String { Localization.translate(key: "DataAndStorage.AutomaticDownload", hash: 0x1bff3392a0e7a380) }
        static var automaticDownloadFiles: String { Localization.translate(key: "DataAndStorage.AutomaticDownload.Files", hash: 0xa61332d8ddd78bdd) }
        static var automaticDownloadHeader: String { Localization.translate(key: "DataAndStorage.AutomaticDownload.Header", hash: 0x59fe85ecf657f63b) }
        static var automaticDownloadPhoto: String { Localization.translate(key: "DataAndStorage.AutomaticDownload.Photo", hash: 0x9f95715fc643ff29) }
        static var automaticDownloadReset: String { Localization.translate(key: "DataAndStorage.AutomaticDownload.Reset", hash: 0x9ab2e34bb99cd92f) }
        static var automaticDownloadVideo: String { Localization.translate(key: "DataAndStorage.AutomaticDownload.Video", hash: 0x93808635e2b17b68) }
        static var autoplayGIFs: String { Localization.translate(key: "DataAndStorage.Autoplay.GIFs", hash: 0x9fdad6d499a2828a) }
        static var autoplayHeader: String { Localization.translate(key: "DataAndStorage.Autoplay.Header", hash: 0x55ceffd5ed8039cf) }
        static var autoplayVideos: String { Localization.translate(key: "DataAndStorage.Autoplay.Videos", hash: 0xb4e6a0dde0398065) }
        static var categoryPreloadLargeVideos: String { Localization.translate(key: "DataAndStorage.Category.PreloadLargeVideos", hash: 0x427a6221e08d0131) }
        static func categoryPreloadLargeVideosDesc(_ p1: String) -> String { Localization.translate(key: "DataAndStorage.Category.PreloadLargeVideosDesc", hash: 0xaf13960fc6ec5e63, [p1]) }
        static var categorySettingsChannels: String { Localization.translate(key: "DataAndStorage.CategorySettings.Channels", hash: 0x7c044266b1986c02) }
        static var categorySettingsGroupChats: String { Localization.translate(key: "DataAndStorage.CategorySettings.GroupChats", hash: 0x022adc53b81beaac) }
        static var categorySettingsPrivateChats: String { Localization.translate(key: "DataAndStorage.CategorySettings.PrivateChats", hash: 0xdfa91f0ff90093a0) }
        static var cateroryFileSizeLimitHeader: String { Localization.translate(key: "DataAndStorage.CateroryFileSizeLimit.Header", hash: 0x21de5c3df51dd6f3) }
        static var confirmResetSettings: String { Localization.translate(key: "DataAndStorage.Confirm.ResetSettings", hash: 0x5586233dc534580b) }
        static var downloadFolder: String { Localization.translate(key: "DataAndStorage.DownloadFolder", hash: 0x0486ed5378c438fb) }
        static var networkUsage: String { Localization.translate(key: "DataAndStorage.NetworkUsage", hash: 0x4e5dce4026458971) }
        static var sensitiveContent: String { Localization.translate(key: "DataAndStorage.SensitiveContent", hash: 0x59445ebf72ed978c) }
        static var sensitiveContentConfirmHeader: String { Localization.translate(key: "DataAndStorage.SensitiveContent.Confirm.Header", hash: 0x02f4d69c1689deda) }
        static var sensitiveContentConfirmOk: String { Localization.translate(key: "DataAndStorage.SensitiveContent.Confirm.Ok", hash: 0xe6f99aa7542b86cc) }
        static var sensitiveContentConfirmText: String { Localization.translate(key: "DataAndStorage.SensitiveContent.Confirm.Text", hash: 0x2dd8fc02d5170129) }
        static var sensitiveContentInfo: String { Localization.translate(key: "DataAndStorage.SensitiveContent.Info", hash: 0xfc92aa5f44c3947b) }
        static var speechAutoDetect: String { Localization.translate(key: "DataAndStorage.Speech.AutoDetect", hash: 0x770031049db7e9e7) }
        static var speechDeleteAll: String { Localization.translate(key: "DataAndStorage.Speech.DeleteAll", hash: 0x295f5c9cf0cceaba) }
        static func speechDownload(_ p1: String) -> String { Localization.translate(key: "DataAndStorage.Speech.Download", hash: 0xe6dd08d5a05911c8, [p1]) }
        static var speechFooter: String { Localization.translate(key: "DataAndStorage.Speech.Footer", hash: 0xa6372ca5d7e005cf) }
        static var speechHeader: String { Localization.translate(key: "DataAndStorage.Speech.Header", hash: 0xb1948555bb809bb7) }
        static var speechStatusAvailable: String { Localization.translate(key: "DataAndStorage.Speech.Status.Available", hash: 0x24bf4c2809c7ee8b) }
        static var speechStatusDownloaded: String { Localization.translate(key: "DataAndStorage.Speech.Status.Downloaded", hash: 0x14d45bd94d5b61d3) }
        static var speechStatusDownloading: String { Localization.translate(key: "DataAndStorage.Speech.Status.Downloading", hash: 0xd4ebfa31e2307118) }
        static var speechStatusUpdateAvailable: String { Localization.translate(key: "DataAndStorage.Speech.Status.UpdateAvailable", hash: 0xaf937fbd0756350f) }
        static var speechTranscribeLocally: String { Localization.translate(key: "DataAndStorage.Speech.TranscribeLocally", hash: 0xf0a2d3ef73848767) }
        static var storageUsage: String { Localization.translate(key: "DataAndStorage.StorageUsage", hash: 0x396ef35c77abfc9e) }
        static func verifyAgainError(_ p1: String) -> String { Localization.translate(key: "DataAndStorage.VerifyAgain.Error", hash: 0xabc03c90ad1cc69d, [p1]) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum navigation {
        static var edit: String { Localization.translate(key: "Navigation.Edit", hash: 0xef7c7d2439fca390) }
    }

    enum networkUsage {
        static var bytesReceived: String { Localization.translate(key: "NetworkUsage.BytesReceived", hash: 0x70794dded2138b2b) }
        static var bytesSent: String { Localization.translate(key: "NetworkUsage.BytesSent", hash: 0xd8410e0a69651a3c) }
        static var networkUsage: String { Localization.translate(key: "NetworkUsage.NetworkUsage", hash: 0xfe4903c73d2651bb) }
        static var networkUsageReset: String { Localization.translate(key: "NetworkUsage.NetworkUsage.Reset", hash: 0x7dda777910c0ce08) }
        static func networkUsageSince(_ p1: String) -> String { Localization.translate(key: "NetworkUsage.NetworkUsageSince", hash: 0xcb554b288580fce9, [p1]) }
        static var networkUsageSinceNever: String { Localization.translate(key: "NetworkUsage.NetworkUsageSinceNever", hash: 0xac8b894bd605839a) }
        static var reset: String { Localization.translate(key: "NetworkUsage.Reset", hash: 0x5f0ff8f7413b2aed) }
        static var resetConfirmInfo: String { Localization.translate(key: "NetworkUsage.ResetConfirm.Info", hash: 0x4752cee3ab6791da) }
        static var resetConfirmOk: String { Localization.translate(key: "NetworkUsage.ResetConfirm.Ok", hash: 0xf6c54262793ee667) }
        static var sectionInfo: String { Localization.translate(key: "NetworkUsage.Section.Info", hash: 0xed1730abe00aa9e2) }
        static var titleAudio: String { Localization.translate(key: "NetworkUsage.Title.Audio", hash: 0xfd20211f3cf2eccf) }
        static var titleFiles: String { Localization.translate(key: "NetworkUsage.Title.Files", hash: 0x1952acd82176f072) }
        static var titleGeneric: String { Localization.translate(key: "NetworkUsage.Title.Generic", hash: 0x342921c8b23d2109) }
        static var titleImages: String { Localization.translate(key: "NetworkUsage.Title.Images", hash: 0x14194832b0a4854c) }
        static var titleVideos: String { Localization.translate(key: "NetworkUsage.Title.Videos", hash: 0x531eda94fb2d9328) }
    }

    enum peer {
        static var savedMessages: String { Localization.translate(key: "Peer.SavedMessages", hash: 0xeb9eb149f3bc1707) }
    }

    enum privacySettings {
        static var proxyHeader: String { Localization.translate(key: "PrivacySettings.ProxyHeader", hash: 0xf1554af28319ee1c) }
        static var useProxy: String { Localization.translate(key: "PrivacySettings.UseProxy", hash: 0x388509ce1495b255) }
    }

    enum proxySettings {
        static var disabled: String { Localization.translate(key: "ProxySettings.Disabled", hash: 0x7e2caed4d9fb68e4) }
        static var mtp: String { Localization.translate(key: "ProxySettings.MTP", hash: 0x1cfffe96d99de3a4) }
        static var socks5: String { Localization.translate(key: "ProxySettings.Socks5", hash: 0xe2d58db1c51113d6) }
        static var web: String { Localization.translate(key: "ProxySettings.WEB", hash: 0x51f3894bf36e0b9c) }
    }

    enum storageExceptions {
        static var addChannel: String { Localization.translate(key: "StorageExceptions.Add.Channel", hash: 0xba7e3fcfd63f8569) }
        static var addGroup: String { Localization.translate(key: "StorageExceptions.Add.Group", hash: 0xfe6e73213baadfe2) }
        static var addPrivate: String { Localization.translate(key: "StorageExceptions.Add.Private", hash: 0xcfc7cc442a3bf505) }
        static var remove: String { Localization.translate(key: "StorageExceptions.Remove", hash: 0x21f0e811c7daa50d) }
        static var removeAll: String { Localization.translate(key: "StorageExceptions.RemoveAll", hash: 0x8b1617a46ba854ad) }
        static var removeAllConfirm: String { Localization.translate(key: "StorageExceptions.RemoveAll.Confirm", hash: 0xdc0f61d9784c8e04) }
        static var titleChannel: String { Localization.translate(key: "StorageExceptions.Title.Channel", hash: 0x2b8bb0c4306da5ac) }
        static var titleGroup: String { Localization.translate(key: "StorageExceptions.Title.Group", hash: 0xdc755c7d94159b8f) }
        static var titlePrivate: String { Localization.translate(key: "StorageExceptions.Title.Private", hash: 0x8dd31ad29461e500) }
        static var titleStories: String { Localization.translate(key: "StorageExceptions.Title.Stories", hash: 0x819564718ecb9542) }
    }

    enum storageUsage {
        static var categoryAvatars: String { Localization.translate(key: "StorageUsage.Category.Avatars", hash: 0x80b93f88f8cfdb1b) }
        static var categoryFiles: String { Localization.translate(key: "StorageUsage.Category.Files", hash: 0x5a29ff18d62929c3) }
        static var categoryMiscellaneous: String { Localization.translate(key: "StorageUsage.Category.Miscellaneous", hash: 0x85efaebcc4646ec2) }
        static var categoryMusic: String { Localization.translate(key: "StorageUsage.Category.Music", hash: 0x93d469d14376602d) }
        static var categoryOther: String { Localization.translate(key: "StorageUsage.Category.Other", hash: 0x7c94c116eff7b42d) }
        static var categoryPhotos: String { Localization.translate(key: "StorageUsage.Category.Photos", hash: 0x64e30d3b95013e1d) }
        static var categoryStickers: String { Localization.translate(key: "StorageUsage.Category.Stickers", hash: 0xfef7c3b377c08b12) }
        static var categoryStories: String { Localization.translate(key: "StorageUsage.Category.Stories", hash: 0x6c641b073efbc3aa) }
        static var categoryText: String { Localization.translate(key: "StorageUsage.CategoryText", hash: 0x89f4f8edf62385be) }
        static var categoryVideos: String { Localization.translate(key: "StorageUsage.Category.Videos", hash: 0xe3798f906911c287) }
        static var clearConfirmInfo: String { Localization.translate(key: "StorageUsage.Clear.Confirm.Info", hash: 0xb3787845430e6dde) }
        static var clearConfirmOKAll: String { Localization.translate(key: "StorageUsage.Clear.Confirm.OK.All", hash: 0x7c75a8cb914389fa) }
        static var clearConfirmOKPart: String { Localization.translate(key: "StorageUsage.Clear.Confirm.OK.Part", hash: 0x24aec28c428ef1eb) }
        static var cleared: String { Localization.translate(key: "StorageUsage.Cleared", hash: 0xfc80f8c95a9717a0) }
        static var clearedInfo: String { Localization.translate(key: "StorageUsage.Cleared.Info", hash: 0x84fd47bfc28dc443) }
        static func clearedText(_ p1: String) -> String { Localization.translate(key: "StorageUsage.ClearedText", hash: 0xf109aa3bf4b1caa9, [p1]) }
        static func controllerUsageLessThan(_ p1: String) -> String { Localization.translate(key: "StorageUsage.Controller.UsageLessThan", hash: 0x0886593f0df5d667, [p1]) }
        static func controllerUsageText(_ p1: String) -> String { Localization.translate(key: "StorageUsage.Controller.UsageText", hash: 0x45c6b7e5b33cd9b1, [p1]) }
        static var header: String { Localization.translate(key: "StorageUsage.Header", hash: 0x41c4b16e33f40aa1) }
        static var keepMediaChannels: String { Localization.translate(key: "StorageUsage.KeepMedia.Channels", hash: 0x5d087f33e8d9c39f) }
        static var keepMediaDescription1: String { Localization.translate(key: "StorageUsage.KeepMedia.Description1", hash: 0x94b5bc9839386640) }
        static func keepMediaExceptions(_ p1: Int) -> String { Localization.translate(key: "StorageUsage.KeepMedia.Exceptions_other", pluralHashes: .init(zeroHolder: 0x1d3489e776cfaa19, zero: 0xc35c9d9f21ee0e57, one: 0x14fdbfe9025a0239, two: 0xc76fce48a467740f, few: 0xfe737877d66d111d, many: 0xa91f26ba376a937b, other: 0x024ab1f57b2530ea), [p1]) }
        static var keepMediaGroups: String { Localization.translate(key: "StorageUsage.KeepMedia.Groups", hash: 0xdbb957758659317e) }
        static var keepMediaHeader: String { Localization.translate(key: "StorageUsage.KeepMedia.Header", hash: 0x64a062dfeabdc620) }
        static var keepMediaPrivate: String { Localization.translate(key: "StorageUsage.KeepMedia.Private", hash: 0x5d3184f76c08212f) }
        static var keepMediaStories: String { Localization.translate(key: "StorageUsage.KeepMedia.Stories", hash: 0xcc75a169b7f86b91) }
        static var limitHeader: String { Localization.translate(key: "StorageUsage.Limit.Header", hash: 0xfdbf8dab0f36798b) }
        static var limitInfoUpdated: String { Localization.translate(key: "StorageUsage.Limit.InfoUpdated", hash: 0x411e80257d8bf9cc) }
        static var limitNoLimit: String { Localization.translate(key: "StorageUsage.Limit.NoLimit", hash: 0x305638d52bdc1f31) }
        static var mediaFile: String { Localization.translate(key: "StorageUsage.Media.File", hash: 0x002c4d1e19f3404f) }
        static var mediaPhoto: String { Localization.translate(key: "StorageUsage.Media.Photo", hash: 0x6677754716dbc911) }
        static var mediaVideo: String { Localization.translate(key: "StorageUsage.Media.Video", hash: 0xab8b5970a6bb3f4a) }
        static var mediaVideoMessage: String { Localization.translate(key: "StorageUsage.Media.VideoMessage", hash: 0x4a1797155cf0869d) }
        static var mediaVoice: String { Localization.translate(key: "StorageUsage.Media.Voice", hash: 0x84e36909c9065a67) }
        static var messageContextClear: String { Localization.translate(key: "StorageUsage.Message.Context.Clear", hash: 0x24a00bb2c5ebe6ec) }
        static var messageContextSelect: String { Localization.translate(key: "StorageUsage.Message.Context.Select", hash: 0x7447b423e4527961) }
        static var segmentChats: String { Localization.translate(key: "StorageUsage.Segment.Chats", hash: 0x09d994f025b7b404) }
        static var segmentFiles: String { Localization.translate(key: "StorageUsage.Segment.Files", hash: 0xbe2f5c8214d69b06) }
        static var segmentMedia: String { Localization.translate(key: "StorageUsage.Segment.Media", hash: 0x81f98b2da92387b6) }
        static var segmentMusic: String { Localization.translate(key: "StorageUsage.Segment.Music", hash: 0x5a98e69080da50d4) }
        static var segmentVoice: String { Localization.translate(key: "StorageUsage.Segment.Voice", hash: 0x8e3190d5c355f2a3) }
        static var selectedClearDisabled: String { Localization.translate(key: "StorageUsage.Selected.ClearDisabled", hash: 0x97833effbcf6923a) }
        static func selectedClearPart(_ p1: String) -> String { Localization.translate(key: "StorageUsage.Selected.ClearPart", hash: 0x8a7626f4d97da347, [p1]) }
        static var selectedMediaEmpty: String { Localization.translate(key: "StorageUsage.SelectedMedia.Empty", hash: 0x979f27ac37831b2b) }
        static func telegramUsageEmptyPeer(_ p1: String) -> String { Localization.translate(key: "StorageUsage.TelegramUsage.Empty.Peer", hash: 0x914a32c51057b24a, [p1]) }
        static func telegramUsageTextPeer(_ p1: String) -> String { Localization.translate(key: "StorageUsage.TelegramUsage.Text.Peer", hash: 0x602a8bca9c81820e, [p1]) }
    }

    enum system {
        static var memoryWarningDataAndStorage: String { Localization.translate(key: "System.MemoryWarning.DataAndStorage", hash: 0xa560881145b385a6) }
        static func memoryWarningFreeSpace(_ p1: Int) -> String { Localization.translate(key: "System.MemoryWarning.FreeSpace", hash: 0x9d7b01e21d835cb6, [p1]) }
        static var memoryWarningHeader: String { Localization.translate(key: "System.MemoryWarning.Header", hash: 0x00d267d6a24eb224) }
        static var memoryWarningLessThen1GB: String { Localization.translate(key: "System.MemoryWarning.LessThen1GB", hash: 0x69a9c94a90f87318) }
        static var memoryWarningOK: String { Localization.translate(key: "System.MemoryWarning.OK", hash: 0xf392f203dd876151) }
        static func memoryWarningText(_ p1: String) -> String { Localization.translate(key: "System.MemoryWarning.Text", hash: 0x7172485d3f8ee411, [p1]) }
    }

    enum telegram {
        static var dataAndStorageViewController: String { Localization.translate(key: "Telegram.DataAndStorageViewController", hash: 0x2ae8efa838d9a695) }
        static var storageUsageController: String { Localization.translate(key: "Telegram.StorageUsageController", hash: 0xed9df08c1d936fa8) }
    }

    enum timer {
        static func days(_ p1: Int) -> String { Localization.translate(key: "Timer.Days_other", pluralHashes: .init(zeroHolder: 0xba543375b592a9fa, zero: 0x81ba2b6af3deb687, one: 0x677c14679222432d, two: 0x0ae4e4ff7d21c1b1, few: 0x1dc03c9b1412a19d, many: 0x414726f459958282, other: 0x5e02bc045439edb4), [p1]) }
        static var forever: String { Localization.translate(key: "Timer.Forever", hash: 0xb123237329e5ae6f) }
        static func months(_ p1: Int) -> String { Localization.translate(key: "Timer.Months_other", pluralHashes: .init(zeroHolder: 0xfa1d18c169255f03, zero: 0x3114e033f42a7ef1, one: 0x9b8ed332bb61cb4a, two: 0xce784e9968e9d4e4, few: 0xa0ecbe12faf77519, many: 0xd9706b35fd68f3c5, other: 0xbdf5813645e4fc1e), [p1]) }
        static var never: String { Localization.translate(key: "Timer.Never", hash: 0x90d49fe5cc7c3029) }
        static func weeks(_ p1: Int) -> String { Localization.translate(key: "Timer.Weeks_other", pluralHashes: .init(zeroHolder: 0x49245a0568a97151, zero: 0x497b5dfff7c8aa50, one: 0x1fdf7b0e78d2817b, two: 0xe157b51c829b016f, few: 0x7d0da76277328b93, many: 0x7b03888db4dcbcc5, other: 0x7be20bc51259c6bc), [p1]) }
    }

    enum voiceOver {
        static var commonCollapse: String { Localization.translate(key: "VoiceOver.Common.Collapse", hash: 0xf755e16f47b11028) }
        static var commonExpand: String { Localization.translate(key: "VoiceOver.Common.Expand", hash: 0xe03d74a2edd97911) }
        static var commonPause: String { Localization.translate(key: "VoiceOver.Common.Pause", hash: 0x7d79834c965487b8) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static var commonPlay: String { Localization.translate(key: "VoiceOver.Common.Play", hash: 0x18fafe915ff1e13a) }
        static var commonVideo: String { Localization.translate(key: "VoiceOver.Common.Video", hash: 0x8cfd3c0833120ebe) }
        static var storageUsageChatsAndMedia: String { Localization.translate(key: "VoiceOver.StorageUsage.ChatsAndMedia", hash: 0xf645018716bf736f) }
    }
}
