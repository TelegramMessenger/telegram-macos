import InputDataUI
import LoomTelegramAPI
import SwiftSignalKit
import PasscodeCore
import Postbox
import TelegramContext
import TelegramCore
import WalletContext

@available(macOS 10.15, *)
public struct WalletUIHooks {
    public typealias Submit = (WalletContext, WalletContext.PreparedTransfer, PeerId?, PasscodeSession?) -> Signal<LoomTransferEvent, WalletContext.WalletError>
    let submit: Submit
    let walletContext: (any AccountContextProtocol) -> WalletContext?
    let restrictsTrading: () -> Bool
    let giftReviewHeader: (StarGift.UniqueGift, any AccountContextProtocol, @escaping () -> Void) -> ModalAlertData.LoomRegion
    let onrampNavigation: (any AccountContextProtocol, String) -> (() -> Void)?
    let syncPasscodeCredential: (String, String) -> Void
    let authenticateBiometrics: (String, PasscodeSession.Lifetime, String, @escaping (PasscodeSession?) -> Void) -> Void

    public init(
        submit: @escaping Submit,
        walletContext: @escaping (any AccountContextProtocol) -> WalletContext?,
        restrictsTrading: @escaping () -> Bool,
        giftReviewHeader: @escaping (StarGift.UniqueGift, any AccountContextProtocol, @escaping () -> Void) -> ModalAlertData.LoomRegion,
        onrampNavigation: @escaping (any AccountContextProtocol, String) -> (() -> Void)?,
        syncPasscodeCredential: @escaping (String, String) -> Void,
        authenticateBiometrics: @escaping (String, PasscodeSession.Lifetime, String, @escaping (PasscodeSession?) -> Void) -> Void = { _, _, _, completion in completion(nil) }
    ) {
        self.submit = submit
        self.walletContext = walletContext
        self.restrictsTrading = restrictsTrading
        self.giftReviewHeader = giftReviewHeader
        self.onrampNavigation = onrampNavigation
        self.syncPasscodeCredential = syncPasscodeCredential
        self.authenticateBiometrics = authenticateBiometrics
    }

    private(set) static var shared: WalletUIHooks?

    public static func install(_ hooks: WalletUIHooks) {
        shared = hooks
    }
}
