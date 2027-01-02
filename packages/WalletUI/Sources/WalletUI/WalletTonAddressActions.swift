import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import WalletContext
import InputDataUI

@available(macOS 10.15, *)
public func walletTonAddressActions(context: any AccountContextProtocol, walletContext: WalletContext, address: String) -> Signal<(owner: EnginePeer?, send: (() -> Void)?)?, NoError> {
    guard WalletContext.transferAddress(from: address) != nil else {
        return .single(nil)
    }
    return context.engine.walletAddressOwner(address)
    |> timeout(2.0, queue: .mainQueue(), alternate: .single((nil, nil)))
    |> map { peer, publicKey in
        let owner: EnginePeer?
        if case .user? = peer {
            owner = peer
        } else {
            owner = nil
        }
        return (owner: owner, send: {
            let window = context.window
            switch walletContext.stateValue.phase {
            case .empty, .creating, .failed:
                showWallet(context: context, walletContext: walletContext, for: window)
            case .restoring, .wallet:
                var native: [String: Any] = ["wallet": walletContext]
                if let owner {
                    native["peer"] = owner
                    native["publicKey"] = publicKey
                    native["completed"] = walletOpenRecipientChat(context: context, window: window, peerId: owner.id)
                }
                LoomScreens.present(owner == nil ? WalletLoomScreens.transferScreen(address) : "wallet.send", context: context, state: ["initialAddress": .string(address)], native: native, window: window)
            }
        })
    }
}
