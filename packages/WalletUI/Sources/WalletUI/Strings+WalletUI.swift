import Foundation
import Localization

enum L {
    enum alert {
        static var userDoesntExists: String { Localization.translate(key: "Alert.UserDoesntExists", hash: 0x75a594bfff672fec) }
    }

    enum inAppLinks {
        static var invalidWalletLink: String { Localization.translate(key: "InAppLinks.InvalidWalletLink", hash: 0xa8f6bd2541cc8086) }
    }

    enum wallet {
        static var biometricsConfirmAccess: String { Localization.translate(key: "Wallet.Biometrics.ConfirmAccess", hash: 0x295f40fdc8a7adbd) }
        static var flowAuthorizationConfirmAccessReason: String { Localization.translate(key: "Wallet.FlowAuthorization.ConfirmAccessReason", hash: 0x124030222bc35ad6) }
        static var flowAuthorizationRestoreReason: String { Localization.translate(key: "Wallet.FlowAuthorization.RestoreReason", hash: 0xf0b0921f68fb3c9a) }
    }
}
