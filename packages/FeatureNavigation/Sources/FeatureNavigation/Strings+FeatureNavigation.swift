import Foundation
import Localization

enum L {
    enum birthday {
        static var alertAdded: String { Localization.translate(key: "Birthday.Alert.Added", hash: 0x9b8e4dbd90ddf841) }
    }

    enum login {
        static var floodWait: String { Localization.translate(key: "Login.FloodWait", hash: 0xc8e5542949e8898c) }
    }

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
