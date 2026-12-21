import Foundation
import Localization

enum L {
    enum wallet {
        static var biometricsConfirmAccess: String { Localization.translate(key: "Wallet.Biometrics.ConfirmAccess", hash: 0x295f40fdc8a7adbd) }
        static var flowAuthorizationConfirmAccessReason: String { Localization.translate(key: "Wallet.FlowAuthorization.ConfirmAccessReason", hash: 0x124030222bc35ad6) }
        static var flowAuthorizationRestoreReason: String { Localization.translate(key: "Wallet.FlowAuthorization.RestoreReason", hash: 0xf0b0921f68fb3c9a) }
    }
}
