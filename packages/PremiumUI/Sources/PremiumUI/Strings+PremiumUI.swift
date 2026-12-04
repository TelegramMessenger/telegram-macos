import Foundation
import Localization

enum L {
    enum app {
        static func maxFileSizeNew(_ p1: String) -> String { Localization.translate(key: "App.MaxFileSizeNew", hash: 0x444e9b8147f95739, [p1]) }
    }

    enum business {
        static var switchAd: String { Localization.translate(key: "Business.SwitchAd", hash: 0x2e08bb24982a54be) }
        static var switchAdInfo: String { Localization.translate(key: "Business.SwitchAd.Info", hash: 0x81fa998d4cf7cf03) }
        static var switchAdTitle: String { Localization.translate(key: "Business.SwitchAd.Title", hash: 0x1ce05c818aa1e2f1) }
    }

    enum chatList {
        static var authorHidden: String { Localization.translate(key: "ChatList.AuthorHidden", hash: 0x5ec9c8052bb4b61d) }
    }

    enum giftLink {
        static var useSuccess: String { Localization.translate(key: "GiftLink.UseSuccess", hash: 0xa1ca36bb55c94e09) }
    }

    enum modal {
        static var ok: String { Localization.translate(key: "Modal.OK", hash: 0xfdd8041160d92c15) }
    }

    enum payments {
        static var invoiceNotExists: String { Localization.translate(key: "Payments.Invoice.NotExists", hash: 0x796b6db5285deb01) }
    }

    enum peer {
        static var deletedUser: String { Localization.translate(key: "Peer.DeletedUser", hash: 0x156478dca6a4dab2) }
    }

