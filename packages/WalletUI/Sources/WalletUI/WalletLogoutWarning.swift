import SwiftSignalKit
import TelegramCore
import WalletContext

@available(macOS 10.15, *)
public func walletLogoutWarningBalance(walletContext: WalletContext?, appConfiguration: AppConfiguration) -> Signal<Int64?, NoError> {
    guard WalletConfiguration.with(appConfiguration: appConfiguration).isAvailable, let walletContext else {
        return .single(nil)
    }
    return walletContext.logoutWarningBalance()
}
