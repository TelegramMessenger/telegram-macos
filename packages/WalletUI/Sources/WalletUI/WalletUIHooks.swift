import TelegramContext
import WalletContext

@available(macOS 10.15, *)
public struct WalletUIHooks {
    let walletContext: (any AccountContextProtocol) -> WalletContext?
    let makeEnvironment: (any AccountContextProtocol) -> any WalletUIEnvironment

    let syncPasscodeCredential: (String, String) -> Void

    public init(
        walletContext: @escaping (any AccountContextProtocol) -> WalletContext?,
        makeEnvironment: @escaping (any AccountContextProtocol) -> any WalletUIEnvironment,
        syncPasscodeCredential: @escaping (String, String) -> Void
    ) {
        self.walletContext = walletContext
        self.makeEnvironment = makeEnvironment
        self.syncPasscodeCredential = syncPasscodeCredential
    }

    private(set) static var shared: WalletUIHooks?

    public static func install(_ hooks: WalletUIHooks) {
        shared = hooks
    }
}
