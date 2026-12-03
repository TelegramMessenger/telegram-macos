import Foundation
import Localization

enum L {
    enum alert {
        static var ok: String { Localization.translate(key: "Alert.OK", hash: 0xf1b518821c25c9c1) }
    }

    enum appearanceSettings {
        static var chatPreviewUserName1: String { Localization.translate(key: "AppearanceSettings.ChatPreview.UserName1", hash: 0x0d4c67feaaaf3688) }
        static var chatPreviewUserName2: String { Localization.translate(key: "AppearanceSettings.ChatPreview.UserName2", hash: 0x1e7416f5e94959fc) }
    }

    enum chat {
        static var confirmActionUndonable: String { Localization.translate(key: "Chat.Confirm.ActionUndonable", hash: 0x1360512684cf869b) }
        static func confirmDeleteForEveryone(_ p1: Int) -> String { Localization.translate(key: "Chat.Confirm.DeleteForEveryone_other", pluralHashes: .init(zeroHolder: 0xa8e47343f27cc811, zero: 0x7d1a3e07ce4553e0, one: 0x4b698cc537827604, two: 0x75dd9a832ec2e2ae, few: 0xea3298222d5774f9, many: 0xc348b45ef6e8d381, other: 0x28846a02e84740b7), [p1]) }
        static func confirmDeleteMessages1(_ p1: Int) -> String { Localization.translate(key: "Chat.Confirm.DeleteMessages1_other", pluralHashes: .init(zeroHolder: 0x011951d0daf1b122, zero: 0x6a1c448527568b4c, one: 0xc3c4787ea9e246c1, two: 0x090cad0794ea4001, few: 0x0affa1b0f0413d29, many: 0x24a6237651fa9a45, other: 0xab52720fc3cbc063), [p1]) }
        static var confirmDeleteMessagesForEveryone: String { Localization.translate(key: "Chat.Confirm.DeleteMessagesForEveryone", hash: 0x5ea76f7ad6fc0a8a) }
        static var confirmDeleteScopeForEveryone: String { Localization.translate(key: "Chat.Confirm.DeleteScope.ForEveryone", hash: 0xd0704555fb66f9cc) }
        static var confirmDeleteScopeForMe: String { Localization.translate(key: "Chat.Confirm.DeleteScope.ForMe", hash: 0x6395f13f24918e11) }
        static func contextFavoriteGifsLimitInfo(_ p1: String) -> String { Localization.translate(key: "Chat.Context.FavoriteGifs.Limit.Info", hash: 0x038dce3abaeb7ad8, [p1]) }
        static var contextFavoriteGifsLimitTitle: String { Localization.translate(key: "Chat.Context.FavoriteGifs.Limit.Title", hash: 0x0a8487e6086efd15) }
        static var contextGifAdded: String { Localization.translate(key: "Chat.Context.Gif.Added", hash: 0x881d7b951bd25f78) }
        static var contextGifRemoved: String { Localization.translate(key: "Chat.Context.Gif.Removed", hash: 0xcb127973470856ba) }
        static var copySelectedText: String { Localization.translate(key: "Chat.CopySelectedText", hash: 0x163701d33946c69b) }
        static var disableAdTooltip: String { Localization.translate(key: "Chat.DisableAd.Tooltip", hash: 0x8a1d62821e909cf4) }
        static var fileQuickLookMalf: String { Localization.translate(key: "Chat.File.QuickLook.Malf", hash: 0xdc13308c6dac2115) }
        static var listGIF: String { Localization.translate(key: "Chat.List.GIF", hash: 0x9dc0a6b38d860c86) }
        static var listVideo: String { Localization.translate(key: "Chat.List.Video", hash: 0x11df520fbb8a6b5b) }
        static func messageDeleteForMeAndPerson(_ p1: String) -> String { Localization.translate(key: "Chat.Message.DeleteForMeAndPerson", hash: 0x90c44c9fcff1f2ae, [p1]) }
        static var messageOpenLink: String { Localization.translate(key: "Chat.Message.OpenLink", hash: 0x09ccd8d756991d26) }
    }