    enum premium {
        static var boardingAboutText: String { Localization.translate(key: "Premium.Boarding.About.Text", hash: 0x8822f7d1addb4391) }
        static var boardingAboutTitle: String { Localization.translate(key: "Premium.Boarding.About.Title", hash: 0xbc15c27d18414a44) }
        static var boardingAboutTos: String { Localization.translate(key: "Premium.Boarding.About.Tos", hash: 0xc489bb45dea618f6) }
        static var boardingAppStoreCancelled: String { Localization.translate(key: "Premium.Boarding.AppStore.Cancelled", hash: 0x50fffec36ff05439) }
        static var boardingAppStoreSuccess: String { Localization.translate(key: "Premium.Boarding.AppStore.Success", hash: 0x918373b6115fe6c8) }
        static var boardingAvatarInfo: String { Localization.translate(key: "Premium.Boarding.Avatar.Info", hash: 0xfdba0149de36c5e4) }
        static var boardingAvatarTitle: String { Localization.translate(key: "Premium.Boarding.Avatar.Title", hash: 0xbbc6beeb96922ac2) }
        static var boardingBadgeInfo: String { Localization.translate(key: "Premium.Boarding.Badge.Info", hash: 0x32955799c9e46c08) }
        static var boardingBadgeTitle: String { Localization.translate(key: "Premium.Boarding.Badge.Title", hash: 0xeb678d487fb0af45) }
        static var boardingChatsInfo: String { Localization.translate(key: "Premium.Boarding.Chats.Info", hash: 0x7c336b9f4f204084) }
        static var boardingChatsTitle: String { Localization.translate(key: "Premium.Boarding.Chats.Title", hash: 0xd25dd5aa8a2764d4) }
        static var boardingColorsInfo: String { Localization.translate(key: "Premium.Boarding.Colors.Info", hash: 0xb889bf83471320f8) }
        static var boardingColorsTitle: String { Localization.translate(key: "Premium.Boarding.Colors.Title", hash: 0xa5b04aebf911dae3) }
        static var boardingDoubleAccounts: String { Localization.translate(key: "Premium.Boarding.Double.Accounts", hash: 0xa56de2a61f729943) }
        static func boardingDoubleAccountsInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Double.Accounts.Info", hash: 0xf5091df77e24a2c8, [p1]) }
        static var boardingDoubleBio: String { Localization.translate(key: "Premium.Boarding.Double.Bio", hash: 0xf071ccd65083b26c) }
        static var boardingDoubleBioInfo: String { Localization.translate(key: "Premium.Boarding.Double.Bio.Info", hash: 0xc4ceac44f052d0bb) }
        static var boardingDoubleCaptions: String { Localization.translate(key: "Premium.Boarding.Double.Captions", hash: 0x856701ac671469a1) }
        static var boardingDoubleCaptionsInfo: String { Localization.translate(key: "Premium.Boarding.Double.Captions.Info", hash: 0xc778a09d9ac055c0) }
        static var boardingDoubleChatsPerFolder: String { Localization.translate(key: "Premium.Boarding.Double.ChatsPerFolder", hash: 0x050544391a08ed11) }
        static func boardingDoubleChatsPerFolderInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Double.ChatsPerFolder.Info", hash: 0xfa91f3fe825b19ae, [p1]) }
        static var boardingDoubleFavedStickers: String { Localization.translate(key: "Premium.Boarding.Double.FavedStickers", hash: 0x3a9dc8317b1770a6) }
        static func boardingDoubleFavedStickersInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Double.FavedStickers.Info", hash: 0xd6b83fcb3e9f50bb, [p1]) }
        static var boardingDoubleFolders: String { Localization.translate(key: "Premium.Boarding.Double.Folders", hash: 0x5913506af8c55b05) }
        static func boardingDoubleFoldersInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Double.Folders.Info", hash: 0xbaf9f09f74673140, [p1]) }
        static var boardingDoubleGroupsAndChannels: String { Localization.translate(key: "Premium.Boarding.Double.GroupsAndChannels", hash: 0x1a756f703ebb6df3) }
        static func boardingDoubleGroupsAndChannelsInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Double.GroupsAndChannels.Info", hash: 0x0556527941e30cf0, [p1]) }
        static func boardingDoubleInfo(_ p1: String, _ p2: String, _ p3: String, _ p4: String) -> String { Localization.translate(key: "Premium.Boarding.Double.Info", hash: 0x76a1e0aa35b68f8d, [p1, p2, p3, p4]) }
        static var boardingDoublePinnedChats: String { Localization.translate(key: "Premium.Boarding.Double.PinnedChats", hash: 0x494721f82150a384) }
        static func boardingDoublePinnedChatsInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Double.PinnedChats.Info", hash: 0xaf994cb800b8c492, [p1]) }
        static var boardingDoublePublicLinks: String { Localization.translate(key: "Premium.Boarding.Double.PublicLinks", hash: 0x0e9001cc391f8842) }
        static func boardingDoublePublicLinksInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Double.PublicLinks.Info", hash: 0xc31a72f3320b0f57, [p1]) }
        static var boardingDoubleSavedGifs: String { Localization.translate(key: "Premium.Boarding.Double.SavedGifs", hash: 0xe9a9f22bee11acfd) }
        static func boardingDoubleSavedGifsInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Double.SavedGifs.Info", hash: 0xe84935415ccd040f, [p1]) }
        static var boardingDoubleTitle: String { Localization.translate(key: "Premium.Boarding.Double.Title", hash: 0x80823fb13d167783) }
        static var boardingDownloadInfo: String { Localization.translate(key: "Premium.Boarding.Download.Info", hash: 0xe9da53765b0d4635) }
        static var boardingDownloadTitle: String { Localization.translate(key: "Premium.Boarding.Download.Title", hash: 0xd646f61e252608dd) }
        static var boardingEmojiInfo: String { Localization.translate(key: "Premium.Boarding.Emoji.Info", hash: 0x8b459fa375843edb) }
        static var boardingEmojiTitle: String { Localization.translate(key: "Premium.Boarding.Emoji.Title", hash: 0xa481a1dd5fce8c9c) }
        static func boardingFileSizeInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.FileSize.Info", hash: 0x49dbb0e11f59b49a, [p1]) }
        static var boardingFileSizeTitle: String { Localization.translate(key: "Premium.Boarding.FileSize.Title", hash: 0x31a13b7efc5407de) }
        static var boardingGotTitle: String { Localization.translate(key: "Premium.Boarding.Got.Title", hash: 0xa5765cd299d88536) }
        static var boardingGraceText: String { Localization.translate(key: "Premium.Boarding.GraceText", hash: 0xb2772a5236ca25bd) }
        static var boardingGraceTitle: String { Localization.translate(key: "Premium.Boarding.GraceTitle", hash: 0x110fcd0da077b1e2) }
        static var boardingInfo: String { Localization.translate(key: "Premium.Boarding.Info", hash: 0x7951c009d90f9a83) }
        static var boardingLastSeenInfo: String { Localization.translate(key: "Premium.Boarding.LastSeen.Info", hash: 0x15144d0b1ba85c1a) }
        static var boardingLastSeenTitle: String { Localization.translate(key: "Premium.Boarding.LastSeen.Title", hash: 0xb0621d57080caca6) }
        static var boardingMessagePrivacyInfo: String { Localization.translate(key: "Premium.Boarding.MessagePrivacy.Info", hash: 0xd3fbf4c05138a95c) }
        static var boardingMessagePrivacyTitle: String { Localization.translate(key: "Premium.Boarding.MessagePrivacy.Title", hash: 0x12031323690f9a24) }
        static var boardingNoAdsInfo: String { Localization.translate(key: "Premium.Boarding.NoAds.Info", hash: 0xdbb16d4265ba82c4) }
        static var boardingNoAdsTitle: String { Localization.translate(key: "Premium.Boarding.NoAds.Title", hash: 0xdbcd6dc067486c5f) }
        static var boardingPaymentNotAvailalbe: String { Localization.translate(key: "Premium.Boarding.Payment.NotAvailalbe", hash: 0x687701322bb47948) }
        static var boardingPeerGiftInfo: String { Localization.translate(key: "Premium.Boarding.Peer.Gift.Info", hash: 0x3b555661bdc263ca) }
        static var boardingPeerGiftLinkInfo: String { Localization.translate(key: "Premium.Boarding.Peer.Gift.LinkInfo", hash: 0x57a1a7b1e30937f9) }
        static func boardingPeerGiftTitleUpdated(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Boarding.Peer.Gift.Title.Updated", hash: 0x135aba05452fe1bb, [p1, p2]) }
        static var boardingPeerGiftYouInfo: String { Localization.translate(key: "Premium.Boarding.Peer.Gift.You.Info", hash: 0x67303ab1267dd19e) }
        static func boardingPeerGiftYouTitleUpdated(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Boarding.Peer.Gift.You.Title.Updated", hash: 0xc48edfda0c3ce9c4, [p1, p2]) }
        static var boardingPeerInfo: String { Localization.translate(key: "Premium.Boarding.Peer.Info", hash: 0xe9f4525834eac731) }
        static func boardingPeerStatusCustomTitle(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Boarding.PeerStatus.Custom.Title", hash: 0x181800601507e1c0, [p1, p2]) }
        static func boardingPeerStatusDefaultTitle(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.PeerStatus.Default.Title", hash: 0x86c6b7951bcedaac, [p1]) }
        static var boardingPeerStatusInfo: String { Localization.translate(key: "Premium.Boarding.PeerStatus.Info", hash: 0x42ddff48f03972b5) }
        static func boardingPeerTitle(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Peer.Title", hash: 0x8c7c86818ac34968, [p1]) }
        static var boardingReactionsNewInfo: String { Localization.translate(key: "Premium.Boarding.ReactionsNew.Info", hash: 0x5c5af3bd1482cc31) }
        static var boardingReactionsNewTitle: String { Localization.translate(key: "Premium.Boarding.ReactionsNew.Title", hash: 0xd2233aa3ee773a43) }
        static func boardingRenewMonth(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Renew.Month", hash: 0x9735ba2793648904, [p1]) }
        static func boardingRenewSixMonth(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Renew.SixMonth", hash: 0x3ed88578cccf9667, [p1]) }
        static func boardingRenewTwoYears(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Renew.TwoYears", hash: 0x4bcb9b887610018b, [p1]) }
        static func boardingRenewYear(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Renew.Year", hash: 0x08daf69c9e272a18, [p1]) }
        static var boardingSavedTagsInfo: String { Localization.translate(key: "Premium.Boarding.SavedTags.Info", hash: 0xc0a92bd3fd89080d) }
        static var boardingSavedTagsTitle: String { Localization.translate(key: "Premium.Boarding.SavedTags.Title", hash: 0x9eea07e014cd3c84) }
        static var boardingStatusInfo: String { Localization.translate(key: "Premium.Boarding.Status.Info", hash: 0xbaded7f15c302061) }
        static var boardingStatusTitle: String { Localization.translate(key: "Premium.Boarding.Status.Title", hash: 0xfa3ec4d5657dca5b) }
        static var boardingStickersInfo: String { Localization.translate(key: "Premium.Boarding.Stickers.Info", hash: 0x136f6a20cdaf0594) }
        static var boardingStickersTitle: String { Localization.translate(key: "Premium.Boarding.Stickers.Title", hash: 0xaa1a94d430863ce6) }
        static var boardingStoriesInfo: String { Localization.translate(key: "Premium.Boarding.Stories.Info", hash: 0xf63aef5d2652ef60) }
        static var boardingStoriesTitle: String { Localization.translate(key: "Premium.Boarding.Stories.Title", hash: 0xf722ad9cc80e15fd) }
        static func boardingSubscribeMonth(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Subscribe.Month", hash: 0x60bd5a17ece8389c, [p1]) }
        static func boardingSubscribeSixMonth(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Subscribe.SixMonth", hash: 0xdb0308fc6b59798f, [p1]) }
        static func boardingSubscribeTwoYears(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Subscribe.TwoYears", hash: 0xb05ee3e7ea33ed09, [p1]) }
        static func boardingSubscribeYear(_ p1: String) -> String { Localization.translate(key: "Premium.Boarding.Subscribe.Year", hash: 0xa270595d9da2a789, [p1]) }
        static var boardingTitle: String { Localization.translate(key: "Premium.Boarding.Title", hash: 0xc1803b5204204f18) }
        static var boardingTranslateInfo: String { Localization.translate(key: "Premium.Boarding.Translate.Info", hash: 0x439745c85cbde7a0) }
        static var boardingTranslateTitle: String { Localization.translate(key: "Premium.Boarding.Translate.Title", hash: 0xdef4cde65fecf3c8) }
        static var boardingVoiceInfo: String { Localization.translate(key: "Premium.Boarding.Voice.Info", hash: 0xd6602720db767744) }
        static var boardingVoiceTitle: String { Localization.translate(key: "Premium.Boarding.Voice.Title", hash: 0x5738563d977b7b35) }
        static var boardingWallpapersInfo: String { Localization.translate(key: "Premium.Boarding.Wallpapers.Info", hash: 0x8fb8d8d9d51c1219) }
        static var boardingWallpapersTitle: String { Localization.translate(key: "Premium.Boarding.Wallpapers.Title", hash: 0xaac8b3b3927ef3e9) }
        static func limitAboutInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.About.Info", hash: 0x6b2581d9a064aeaf, [p1, p2]) }
        static func limitAccountsInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Accounts.Info", hash: 0x16922ad2ed1a1beb, [p1]) }
        static func limitCaptionInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.Caption.Info", hash: 0x5a201d0637f28f84, [p1, p2]) }
        static func limitChannelsInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.Channels.Info", hash: 0xcb888a575ab626f0, [p1, p2]) }
        static func limitChatInFoldersInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.ChatInFolders.Info", hash: 0xfef76c4cbe1932b2, [p1, p2]) }
        static func limitFaveStickersInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.FaveStickers.Info", hash: 0xa92b74dd5946633b, [p1, p2]) }
        static func limitFileSizeInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.FileSize.Info", hash: 0xf38573d2fd974d61, [p1, p2]) }
        static func limitFoldersInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.Folders.Info", hash: 0x8cd09ad7da5ba53e, [p1, p2]) }
        static var limitFree: String { Localization.translate(key: "Premium.Limit.Free", hash: 0xae41061f4a601bbf) }
        static var limitIncrease: String { Localization.translate(key: "Premium.Limit.Increase", hash: 0x2627e3ce2b36254b) }
        static func limitLockedAboutInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.About.Info", hash: 0x0899f1187d709d6e, [p1]) }
        static func limitLockedAccountsInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.Accounts.Info", hash: 0x9759522b7f4a1adc, [p1]) }
        static func limitLockedCaptionInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.Caption.Info", hash: 0x24a694ae671ae53f, [p1]) }
        static func limitLockedChannelsInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.Channels.Info", hash: 0x13a5facd63bdba00, [p1]) }
        static func limitLockedChatInFoldersInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.ChatInFolders.Info", hash: 0x6279179842a7d8be, [p1]) }
        static func limitLockedFaveStickersInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.FaveStickers.Info", hash: 0xdf8af9e12c67ff2f, [p1]) }
        static func limitLockedFileSizeInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.FileSize.Info", hash: 0xe773987e6045610f, [p1]) }
        static func limitLockedFoldersInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.Folders.Info", hash: 0x0c8092b786861640, [p1]) }
        static func limitLockedPinInArchiveInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.PinInArchive.Info", hash: 0xa301fbf5e99adf01, [p1]) }
        static func limitLockedPinInFoldersInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.PinInFolders.Info", hash: 0xb7d572027b25e4ce, [p1]) }
        static func limitLockedPinInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.Pin.Info", hash: 0xb59f50bbd7c464c7, [p1]) }
        static var limitLockedPublicLinkInfo: String { Localization.translate(key: "Premium.Limit.Locked.PublicLink.Info", hash: 0x89f98d8f02c89e8a) }
        static func limitLockedSavedGifsInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.SavedGifs.Info", hash: 0x70206556ca409703, [p1]) }
        static func limitLockedSharedFoldersInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.SharedFolders.Info", hash: 0xc26caa89f08d11d0, [p1]) }
        static func limitLockedSharedFoldersInvitesInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.Locked.SharedFoldersInvites.Info", hash: 0x38bdcd51196d363b, [p1]) }
        static func limitPinInArchiveInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.PinInArchive.Info", hash: 0xd656b35ed87ad936, [p1, p2]) }
        static func limitPinInFoldersInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.PinInFolders.Info", hash: 0x52f2e3391345caf5, [p1, p2]) }
        static func limitPinInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.Pin.Info", hash: 0x604d89329cfe5bd3, [p1, p2]) }
        static var limitPremium: String { Localization.translate(key: "Premium.Limit.Premium", hash: 0xa6378c9675f3e598) }
        static func limitPublicLinkInfo(_ p1: String) -> String { Localization.translate(key: "Premium.Limit.PublicLink.Info", hash: 0x43c77eb5d29951fc, [p1]) }
        static var limitReached: String { Localization.translate(key: "Premium.Limit.Reached", hash: 0x01ef9bda2749fbaf) }
        static func limitSavedGifsInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.SavedGifs.Info", hash: 0x21b203b39394f45a, [p1, p2]) }
        static func limitSharedFoldersInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.SharedFolders.Info", hash: 0xfde5c9ce8f18fdc7, [p1, p2]) }
        static func limitSharedFoldersInvitesInfo(_ p1: String, _ p2: String) -> String { Localization.translate(key: "Premium.Limit.SharedFoldersInvites.Info", hash: 0x8ec76016ff7d7380, [p1, p2]) }
        static var periodAnnual: String { Localization.translate(key: "Premium.Period.Annual", hash: 0xbacec7321406a013) }
        static var periodMonthly: String { Localization.translate(key: "Premium.Period.Monthly", hash: 0x7e63bc1d1ab4eafd) }
        static func periodPrice(_ p1: String) -> String { Localization.translate(key: "Premium.Period.Price", hash: 0x91ca75ff234326cf, [p1]) }
        static func periodPriceTwoYear(_ p1: String) -> String { Localization.translate(key: "Premium.Period.Price.TwoYear", hash: 0x1962a0d356864082, [p1]) }
        static func periodPriceYear(_ p1: String) -> String { Localization.translate(key: "Premium.Period.Price.Year", hash: 0x509ae1a80fe032b8, [p1]) }
        static var periodSixMonth: String { Localization.translate(key: "Premium.Period.SixMonth", hash: 0xf58718942200bec2) }
        static var periodTwoYears: String { Localization.translate(key: "Premium.Period.TwoYears", hash: 0xd923670d854b34f9) }
        static var purchaseErrorCantMakePayments: String { Localization.translate(key: "Premium.Purchase.ErrorCantMakePayments", hash: 0x9422ff694beb7a8c) }
        static var purchaseErrorNetwork: String { Localization.translate(key: "Premium.Purchase.ErrorNetwork", hash: 0xa0fa784edc47c00e) }
        static var purchaseErrorNotAllowed: String { Localization.translate(key: "Premium.Purchase.ErrorNotAllowed", hash: 0xac2fa0f375903bfe) }
        static var purchaseErrorUnknown: String { Localization.translate(key: "Premium.Purchase.ErrorUnknown", hash: 0xca3795d6719bb3d0) }
        static var restoreErrorUnknown: String { Localization.translate(key: "Premium.Restore.ErrorUnknown", hash: 0x352d4dfd40136c75) }
        static var restoreSuccess: String { Localization.translate(key: "Premium.Restore.Success", hash: 0x647cd47fa39a3402) }
        static var showStatusOr: String { Localization.translate(key: "Premium.ShowStatus.Or", hash: 0xd14952b04123780c) }
        static var showStatusShowMyReadTime: String { Localization.translate(key: "Premium.ShowStatus.ShowMyReadTime", hash: 0x2ae33f377350191e) }
        static var showStatusShowMyStatus: String { Localization.translate(key: "Premium.ShowStatus.ShowMyStatus", hash: 0x93bd1f1cface9877) }
        static var showStatusShowYourLastSeen: String { Localization.translate(key: "Premium.ShowStatus.ShowYourLastSeen", hash: 0x51112a086e5be074) }
        static func showStatusShowYourLastSeenInfo(_ p1: String) -> String { Localization.translate(key: "Premium.ShowStatus.ShowYourLastSeen.Info", hash: 0xf40bac0348fea3e8, [p1]) }
        static var showStatusShowYourReadDate: String { Localization.translate(key: "Premium.ShowStatus.ShowYourReadDate", hash: 0x698dea4180157c29) }
        static func showStatusShowYourReadDateInfo(_ p1: String) -> String { Localization.translate(key: "Premium.ShowStatus.ShowYourReadDate.Info", hash: 0xf2c902f72411ff2b, [p1]) }
        static var showStatusSubscribe: String { Localization.translate(key: "Premium.ShowStatus.Subscribe", hash: 0xaa5d294347100b8a) }
        static var showStatusSuccessLastSeen: String { Localization.translate(key: "Premium.ShowStatus.Success.LastSeen", hash: 0x7f92b87dc5e4ef1b) }
        static var showStatusSuccessReadTime: String { Localization.translate(key: "Premium.ShowStatus.Success.ReadTime", hash: 0xcb52d95c8fa481eb) }
        static var showStatusUpgradeToPremium: String { Localization.translate(key: "Premium.ShowStatus.UpgradeToPremium", hash: 0x15fa3207e7ead78c) }
        static func showStatusUpgradeToPremiumLastSeenInfo(_ p1: String) -> String { Localization.translate(key: "Premium.ShowStatus.UpgradeToPremium.LastSeen.Info", hash: 0x7af911964b7b040e, [p1]) }
        static func showStatusUpgradeToPremiumReadInfo(_ p1: String) -> String { Localization.translate(key: "Premium.ShowStatus.UpgradeToPremium.Read.Info", hash: 0x286c6d74c0b52a93, [p1]) }
        static func starGiftInfo(_ p1: Int) -> String { Localization.translate(key: "Premium.StarGift.Info_other", pluralHashes: .init(zeroHolder: 0x361efa879d25c638, zero: 0xb897d38debac9557, one: 0xfe61218db5d15da6, two: 0x646ef005e8cf370f, few: 0x3ee694b086206b1c, many: 0x1c84153344e60e81, other: 0xf488ed954e88f0a7), [p1]) }
        static var starGiftTitle: String { Localization.translate(key: "Premium.StarGift.Title", hash: 0xbf90292be4458bd2) }
    }

    enum premiumBoarding {
        static var activateForFree: String { Localization.translate(key: "PremiumBoarding.ActivateForFree", hash: 0xaa5cbd54b1078591) }
        static var activateForFreeAlready: String { Localization.translate(key: "PremiumBoarding.ActivateForFree.Already", hash: 0xd2e876ebd5a174ad) }
        static var aiToolsInfo: String { Localization.translate(key: "PremiumBoarding.AIToolsInfo", hash: 0x20792e71a81aecff) }
        static var aiToolsTitle: String { Localization.translate(key: "PremiumBoarding.AIToolsTitle", hash: 0x77bc817fac34dd03) }
        static var businessAwayMessages: String { Localization.translate(key: "PremiumBoarding.Business.AwayMessages", hash: 0x1075e4606ff2f31b) }
        static var businessAwayMessagesInfo: String { Localization.translate(key: "PremiumBoarding.Business.AwayMessages.Info", hash: 0xa425bd580ae13fa1) }
        static var businessChatBots: String { Localization.translate(key: "PremiumBoarding.Business.ChatBots", hash: 0x6c63e28d1f981875) }
        static var businessChatBotsInfo: String { Localization.translate(key: "PremiumBoarding.Business.ChatBots.Info", hash: 0x1e5fe1810d0b0658) }
        static var businessGreetingMessages: String { Localization.translate(key: "PremiumBoarding.Business.GreetingMessages", hash: 0x74501b5daca3237a) }
        static var businessGreetingMessagesInfo: String { Localization.translate(key: "PremiumBoarding.Business.GreetingMessages.Info", hash: 0xce14e408db30599f) }
        static var businessIntro: String { Localization.translate(key: "PremiumBoarding.Business.Intro", hash: 0x13cdf63fc8c2de7f) }
        static var businessIntroInfo: String { Localization.translate(key: "PremiumBoarding.Business.Intro.Info", hash: 0x5d3c0cdf168c7394) }
        static var businessLinks: String { Localization.translate(key: "PremiumBoarding.Business.Links", hash: 0xf89e591dbd0914f0) }
        static var businessLinksInfo: String { Localization.translate(key: "PremiumBoarding.Business.Links.Info", hash: 0xd13eb394d2457d88) }
        static var businessLocation: String { Localization.translate(key: "PremiumBoarding.Business.Location", hash: 0x547f6a56725a555c) }
        static var businessLocationInfo: String { Localization.translate(key: "PremiumBoarding.Business.Location.Info", hash: 0x4ae4ef15161f2252) }
        static var businessOpeningHours: String { Localization.translate(key: "PremiumBoarding.Business.OpeningHours", hash: 0x1396522bf5e3caec) }
        static var businessOpeningHoursInfo: String { Localization.translate(key: "PremiumBoarding.Business.OpeningHours.Info", hash: 0x4ee6b9d645a19285) }
        static var businessQuickReplies: String { Localization.translate(key: "PremiumBoarding.Business.QuickReplies", hash: 0xa03861e4cdd7c7d5) }
        static var businessQuickRepliesInfo: String { Localization.translate(key: "PremiumBoarding.Business.QuickReplies.Info", hash: 0x3f7deecddaa88c61) }
        static var businessTelegramBusiness: String { Localization.translate(key: "PremiumBoarding.Business.TelegramBusiness", hash: 0x0c5418c9aae829c0) }
        static var businessTelegramBusinessHeaderInfo1: String { Localization.translate(key: "PremiumBoarding.Business.TelegramBusiness.HeaderInfo1", hash: 0x24aeb99041c7b3e2) }
        static var businessTelegramBusinessHeaderInfo2: String { Localization.translate(key: "PremiumBoarding.Business.TelegramBusiness.HeaderInfo2", hash: 0x9ce844a31ae545b2) }
        static var businessTelegramBusinessInfo: String { Localization.translate(key: "PremiumBoarding.Business.TelegramBusiness.Info", hash: 0xb4af56fa415a4db6) }
        static var disableSharing: String { Localization.translate(key: "PremiumBoarding.DisableSharing", hash: 0xf0c330571012cfa9) }
        static var disableSharingInfo: String { Localization.translate(key: "PremiumBoarding.DisableSharingInfo", hash: 0x24a7e61486a7cf23) }
        static func moreBusinessHeader(_ p1: Int) -> String { Localization.translate(key: "PremiumBoarding.MoreBusinessHeader_other", pluralHashes: .init(zeroHolder: 0x78d5e5a409740ec9, zero: 0x2562df90a3e5dc55, one: 0x1983a3a5982616ca, two: 0xb91a56345cb1ca4d, few: 0x5371ee48c13065a8, many: 0x630fc107273688a9, other: 0x7e82d4a1a7585f87), [p1]) }
        static var richFormattingInfo: String { Localization.translate(key: "PremiumBoarding.RichFormattingInfo", hash: 0xe9390d49130f3d8b) }
        static var richFormattingTitle: String { Localization.translate(key: "PremiumBoarding.RichFormattingTitle", hash: 0xf45e495006010f73) }
        static var storiesExpirationDurationInfo: String { Localization.translate(key: "PremiumBoarding.Stories.ExpirationDuration.Info", hash: 0x35d744dbfe6b57f5) }
        static var storiesExpirationDurationTitle: String { Localization.translate(key: "PremiumBoarding.Stories.ExpirationDuration.Title", hash: 0x44825bd9d2b423dd) }
        static var storiesHighQualityInfo: String { Localization.translate(key: "PremiumBoarding.Stories.HighQuality.Info", hash: 0x40be283dfdf53f75) }
        static var storiesHighQualityTitle: String { Localization.translate(key: "PremiumBoarding.Stories.HighQuality.Title", hash: 0x1d1dd1491c4064f9) }
        static var storiesLinkFormattingInfo: String { Localization.translate(key: "PremiumBoarding.Stories.LinkFormatting.Info", hash: 0xe046dd128366f506) }
        static var storiesLinkFormattingTitle: String { Localization.translate(key: "PremiumBoarding.Stories.LinkFormatting.Title", hash: 0xc536e35461fcf28d) }
        static var storiesLongerCaptionInfo: String { Localization.translate(key: "PremiumBoarding.Stories.LongerCaption.Info", hash: 0x84c1482feb3ec13f) }
        static var storiesLongerCaptionTitle: String { Localization.translate(key: "PremiumBoarding.Stories.LongerCaption.Title", hash: 0x5ff8b668e77a5b3f) }
        static var storiesPermanentHistoryViewInfo: String { Localization.translate(key: "PremiumBoarding.Stories.PermanentHistoryView.Info", hash: 0x3f7773476304d687) }
        static var storiesPermanentHistoryViewTitle: String { Localization.translate(key: "PremiumBoarding.Stories.PermanentHistoryView.Title", hash: 0x3d2efd9429fe9bc4) }
        static var storiesPriorityOrderInfo: String { Localization.translate(key: "PremiumBoarding.Stories.PriorityOrder.Info", hash: 0x19e611c41cfcd347) }
        static var storiesPriorityOrderTitle: String { Localization.translate(key: "PremiumBoarding.Stories.PriorityOrder.Title", hash: 0x13cb115bbacd0606) }
        static var storiesSaveToGalleryInfo: String { Localization.translate(key: "PremiumBoarding.Stories.SaveToGallery.Info", hash: 0x5c337586c58ffc9b) }
        static var storiesSaveToGalleryTitle: String { Localization.translate(key: "PremiumBoarding.Stories.SaveToGallery.Title", hash: 0x2b91e3333c64b57f) }
        static var storiesStealthModeInfo: String { Localization.translate(key: "PremiumBoarding.Stories.StealthMode.Info", hash: 0x40656730cd692ac3) }
        static var storiesStealthModeTitle: String { Localization.translate(key: "PremiumBoarding.Stories.StealthMode.Title", hash: 0x719cc8685e3867f4) }
        static var tagFolders: String { Localization.translate(key: "PremiumBoarding.TagFolders", hash: 0xf25d2aaab208d127) }
        static var tagFoldersInfo: String { Localization.translate(key: "PremiumBoarding.TagFolders.Info", hash: 0x9b8b274e5ee62979) }
        static var todo: String { Localization.translate(key: "PremiumBoarding.Todo", hash: 0x03bf3e7c48e7dd62) }
        static var todoInfo: String { Localization.translate(key: "PremiumBoarding.Todo.Info", hash: 0x041054ed7a5f2043) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum voiceOver {
        static var commonBack: String { Localization.translate(key: "VoiceOver.Common.Back", hash: 0x7a0a692aacf27b5f) }
        static var commonClose: String { Localization.translate(key: "VoiceOver.Common.Close", hash: 0x1d6595888f81ea45) }
        static var commonCopy: String { Localization.translate(key: "VoiceOver.Common.Copy", hash: 0xf605f43a4da1739c) }
        static var commonSticker: String { Localization.translate(key: "VoiceOver.Common.Sticker", hash: 0x061db21fe4377450) }
    }
}
