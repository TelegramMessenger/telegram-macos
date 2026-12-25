import Foundation
import Localization

enum L {
    enum premium {
        static var boardingPaymentNotAvailalbe: String { Localization.translate(key: "Premium.Boarding.Payment.NotAvailalbe", hash: 0x687701322bb47948) }
    }

    enum star {
        static var listSpendTopupUnavailable: String { Localization.translate(key: "Star.List.SpendTopupUnavailable", hash: 0x10cacc1c058ca7da) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }
}
