import InputDataUI
import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import WalletContext

public final class WalletGiftDeposit: LoomScreenLibrary {
    let slug: String, fee: Signal<Int64?, NoError>, pending = MetaDisposable()
    let prepare: (StarGiftDepositPayload) -> Signal<(Bool, Value), NoError>
    private let confirm: () -> Void

    @available(macOS 10.15, *)
    init(wallet: WalletContext, collectible: WalletContext.Collectible?, slug: String, name: String, confirmed: @escaping (WalletContext.PreparedTransfer) -> Void) {
        func item() -> WalletContext.Collectible? {
            collectible ?? wallet.stateValue.collectibles.items.first { $0.giftSlug == slug }
        }
        self.slug = slug
        fee = item().map { gift in
            wallet.estimateTransferFee(address: gift.address, comment: .none)
            |> map { Optional($0.fee) }
            |> `catch` { _ in .single(nil) }
        } ?? .single(nil)
        var prepared: WalletContext.PreparedTransfer?
        confirm = {
            if let transfer = prepared {
                prepared = nil
                confirmed(transfer)
            }
        }
        prepare = { payload in
            let gift = item() ?? WalletContext.Collectible(address: payload.nftAddress, name: name, kind: .gift, giftSlug: slug)
            return wallet.prepareCollectibleDeposit(collectible: gift, address: payload.nftAddress, payload: payload.payload, amount: payload.amount)
            |> deliverOnMainQueue
            |> map { transfer -> (Bool, Value) in
                prepared = transfer
                return (true, .null)
            }
            |> `catch` { error -> Signal<(Bool, Value), NoError> in
                prepared = nil
                if error == .authorizationCancelled { return .single((false, .null)) }
                var failure = walletErrorFields(error)
                failure["kind"] = "transfer"
                return .single((false, .record(LoomRecord(failure))))
            }
        }
    }

    deinit { pending.dispose() }

    public func finish(_ result: Value) { if result == .bool(true) { confirm() } }
}
