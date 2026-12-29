import ChatCore
import InputDataUI
import SwiftSignalKit
import PasscodeCore
import TelegramContext
import TelegramCore
import WalletContext

@available(macOS 10.15, *)
public struct WalletUIHooks {
    let walletContext: (any AccountContextProtocol) -> WalletContext?
    let giftReviewHeader: (StarGift.UniqueGift, any AccountContextProtocol, @escaping () -> Void) -> ModalAlertData.LoomRegion
    let onrampNavigation: (any AccountContextProtocol, String) -> (() -> Void)?
    let syncPasscodeCredential: (String, String) -> Void
    let authenticateBiometrics: (String, PasscodeSession.Lifetime, String, @escaping (PasscodeSession?) -> Void) -> Void

    public init(
        walletContext: @escaping (any AccountContextProtocol) -> WalletContext?,
        giftReviewHeader: @escaping (StarGift.UniqueGift, any AccountContextProtocol, @escaping () -> Void) -> ModalAlertData.LoomRegion,
        onrampNavigation: @escaping (any AccountContextProtocol, String) -> (() -> Void)?,
        syncPasscodeCredential: @escaping (String, String) -> Void,
        authenticateBiometrics: @escaping (String, PasscodeSession.Lifetime, String, @escaping (PasscodeSession?) -> Void) -> Void = { _, _, _, completion in completion(nil) }
    ) {
        self.walletContext = walletContext
        self.giftReviewHeader = giftReviewHeader
        self.onrampNavigation = onrampNavigation
        self.syncPasscodeCredential = syncPasscodeCredential
        self.authenticateBiometrics = authenticateBiometrics
    }

    static var shared: WalletUIHooks?

    public static func install(_ hooks: WalletUIHooks, withWalletAvailability: ((any AccountContextProtocol, @escaping (Bool) -> Void) -> Void)? = nil) {
        shared = hooks
        guard let withWalletAvailability else { return }
        var chat = ChatHistoryWalletHooks()
        chat.withWalletAvailability = withWalletAvailability
        chat.walletContext = hooks.walletContext
        chat.resolveTonAddress = { context, address in
            hooks.walletContext(context).map { walletTonAddressActions(context: context, walletContext: $0, address: address) } ?? .single((nil, nil))
        }
        ChatHistoryUIHooks.wallet = chat
    }
}
