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