    enum chatMessage {
        static var sponsoredAbout: String { Localization.translate(key: "ChatMessage.Sponsored.About", hash: 0x216c4f0fbdf5db84) }
        static var sponsoredReport: String { Localization.translate(key: "ChatMessage.Sponsored.Report", hash: 0xa55c9e52f2101147) }
        static var sponsoredReportAready: String { Localization.translate(key: "ChatMessage.Sponsored.Report.Aready", hash: 0xecaecf9c619f0b85) }
        static var sponsoredReportLearnMore: String { Localization.translate(key: "ChatMessage.Sponsored.Report.LearnMore", hash: 0xb38d3cbc8efea94e) }
        static var sponsoredReportOptionTitle: String { Localization.translate(key: "ChatMessage.Sponsored.Report.OptionTitle", hash: 0x19dee36f9c3efd68) }
        static var sponsoredReportSuccess: String { Localization.translate(key: "ChatMessage.Sponsored.Report.Success", hash: 0x091980adc5e34806) }
    }

    enum confirm {
        static var delete: String { Localization.translate(key: "Confirm.Delete", hash: 0xd9604f619aeb5782) }
    }

    enum context {
        static var alertCopied: String { Localization.translate(key: "Context.Alert.Copied", hash: 0x62453beeeb0a5baf) }
        static var copy: String { Localization.translate(key: "Context.Copy", hash: 0x3a9c73019ed20c93) }
    }

    enum gallery {
        static var contactPhotoByYou: String { Localization.translate(key: "Gallery.Contact.PhotoByYou", hash: 0x8092976330532c45) }
        static var contextAlertDownloaded: String { Localization.translate(key: "Gallery.Context.Alert.Downloaded", hash: 0x00caf6f94ac61382) }
        static var contextAlertDownloading: String { Localization.translate(key: "Gallery.Context.Alert.Downloading", hash: 0x8a48ddcb1faa4a16) }
        static var contextCopySubject: String { Localization.translate(key: "Gallery.Context.CopySubject", hash: 0x9dfe5dc42aa78b8f) }
        static var contextCopyToClipboard: String { Localization.translate(key: "Gallery.Context.CopyToClipboard", hash: 0x958fd8ff1ce63af5) }
        static var contextDeletePhoto: String { Localization.translate(key: "Gallery.ContextDeletePhoto", hash: 0x5fa95a431db0a392) }
        static var contextMainPhoto: String { Localization.translate(key: "Gallery.Context.MainPhoto", hash: 0x7cdd62acfbb886d4) }
        static var contextOriginal: String { Localization.translate(key: "Gallery.Context.Original", hash: 0xc767a68e0c8e3a71) }
        static var contextSaveAs: String { Localization.translate(key: "Gallery.Context.SaveAs", hash: 0xf366f7929aeaf9d8) }
        static var contextSaveVideo: String { Localization.translate(key: "Gallery.Context.SaveVideo", hash: 0x3145665bd386b256) }
        static var contextSendSubjectAsSticker: String { Localization.translate(key: "Gallery.Context.SendSubjectAsSticker", hash: 0x418d5cf2138ec91b) }
        static func contextShareAllItems(_ p1: Int) -> String { Localization.translate(key: "Gallery.Context.Share.AllItems_other", pluralHashes: .init(zeroHolder: 0x206f111abe5096d7, zero: 0x8aaf3947f56c7661, one: 0xe845afbb5e814553, two: 0xb2843a0d990ff206, few: 0x1bfa463b499914d3, many: 0xfda8a3b186869f59, other: 0xfdb69ca0f704ea73), [p1]) }
        static func contextShareAllPhotos(_ p1: Int) -> String { Localization.translate(key: "Gallery.Context.Share.AllPhotos_other", pluralHashes: .init(zeroHolder: 0x5a2e5e411eac8e9b, zero: 0x2d902c8357608ea2, one: 0x79538a55bfe968d9, two: 0x592c026b6642ad07, few: 0xcc69034286d3be32, many: 0xf2dbe782a8acbe13, other: 0x24a97b0eaff21fc6), [p1]) }
        static func contextShareAllVideos(_ p1: Int) -> String { Localization.translate(key: "Gallery.Context.Share.AllVideos_other", pluralHashes: .init(zeroHolder: 0x17904361a2e57d17, zero: 0x3b39521487c36b24, one: 0x5e8ac86e40d93d4f, two: 0x81cb7f5b2e3e3631, few: 0xf091967392532bbb, many: 0xea145efe199a90f5, other: 0x3474e2a8a66915b8), [p1]) }
        static var contextShareThisFile: String { Localization.translate(key: "Gallery.Context.Share.ThisFile", hash: 0xc4605e9eacdf1596) }
        static var contextShareThisPhoto: String { Localization.translate(key: "Gallery.Context.Share.ThisPhoto", hash: 0x0172206e4c7d5b1d) }
        static var contextShareThisVideo: String { Localization.translate(key: "Gallery.Context.Share.ThisVideo", hash: 0x0d76f12937fc3a14) }
        static var contextShowGallery: String { Localization.translate(key: "Gallery.Context.ShowGallery", hash: 0xa2caf0bc9e516c0a) }
        static var contextShowMessage: String { Localization.translate(key: "Gallery.Context.ShowMessage", hash: 0x42f376f82208606a) }
        static var hideTranslation: String { Localization.translate(key: "Gallery.HideTranslation", hash: 0x5868ab845bbdf99d) }
        static var pageControllerLive: String { Localization.translate(key: "Gallery.PageController.Live", hash: 0x8aef6e719cc76987) }
        static var publicPhoto: String { Localization.translate(key: "Gallery.PublicPhoto", hash: 0x9c7efc5cbb7f6bdc) }
        static var removeGif: String { Localization.translate(key: "Gallery.RemoveGif", hash: 0x983fea96aaf17836) }
        static var saveGif: String { Localization.translate(key: "Gallery.SaveGif", hash: 0xf776a57b2aa4f7e0) }
        static var sendHere: String { Localization.translate(key: "Gallery.SendHere", hash: 0x555695881094da35) }
        static var subjectNotFound: String { Localization.translate(key: "Gallery.Subject.NotFound", hash: 0xa2209c520a0a6c9a) }
        static var translate: String { Localization.translate(key: "Gallery.Translate", hash: 0x744b04949208f8de) }
        static var waitDownloadPhoto: String { Localization.translate(key: "Gallery.WaitDownload.Photo", hash: 0xf7f53c59be0121ae) }
        static var waitDownloadVideo: String { Localization.translate(key: "Gallery.WaitDownload.Video", hash: 0x24414afa00b19519) }
    }

