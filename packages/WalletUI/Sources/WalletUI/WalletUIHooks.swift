import LoomTelegramAPI
import SwiftSignalKit
import PasscodeCore
import Postbox
import TelegramContext
import WalletContext

@available(macOS 10.15, *)
public struct WalletUIHooks {
    public typealias Submit = (WalletContext, WalletContext.PreparedTransfer, PeerId?, PasscodeSession?) -> Signal<LoomTransferEvent, WalletContext.WalletError>
    let submit: Submit
    let walletContext: (any AccountContextProtocol) -> WalletContext?
    let makeEnvironment: (any AccountContextProtocol) -> any WalletUIEnvironment

    let syncPasscodeCredential: (String, String) -> Void
    let authenticateBiometrics: (String, PasscodeSession.Lifetime, String, @escaping (PasscodeSession?) -> Void) -> Void

    public init(
        submit: @escaping Submit,
        walletContext: @escaping (any AccountContextProtocol) -> WalletContext?,
        makeEnvironment: @escaping (any AccountContextProtocol) -> any WalletUIEnvironment,
        syncPasscodeCredential: @escaping (String, String) -> Void,
        authenticateBiometrics: @escaping (String, PasscodeSession.Lifetime, String, @escaping (PasscodeSession?) -> Void) -> Void = { _, _, _, completion in completion(nil) }
    ) {
        self.submit = submit
        self.walletContext = walletContext
        self.makeEnvironment = makeEnvironment
        self.syncPasscodeCredential = syncPasscodeCredential
        self.authenticateBiometrics = authenticateBiometrics
    }

    private(set) static var shared: WalletUIHooks?

    public static func install(_ hooks: WalletUIHooks) {
        shared = hooks
    }
}
