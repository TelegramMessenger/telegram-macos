import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramContext
import WalletContext

struct WalletAddressOwner: Equatable {
    let peer: EnginePeer
    let publicKey: Data?
}

@available(macOS 10.15, *)
func walletAddressOwner(context: any AccountContextProtocol, address: String) -> Signal<WalletAddressOwner?, NoError> {
    guard let normalizedAddress = WalletContext.transferAddress(from: address) else {
        return .single(nil)
    }
    return context.engine.wallet.getUserAddresses(addresses: [address], force: false)
    |> `catch` { _ in Signal<[WalletUserAddress], NoError>.single([]) }
    |> mapToSignal { entries -> Signal<WalletAddressOwner?, NoError> in
        guard let entry = entries.first(where: { WalletContext.transferAddress(from: $0.address) == normalizedAddress }), let userId = entry.userId as EnginePeer.Id? else {
            return .single(nil)
        }
        return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: userId))
        |> map { peer -> WalletAddressOwner? in
            guard let peer, case .user = peer else {
                return nil
            }
            return WalletAddressOwner(peer: peer, publicKey: entry.publicKey.isEmpty ? nil : entry.publicKey)
        }
    }
}