    enum galleryView {
        static var fastSaveGif1: String { Localization.translate(key: "GalleryView.FastSave.Gif1", hash: 0xd9b09ec7c8d0d616) }
        static var fastSaveImage1: String { Localization.translate(key: "GalleryView.FastSave.Image1", hash: 0x2ef66e9c3e4e793e) }
        static var fastSaveVideo1: String { Localization.translate(key: "GalleryView.FastSave.Video1", hash: 0xa49ea1e1fe9e9eb5) }
    }

    enum lockdown {
        static var blockedRiskyFiles: String { Localization.translate(key: "Lockdown.Blocked.RiskyFiles", hash: 0x95b93012f211fcdf) }
    }

    enum peerInfo {
        static var translate: String { Localization.translate(key: "PeerInfo.Translate", hash: 0xc8b050163826da9d) }
    }

    enum playbackSpeed {
        static var setToDefault: String { Localization.translate(key: "PlaybackSpeed.SetToDefault", hash: 0x90cdf0d6ef1c2ad2) }
    }

    enum quickLook {
        static var preview: String { Localization.translate(key: "QuickLook.Preview", hash: 0x0c996ba415d06607) }
        static func previewDisguisedArchiveInfo(_ p1: String) -> String { Localization.translate(key: "QuickLook.Preview.DisguisedArchiveInfo", hash: 0xa2e7de763d23ecd9, [p1]) }
        static func previewDisguisedPDFInfo(_ p1: String) -> String { Localization.translate(key: "QuickLook.Preview.DisguisedPDFInfo", hash: 0x5dad2ca0fc62cc08, [p1]) }
        static func previewDisguisedProgramInfo(_ p1: String) -> String { Localization.translate(key: "QuickLook.Preview.DisguisedProgramInfo", hash: 0x5cc2473a76ecd035, [p1]) }
        static func previewDisguisedScriptInfo(_ p1: String) -> String { Localization.translate(key: "QuickLook.Preview.DisguisedScriptInfo", hash: 0x33b8d06eed206b05, [p1]) }
        static var previewOpenFile: String { Localization.translate(key: "QuickLook.Preview.OpenFile", hash: 0x36e0296ef7caf6cf) }
        static func previewOpenRiskyFileInfo(_ p1: String) -> String { Localization.translate(key: "QuickLook.Preview.OpenRiskyFileInfo", hash: 0xba87d98f695fa6b8, [p1]) }
        static var previewOpenRiskyFileTitle: String { Localization.translate(key: "QuickLook.Preview.OpenRiskyFileTitle", hash: 0x51a1ac854de041a9) }
        static var previewRiskyFileBlocked: String { Localization.translate(key: "QuickLook.Preview.RiskyFileBlocked", hash: 0xd7b2fbd9d83efd6a) }
        static func previewRiskyFileBlockedInfo(_ p1: String) -> String { Localization.translate(key: "QuickLook.Preview.RiskyFileBlockedInfo", hash: 0x38dda688b781e5cd, [p1]) }
        static var previewShowInFinder: String { Localization.translate(key: "QuickLook.Preview.ShowInFinder", hash: 0xf4ae17889cecec50) }
    }

