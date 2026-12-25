import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import WalletContext
import InputDataUI

public struct WalletTonAddressActions {
    public let owner: EnginePeer?
    public let send: () -> Void
    public let openExplorer: () -> Void
}

@available(macOS 10.15, *)
public func walletTonAddressActions(context: any AccountContextProtocol, walletContext: WalletContext, address: String) -> Signal<WalletTonAddressActions?, NoError> {
    guard WalletContext.transferAddress(from: address) != nil else {
        return .single(nil)
    }
    return walletAddressOwner(context: context, address: address)
    |> timeout(2.0, queue: .mainQueue(), alternate: .single(nil))
    |> map { owner in
        return WalletTonAddressActions(owner: owner?.peer, send: {
            let window = context.window
            switch walletContext.stateValue.phase {
            case .empty, .creating, .failed:
                showWallet(context: context, walletContext: walletContext, for: window)
            case .restoring, .wallet:
                var native: [String: Any] = ["wallet": walletContext]
                if let owner {
                    native["peer"] = owner.peer._asPeer()
                    native["publicKey"] = owner.publicKey
                    native["completed"] = walletOpenRecipientChat(context: context, window: window, peerId: owner.peer.id)
                }
                LoomScreens.present(owner == nil ? WalletLoomScreens.transferScreen(address) : "wallet.send", context: context, state: ["initialAddress": .string(address)], native: native, window: window)
            }
        }, openExplorer: {
            let explorerUrl = WalletConfiguration.with(appConfiguration: context.appConfiguration).explorerUrl
            let baseUrl = explorerUrl.hasSuffix("/") ? explorerUrl : explorerUrl + "/"
            guard let encodedAddress = address.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) else {
                return
            }
            LinkHooks.shared.openExternalLink(baseUrl + encodedAddress, false)
        })
    }
}
