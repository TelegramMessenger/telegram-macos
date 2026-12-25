import ChatModeTypes
import SwiftSignalKit
import TelegramContext
import TelegramUtils
import InputDataUI
import Foundation; import LoomCore; import LoomUI; import PlatformServices
import Postbox
import TelegramCore
import WalletContext

@available(macOS 10.15, *)
enum WalletRecipientMode: Equatable {
    case transfer
    case collectible(WalletContext.Collectible)

    func giftForMove(restrictsTrading: Bool) -> (collectible: WalletContext.Collectible, slug: String)? {
        guard !restrictsTrading, case let .collectible(collectible) = self,
              collectible.kind == .gift, let slug = collectible.giftSlug else { return nil }
        return (collectible, slug)
    }
}

@available(macOS 10.15, *)
public func walletMoveCollectibleToGifts(context: any AccountContextProtocol, walletContext: WalletContext, collectible: WalletContext.Collectible?, slug: String, name: String, window: PlatformWindow, deposited: (() -> Void)? = nil) {
    let deposit = WalletGiftDeposit(wallet: walletContext, collectible: collectible, slug: slug, name: name) { prepared in
        submitWalletTransferDetached(context: context, walletContext: walletContext, prepared: prepared, window: window, recipientName: nil, submitted: {
            if let deposited { return deposited() }
            LoomModals.closeAll(in: window)
            showGiftNotice("movedToGifts", context: context, for: window) {
                _ = pendingToast(context.engine.payments.getUniqueStarGift(slug: slug), for: window).start(next: { gift in
                    guard let owner = context.myPeer else { return }
                    openWalletGift(.previewWear(.init(owner), gift), gift, context: context)
                })
            }
        })
    }
    if LoomScreens.present("wallet.giftDepositConfirmation", context: context, native: ["deposit": deposit], style: .alert, window: window) == nil {
        showWalletNotice("unknownError", context: context, for: window)
    }
}

@available(macOS 10.15, *)
extension WalletContext.CollectiblesState {
    func craftGift(slug: String, after generation: UInt64) -> WalletContext.Collectible? {
        guard self.generation != generation, !isRefreshing, error == nil else { return nil }
        return items.first { $0.kind == .gift && $0.giftSlug == slug }
    }
}

@available(macOS 10.15, *)
public func buyCraftGift(context: any AccountContextProtocol, window: PlatformWindow, gift: StarGift.UniqueGift, hooks: WalletOnchainGiftHooks, ready: @escaping (StarGift.UniqueGift) -> Void) {
    guard let price = gift.resellAmounts?.first(where: { $0.currency == .ton })?.amount.value, price > 0, let ui = WalletUIHooks.shared, let wallet = ui.walletContext(context), let address = wallet.stateValue.walletAddress else {
        return showGiftNotice("transferFailed", context: context, for: window)
    }
    let (required, overflow) = price.addingReportingOverflow(100_000_000)
    guard !overflow else { return showGiftNotice("transferFailed", context: context, for: window) }
    if (wallet.stateValue.balance.currentValue ?? 0) < required {
        return depositForOnchainGiftOffer(context: context, window: window, required: required, hooks: hooks) {
            guard wallet.stateValue.walletAddress == address else { return }
            buyCraftGift(context: context, window: window, gift: gift, hooks: hooks, ready: ready)
        }
    }
    let action = StarGiftOnchainSaleAction.buy(expectedAmount: price, peerId: nil, hideName: true, text: nil, entities: nil)
    performOnchainGiftWalletAction(context: context, window: window, gift: gift, action: action, hooks: hooks, submitted: { release in
        let generation = wallet.stateValue.collectibles.generation
        wallet.pollCollectibles(untilGiftSlug: gift.slug)
        let arrival = wallet.state
        |> map { $0.collectibles.craftGift(slug: gift.slug, after: generation) }
        |> filter { $0 != nil }
        |> take(1)
        |> timeout(600, queue: .mainQueue(), alternate: .single(nil))
        _ = pendingToast(arrival, for: window, cancellable: false).startStandalone(next: { collectible in
            release()
            guard let collectible, wallet.stateValue.walletAddress == address else { return showGiftNotice("transferFailed", context: context, for: window) }
            moveCraftGift(context: context, wallet: wallet, collectible: collectible, gift: gift, window: window, ready: ready)
        })
    }, failed: { _ in })
}

@available(macOS 10.15, *)
func moveCraftGift(context: any AccountContextProtocol, wallet: WalletContext, collectible: WalletContext.Collectible, gift: StarGift.UniqueGift, window: PlatformWindow, ready: @escaping (StarGift.UniqueGift) -> Void) {
    walletMoveCollectibleToGifts(context: context, walletContext: wallet, collectible: collectible, slug: gift.slug, name: gift.title, window: window, deposited: {
        let lookup = context.engine.payments.getUniqueStarGift(slug: gift.slug)
        |> map(Optional.init)
        |> `catch` { _ in Signal<StarGift.UniqueGift?, NoError>.single(nil) }
        let owned = ((lookup |> then(Signal<StarGift.UniqueGift?, NoError>.complete() |> delay(3, queue: .mainQueue()))) |> restart)
        |> filter { $0?.id == gift.id && $0?.slug == gift.slug && $0?.owner?.peerId == context.peerId }
        |> take(1)
        |> timeout(600, queue: .mainQueue(), alternate: .single(nil))
        _ = pendingToast(owned, for: window).startStandalone(next: { updated in
            guard let updated else { return showGiftNotice("transferFailed", context: context, for: window) }
            ready(updated.withCraftChancePermille(updated.craftChancePermille ?? gift.craftChancePermille))
        })
    })
}