    enum search {
        static var ad: String { Localization.translate(key: "Search.Ad", hash: 0x5cce29588a5b56fa) }
        static var adRemoveAd: String { Localization.translate(key: "Search.Ad.RemoveAd", hash: 0xcd839b1ca17e1bab) }
        static var adSponsorInfo: String { Localization.translate(key: "Search.Ad.SponsorInfo", hash: 0x91f42d4d7c529be3) }
    }

    enum text {
        static var contextCopyLink: String { Localization.translate(key: "Text.Context.Copy.Link", hash: 0x0c06cd57bf649da8) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }

    enum video {
        static var qualityAuto: String { Localization.translate(key: "Video.Quality.Auto", hash: 0xf955935bf4734429) }
    }

    enum voiceOver {
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonExitFullscreen: String { Localization.translate(key: "VoiceOver.Common.ExitFullscreen", hash: 0x8c609c066aa35a5c) }
        static var commonExpand: String { Localization.translate(key: "VoiceOver.Common.Expand", hash: 0xe03d74a2edd97911) }
        static var commonFullscreen: String { Localization.translate(key: "VoiceOver.Common.Fullscreen", hash: 0xab71ffc412de99a1) }
        static var commonMute: String { Localization.translate(key: "VoiceOver.Common.Mute", hash: 0x9842d6f6fb72bc0b) }
        static var commonNext: String { Localization.translate(key: "VoiceOver.Common.Next", hash: 0x8cf8e5905ed1a643) }
        static var commonOptions: String { Localization.translate(key: "VoiceOver.Common.Options", hash: 0xe98848e19e09cbd9) }
        static var commonPhoto: String { Localization.translate(key: "VoiceOver.Common.Photo", hash: 0x492ecd736894577f) }
        static var commonPictureInPicture: String { Localization.translate(key: "VoiceOver.Common.PictureInPicture", hash: 0x98a7991fd1099315) }
        static var commonPlaybackPosition: String { Localization.translate(key: "VoiceOver.Common.PlaybackPosition", hash: 0x8e12d421c098b79d) }
        static var commonPrevious: String { Localization.translate(key: "VoiceOver.Common.Previous", hash: 0x918e25905fd8ba9d) }
        static var commonUnmute: String { Localization.translate(key: "VoiceOver.Common.Unmute", hash: 0x5ee547b2d7d04079) }
        static var commonVideo: String { Localization.translate(key: "VoiceOver.Common.Video", hash: 0x8cfd3c0833120ebe) }
        static var commonVolume: String { Localization.translate(key: "VoiceOver.Common.Volume", hash: 0x36955108677e1f2b) }
        static var galleryTitle: String { Localization.translate(key: "VoiceOver.Gallery.Title", hash: 0xdd131f62cf100189) }
        static var mediaForward15: String { Localization.translate(key: "VoiceOver.Media.Forward15", hash: 0xaaeec7339e95bff4) }
        static var mediaPlaybackPause: String { Localization.translate(key: "VoiceOver.Media.PlaybackPause", hash: 0x7c6f4e5ddb077a2b) }
        static var mediaPlaybackPlay: String { Localization.translate(key: "VoiceOver.Media.PlaybackPlay", hash: 0xbb59c40cbcc9f770) }
        static var mediaRewind15: String { Localization.translate(key: "VoiceOver.Media.Rewind15", hash: 0xe0d05f07698f5b0d) }
    }
}
