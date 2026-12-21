import Foundation
import Localization

enum L {
    enum app {
        static func maxFileSizeNew(_ p1: String) -> String { Localization.translate(key: "App.MaxFileSizeNew", hash: 0x444e9b8147f95739, [p1]) }
    }

    enum premium {
        static var boardingAppStoreCancelled: String { Localization.translate(key: "Premium.Boarding.AppStore.Cancelled", hash: 0x50fffec36ff05439) }
        static var boardingAppStoreSuccess: String { Localization.translate(key: "Premium.Boarding.AppStore.Success", hash: 0x918373b6115fe6c8) }
        static var boardingPaymentNotAvailalbe: String { Localization.translate(key: "Premium.Boarding.Payment.NotAvailalbe", hash: 0x687701322bb47948) }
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
        static var purchaseErrorCantMakePayments: String { Localization.translate(key: "Premium.Purchase.ErrorCantMakePayments", hash: 0x9422ff694beb7a8c) }
        static var purchaseErrorNetwork: String { Localization.translate(key: "Premium.Purchase.ErrorNetwork", hash: 0xa0fa784edc47c00e) }
        static var purchaseErrorNotAllowed: String { Localization.translate(key: "Premium.Purchase.ErrorNotAllowed", hash: 0xac2fa0f375903bfe) }
        static var purchaseErrorUnknown: String { Localization.translate(key: "Premium.Purchase.ErrorUnknown", hash: 0xca3795d6719bb3d0) }
        static var restoreErrorUnknown: String { Localization.translate(key: "Premium.Restore.ErrorUnknown", hash: 0x352d4dfd40136c75) }
        static var restoreSuccess: String { Localization.translate(key: "Premium.Restore.Success", hash: 0x647cd47fa39a3402) }
    }

    enum premiumBoarding {
        static var businessTelegramBusiness: String { Localization.translate(key: "PremiumBoarding.Business.TelegramBusiness", hash: 0x0c5418c9aae829c0) }
    }
}
