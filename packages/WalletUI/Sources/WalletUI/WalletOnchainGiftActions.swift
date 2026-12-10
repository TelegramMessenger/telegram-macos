import ModalAlerts
import Cocoa
import CurrencyFormat
import InputDataUI
import Localization
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import WalletContext

private func onchainGiftSaleErrorText(_ error: StarGiftOnchainSaleError) -> String {
    switch error {
    case .saleDisabled: return L.walletUI.integrationListingsUnavailable
    case .notForSale: return L.walletUI.integrationNotForSale
    case .priceChanged: return L.walletUI.integrationPriceChanged
    case .priceInvalid: return L.walletUI.integrationPriceInvalid
    case .notMinted: return L.walletUI.integrationNotMinted
    case .saleActive: return L.walletUI.integrationSaleActive
    case .saleInactive: return L.walletUI.integrationSaleInactive
    case .notOwner: return L.walletUI.integrationNotOwner
    case .itemNotFound: return L.walletUI.integrationGiftNotFound
    case .selfPurchase: return L.walletUI.integrationSelfPurchase
    case .walletUnavailable: return L.walletUI.integrationOpenWalletToContinue
    case .walletCreating: return L.walletUI.integrationWalletCreating
    case .transactionCreationFailed: return L.walletUI.integrationTransactionCreationFailed
    case .disallowedStarGift: return L.gift.sendDisallowError
    case .paidMessageRequired: return L.walletUI.integrationPaidMessageRequired
    case let .serverProvided(text): return text
    case .generic: return L.unscoped.unknownError
    }
}

@available(macOS 10.15, *)
private enum OnchainGiftWalletError: Error {
    case sale(StarGiftOnchainSaleError)
    case wallet(WalletContext.WalletError)
}

@available(macOS 10.15, *)
public func canManageOnchainGift(peerId: PeerId, gift: StarGift.UniqueGift, walletAddress: String?) -> Bool {
    if gift.isMySale || (gift.usesOnchainSale && gift.owner?.peerId == peerId) {
        return true
    }
    guard !gift.flags.contains(.isFixedSale), case let .address(owner) = gift.owner, let walletAddress else { return false }
    return WalletContext.isSelfTransfer(recipient: owner, walletAddress: walletAddress)
}

private extension StarGiftOnchainSaleAction {
    var isBuy: Bool {
        switch self {
        case .buy, .buyStarsListing:
            return true
        case .list, .changePrice, .cancel:
            return false
        }
    }
}

@available(macOS 10.15, *)
public func performOnchainGiftWalletAction(
    context: any AccountContextProtocol,
    window: Window,
    gift: StarGift.UniqueGift,
    action: StarGiftOnchainSaleAction,
    hooks: WalletOnchainGiftHooks,
    submitted: @escaping (@escaping () -> Void) -> Void,
    failed: @escaping (StarGiftOnchainSaleError) -> Void
) {
    let showSaleError: (StarGiftOnchainSaleError) -> Void = { error in
        failed(error)
        alert(for: window, info: onchainGiftSaleErrorText(error))
    }
    guard gift.usesOnchainSale else {
        showSaleError(.saleInactive)
        return
    }
    guard let walletHooks = WalletUIHooks.shared, let wallet = walletHooks.walletContext(context), WalletConfiguration.with(appConfiguration: context.appConfiguration).isAvailable else {
        showSaleError(.walletUnavailable)
        return
    }
    if case .creating = wallet.stateValue.phase {
        showSaleError(.walletCreating)
        return
    }
    guard case let .wallet(info) = wallet.stateValue.phase else {
        showSaleError(.walletUnavailable)
        return
    }

    if case .changePrice = action, !gift.canChangeOnchainSalePrice {
        showSaleError(.saleInactive)
        return
    }
    let ownsGift = canManageOnchainGift(peerId: context.peerId, gift: gift, walletAddress: info.address)
    if action.isBuy {
        guard !ownsGift else { showSaleError(.selfPurchase); return }
    } else {
        guard ownsGift else { showSaleError(.notOwner); return }
    }
    guard let operation = GiftOfferOperation(account: context.account.id.int64, scope: "sale:\(gift.slug)", timestamp: context.timestamp) else {
        showModalText(for: window, text: L.walletUI.integrationListingTransactionInProgress)
        return
    }
    let environment = walletHooks.makeEnvironment(context)
    walletEnsureSigningAccess(context: context, environment: environment, walletContext: wallet, window: window, next: {
        let preparation = context.engine.payments.requestStarGiftOnchainSalePayload(slug: gift.slug, action: action)
        |> mapError { OnchainGiftWalletError.sale($0) }
        |> mapToSignal { payload -> Signal<(WalletContext.PreparedTransfer, StarGiftOnchainSalePayload), OnchainGiftWalletError> in
            if !gift.isMySale, gift.isListedOnchain, case let .fixedSale(sale) = payload, case let .address(owner) = gift.owner,
               !WalletContext.isSelfTransfer(recipient: owner, walletAddress: info.address),
               !WalletContext.isSelfTransfer(recipient: sale.saleAddress, walletAddress: owner) {
                return .fail(.sale(.saleInactive))
            }
            let prepare: Signal<WalletContext.PreparedTransfer, WalletContext.WalletError>
            switch payload {
            case let .telemint(sale):
                prepare = wallet.prepareStarGiftOnchainSaleTransfer(sale, walletAddress: info.address)
            case let .fixedSale(sale):
                prepare = wallet.prepareGiftOnchainFixedSaleTransfer(sale)
            }
            return prepare
            |> map { ($0, payload) }
            |> mapError { OnchainGiftWalletError.wallet($0) }
        }
        |> deliverOnMainQueue

        _ = showModalProgress(signal: preparation, for: window, timeout: 0).startStandalone(next: { prepared, payload in
            let saleAddress: String?
            let gaslessAvailable: Bool
            switch payload {
            case let .telemint(sale):
                saleAddress = nil
                gaslessAvailable = sale.gaslessAvailable
            case let .fixedSale(sale):
                saleAddress = sale.saleAddress
                gaslessAvailable = sale.gaslessMessages != nil
            }
            var confirmed = false
            let approve = {
                guard !confirmed else { return }
                confirmed = true
                operation.hold(until: prepared.expiresAt)
                submitWalletTransferDetached(context: context, environment: environment, walletContext: wallet, prepared: prepared, window: window, recipientName: nil, showTransferSuccess: false, submitted: {
                    submitted {
                        wallet.refreshCollectibles()
                        operation.finish()
                    }
                }, failed: {
                    operation.finish()
                    _ = wallet.discardPreparedTransfer(prepared).startStandalone()
                })
            }
            let dismiss = {
                if !confirmed {
                    _ = wallet.discardPreparedTransfer(prepared).startStandalone()
                }
            }

            presentOnchainGiftConfirmation(
                context: context, window: window, gift: gift, action: action,
                prepared: prepared, saleAddress: saleAddress, gaslessAvailable: gaslessAvailable,
                hooks: hooks, approved: approve, dismissed: dismiss
            )
        }, error: { error in
            switch error {
            case let .sale(error):
                if case .cancel = action, error == .saleInactive || error == .notForSale {
                    let lookup = context.engine.payments.getUniqueStarGift(slug: gift.slug)
                    |> map { gift -> StarGift.UniqueGift? in gift }
                    |> `catch` { _ in Signal<StarGift.UniqueGift?, NoError>.single(nil) }
                    |> deliverOnMainQueue
                    _ = lookup.startStandalone(next: { updated in
                        guard let updated, updated.id == gift.id, updated.slug == gift.slug,
                              !updated.isListedOnchain, !updated.isMySale, wallet.stateValue.walletAddress == info.address,
                              updated.owner?.peerId == context.peerId || canManageOnchainGift(peerId: context.peerId, gift: updated, walletAddress: info.address) else {
                            operation.finish()
                            showSaleError(error)
                            return
                        }
                        submitted {
                            wallet.refreshCollectibles()
                            operation.finish()
                        }
                    })
                } else {
                    showSaleError(error)
                }
            case .wallet(.authorizationCancelled):
                break
            case .wallet(.unavailable):
                showSaleError(.walletUnavailable)
            case let .wallet(.insufficientBalance(required)):
                if action.isBuy {
                    depositForOnchainGiftOffer(context: context, window: window, required: required, hooks: hooks, retry: {
                        performOnchainGiftWalletAction(context: context, window: window, gift: gift, action: action, hooks: hooks, submitted: submitted, failed: failed)
                    })
                } else {
                    showGiftOfferWalletError(.insufficientBalance(required: required), window: window, hooks: hooks)
                }
            case .wallet:
                alert(for: window, header: L.wallet.sendControllerTransferFailedTitle, info: L.wallet.sendControllerTransferFailedDetailedInfo)
            }
        })
    })
}

@available(macOS 10.15, *)
public func depositForOnchainGiftOffer(context: any AccountContextProtocol, window: Window, required: Int64, hooks: WalletOnchainGiftHooks, retry: (() -> Void)? = nil) {
    fundOnchainGiftPurchase(context: context, window: window, required: required, hooks: hooks, retry: retry)
}

private func availableGramEarnings(context: any AccountContextProtocol) -> Signal<Int64?, NoError> {
    let revenue = context.engine.payments.peerStarsRevenueContext(peerId: context.peerId, ton: true)
    return revenue.state
    |> filter { $0.stats != nil }
    |> map { state -> Int64? in
        withExtendedLifetime(revenue) {
            guard let balances = state.stats?.balances, balances.withdrawEnabled else { return nil }
            return balances.availableBalance.amount.value
        }
    }
    |> take(1)
    |> timeout(4, queue: .mainQueue(), alternate: .single(nil))
    |> deliverOnMainQueue
}

@available(macOS 10.15, *)
private func fundOnchainGiftPurchase(context: any AccountContextProtocol, window: Window, required: Int64, hooks: WalletOnchainGiftHooks, retry: (() -> Void)?,
                                    form: WalletGiftOfferFundingForm? = nil) {
    guard form?.isCurrent() != false else {
        form?.finishPreparation()
        return
    }
    guard let walletHooks = WalletUIHooks.shared, let wallet = walletHooks.walletContext(context), let address = wallet.stateValue.walletAddress else {
        form?.finishPreparation()
        form?.reopen()
        showWalletForGift(context: context, window: window)
        return
    }
    let deposit = {
        form?.close()
        if let controller = WalletReceiveController(context: context, environment: walletHooks.makeEnvironment(context),
                                                             walletContext: wallet, address: address, closed: form?.reopen) {
            showModal(with: controller, for: window)
        }
    }
    guard required > 0, let balance = wallet.stateValue.balance.currentValue, required > balance else {
        deposit()
        return
    }

    let earnings = availableGramEarnings(context: context)
    let funding = form == nil ? showModalProgress(signal: earnings, for: window) : earnings
    _ = funding.startStandalone(next: { earnings in
        guard form?.isCurrent() != false, wallet.stateValue.walletAddress == address,
              let latestBalance = wallet.stateValue.balance.currentValue else {
            form?.finishPreparation()
            return
        }
        if latestBalance >= required, let retry {
            retry()
            return
        }
        guard let amount = earnings, required > latestBalance, amount >= required - max(0, latestBalance) else {
            deposit()
            return
        }
        let title = L.walletUI.integrationUseGramEarnings
        let price = L.tonAmountFormat.gram(formatTonAmountText(amount, maxDecimalPositions: nil))
        let summary = L.walletUI.integrationMoveGramEarnings(price)
        let data = ModalAlertData(title: title, info: summary, ok: L.wallet.transactionControllerProceed,
                                  mode: .confirm(text: L.modal.cancel, isThird: false), showCloseButton: true)
        var proceeded = false
        form?.close()
        showModalAlert(for: window, data: data, completion: { _ in
            proceeded = true
            var withdrawalPending = false
            var passwordClosed = false
            guard let password = InputPasswordController(context: context, title: title,
                desc: L.walletUI.integrationMoveEarningsPassword(price),
                checker: { password in
                    Signal { subscriber in
                        guard wallet.stateValue.walletAddress == address,
                              let operation = GiftOfferOperation(account: context.account.id.int64, scope: "earnings-withdrawal", timestamp: context.timestamp) else {
                            subscriber.putError(.generic)
                            return EmptyDisposable
                        }
                        withdrawalPending = true
                        let request = context.engine.payments.withdrawTonRevenueToWallet(password: password, amount: amount)
                        |> timeout(60, queue: .mainQueue(), alternate: .fail(.outcomeUnknown))
                        |> deliverOnMainQueue
                        _ = request.startStandalone(error: { error in
                            withExtendedLifetime(operation) {
                                if error == .outcomeUnknown {
                                    operation.hold(until: Int32(clamping: Int64(context.timestamp) + 60))
                                    subscriber.putCompletion()
                                    form?.reopen()
                                    showModalText(for: window, text: L.walletUI.integrationCheckWithdrawalStatus, title: L.walletUI.integrationWithdrawalStatusUnknown, forceDark: true)
                                } else {
                                    withdrawalPending = false
                                    if passwordClosed {
                                        form?.reopen()
                                    }
                                    subscriber.putError(hooks.withdrawalPasswordError(error))
                                }
                            }
                        }, completed: {
                            operation.hold(until: Int32(clamping: Int64(context.timestamp) + 60))
                            subscriber.putCompletion()
                            let refresh = wallet.refreshBalance()
                            let confirmed = wallet.state
                            |> filter { $0.walletAddress == address && ($0.balance.currentValue ?? 0) >= required }
                            |> map { _ in true }
                            |> take(1)
                            |> timeout(30, queue: .mainQueue(), alternate: .single(false))
                            _ = confirmed.startStandalone(next: { funded in
                                refresh.dispose()
                                if funded, let retry {
                                    retry()
                                } else {
                                    let title = funded ? L.walletUI.integrationWalletBalanceUpdated : L.walletUI.integrationWithdrawalSubmitted
                                    let text = funded ? L.walletUI.integrationEarningsInWallet : L.walletUI.integrationAwaitWalletFunds
                                    form?.reopen()
                                    showModalText(for: window, text: text, title: title, forceDark: true)
                                }
                            })
                        })
                        return EmptyDisposable
                    }
                }) else {
                form?.reopen()
                return
            }
            password.screen.onDeinit = {
                passwordClosed = true
                if !withdrawalPending {
                    form?.reopen()
                }
            }
            showModal(with: password, for: window)
        }, onDeinit: {
            if !proceeded {
                form?.reopen()
            }
        })
    })
}

@available(macOS 10.15, *)
public func canMakeStarGiftOnchainOffer(context: any AccountContextProtocol, gift: StarGift.UniqueGift, hooks: WalletOnchainGiftHooks) -> Bool {
    guard !hooks.restrictsCollectibleTrading(),
          let wallet = WalletUIHooks.shared?.walletContext(context), WalletConfiguration.with(appConfiguration: context.appConfiguration).isAvailable,
          gift.giftAddress != nil, !gift.slug.isEmpty, gift.hostPeerId != context.peerId,
          !gift.flags.contains(.isBurned), !gift.isMySale, !gift.isListedOnchain, gift.resellAmounts?.isEmpty != false,
          case let .address(owner) = gift.owner else {
        return false
    }
    let walletAddress: String?
    if case let .wallet(info) = wallet.stateValue.phase {
        walletAddress = info.address
    } else {
        walletAddress = nil
    }
    return !WalletContext.isSelfTransfer(recipient: owner, walletAddress: walletAddress)
}

@available(macOS 10.15, *)
public func sendStarGiftOnchainOffer(context: any AccountContextProtocol, window: Window, gift: StarGift.UniqueGift, amount grossAmount: Int64, duration: Int32, fundingForm: WalletGiftOfferFundingForm?, hooks: WalletOnchainGiftHooks, checkEarnings: Bool = true) {
    guard fundingForm?.isCurrent() != false else {
        fundingForm?.finishPreparation()
        return
    }
    guard canMakeStarGiftOnchainOffer(context: context, gift: gift, hooks: hooks) else {
        fundingForm?.finishPreparation()
        fundingForm?.reopen()
        alert(for: window, info: L.walletUI.integrationGiftOfferIneligible)
        return
    }
    if let fundingForm, checkEarnings, let wallet = WalletUIHooks.shared?.walletContext(context),
       let balance = wallet.stateValue.balance.currentValue, grossAmount > balance {
        let address = wallet.stateValue.walletAddress
        _ = availableGramEarnings(context: context).startStandalone(next: { earnings in
            guard fundingForm.isCurrent(), wallet.stateValue.walletAddress == address,
                  let latestBalance = wallet.stateValue.balance.currentValue else {
                fundingForm.finishPreparation()
                return
            }
            guard latestBalance >= grossAmount || (earnings ?? 0) >= grossAmount - max(0, latestBalance) else {
                fundOnchainGiftPurchase(context: context, window: window, required: 0, hooks: hooks, retry: nil, form: fundingForm)
                return
            }
            sendStarGiftOnchainOffer(context: context, window: window, gift: gift, amount: grossAmount, duration: duration,
                                     fundingForm: fundingForm, hooks: hooks, checkEarnings: false)
        })
        return
    }
    let intent = GiftOfferIntent(account: context.account.id.int64, slug: gift.slug, amount: grossAmount, duration: duration)
    func requestOffer(retryExpired: Bool) -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> {
        return context.engine.payments.sendStarGiftOnchainOffer(slug: gift.slug, amount: grossAmount, duration: duration, randomId: intent.randomId)
        |> deliverOnMainQueue
        |> `catch` { error -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError> in
            if error.description.contains("INTENT_EXPIRED") {
                intent.forget()
                if retryExpired, fundingForm?.isCurrent() != false {
                    return requestOffer(retryExpired: false)
                }
            }
            return .fail(error)
        }
    }
    performGiftOfferTransfer(context: context, window: window, hooks: hooks, scope: "gift:\(gift.slug)", gift: gift, amount: grossAmount, decision: nil, fundingForm: fundingForm, forgetIntent: intent.forget, retry: {
        sendStarGiftOnchainOffer(context: context, window: window, gift: gift, amount: grossAmount, duration: duration,
                                 fundingForm: fundingForm, hooks: hooks, checkEarnings: false)
    }, request: {
        requestOffer(retryExpired: true)
    })
}

@available(macOS 10.15, *)
public func resolveStarGiftOnchainOffer(context: any AccountContextProtocol, messageId: MessageId, decision: WalletGiftOfferDecision, hooks: WalletOnchainGiftHooks) {
    let window = context.window
    if case .accept = decision, hooks.restrictsCollectibleTrading() {
        alert(for: window, info: L.walletUI.integrationOfferUnavailable)
        return
    }
    let loadCard = context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
    |> map { $0.flatMap { hooks.offerCard($0._asMessage()) } }
    |> deliverOnMainQueue
    _ = loadCard.startStandalone(next: { card in
        guard let card, card.allows(decision, context.timestamp), let gift = card.offer.gift.unique else {
            alert(for: window, info: L.walletUI.integrationOfferUnavailable)
            return
        }
        let scope = "card:\(card.messageId.id)"
        let isStillAvailable = loadCard |> map { current in
            return current?.offer.offerId == card.offer.offerId && current?.allows(decision, context.timestamp) == true
        }
        switch decision {
        case .accept:
            performGiftOfferTransfer(context: context, window: window, hooks: hooks, scope: scope, gift: gift, amount: card.offer.amount, decision: .accept,
                                     feeBasisPoints: card.offer.feeBps, offerId: card.offer.offerId, messageId: card.messageId,
                                     isStillAvailable: isStillAvailable, request: {
                return context.engine.payments.acceptStarGiftOnchainOffer(offerMessageId: card.messageId.id)
            })
        case .cancel:
            performGiftOfferTransfer(context: context, window: window, hooks: hooks, scope: scope, gift: gift, amount: card.offer.amount, decision: .cancel, offerId: card.offer.offerId, messageId: card.messageId, isStillAvailable: isStillAvailable, request: {
                return context.engine.payments.cancelStarGiftOnchainOffer(offerMessageId: card.messageId.id)
            })
        case .decline:
            guard let operation = GiftOfferOperation(account: context.account.id.int64, scope: scope, timestamp: context.timestamp) else {
                showGiftOfferInProgress(window)
                return
            }
            verifyAlert(for: window, information: L.chat.serviceOfferRejectConfirm, ok: L.chat.serviceOfferReject, successHandler: { _ in
                _ = isStillAvailable.startStandalone(next: { available in
                    guard available else {
                        alert(for: window, info: L.walletUI.integrationOfferUnavailable)
                        return
                    }
                    let request = context.engine.payments.declineStarGiftOnchainOffer(offerMessageId: card.messageId.id)
                    _ = (request |> deliverOnMainQueue).startStandalone(error: { error in
                        withExtendedLifetime(operation) {
                            showGiftOfferRequestError(error, context: context, window: window, hooks: hooks)
                        }
                    }, completed: {
                        operation.hold(until: Int32(clamping: Int64(context.timestamp) + 60))
                        _ = context.engine.payments.markStarGiftOnchainOfferLocally(messageId: card.messageId, offerId: card.offer.offerId, flags: .declined).startStandalone()
                        showModalText(for: window, text: L.walletUI.integrationAwaitOnchainConfirmation, title: L.walletUI.integrationDeclineRequested, forceDark: true)
                    })
                })
            })
        }
    })
}

private func showGiftOfferInProgress(_ window: Window) {
    showModalText(for: window, text: L.walletUI.integrationCheckServiceChat, title: L.walletUI.integrationOfferActionInProgress, forceDark: true)
}

@available(macOS 10.15, *)
private func showGiftOfferRequestError(_ error: TonApiRequestError, context: any AccountContextProtocol, window: Window, hooks: WalletOnchainGiftHooks) {
    if let text = hooks.offerRequestErrorMessage(error) {
        alert(for: window, info: text)
    } else {
        verifyAlert(for: window, information: L.walletUI.integrationSetUpWalletForOffer, ok: L.walletUI.integrationOpenWallet, successHandler: { _ in
            showWalletForGift(context: context, window: window)
        })
    }
}

@available(macOS 10.15, *)
private enum GiftOfferPreparationError: Error {
    case request(TonApiRequestError)
    case staleOffer
    case wallet(WalletContext.WalletError)
}

@available(macOS 10.15, *)
private func performGiftOfferTransfer(
    context: any AccountContextProtocol,
    window: Window,
    hooks: WalletOnchainGiftHooks,
    scope: String,
    gift: StarGift.UniqueGift,
    amount: Int64,
    decision: WalletGiftOfferDecision?,
    feeBasisPoints: Int32? = nil,
    offerId: Int64? = nil,
    messageId: MessageId? = nil,
    isStillAvailable: Signal<Bool, NoError> = .single(true),
    fundingForm: WalletGiftOfferFundingForm? = nil,
    forgetIntent: (() -> Void)? = nil,
    retry: (() -> Void)? = nil,
    request: @escaping () -> Signal<StarGiftOnchainOfferTransaction, TonApiRequestError>
) {
    guard let walletHooks = WalletUIHooks.shared, let wallet = walletHooks.walletContext(context), WalletConfiguration.with(appConfiguration: context.appConfiguration).isAvailable else {
        fundingForm?.finishPreparation()
        alert(for: window, info: L.walletUI.integrationWalletUnavailable)
        return
    }
    guard case let .wallet(info) = wallet.stateValue.phase else {
        fundingForm?.finishPreparation()
        verifyAlert(for: window, information: L.walletUI.integrationSetUpWalletForOffer, ok: L.walletUI.integrationOpenWallet, successHandler: { _ in
            showWalletForGift(context: context, window: window)
        })
        return
    }

    let environment = walletHooks.makeEnvironment(context)
    walletEnsureSigningAccess(context: context, environment: environment, walletContext: wallet, window: window, cancelled: fundingForm?.finishPreparation, next: {
        guard fundingForm?.isCurrent() != false else {
            fundingForm?.finishPreparation()
            return
        }
        guard let operation = GiftOfferOperation(account: context.account.id.int64, scope: scope, timestamp: context.timestamp) else {
            fundingForm?.finishPreparation()
            showGiftOfferInProgress(window)
            return
        }
        let preparation = isStillAvailable
        |> castError(GiftOfferPreparationError.self)
        |> mapToSignal { available -> Signal<StarGiftOnchainOfferTransaction, GiftOfferPreparationError> in
            guard available else { return .fail(.staleOffer) }
            return request() |> mapError(GiftOfferPreparationError.request)
        }
        |> mapToSignal { transaction -> Signal<(WalletContext.PreparedTransfer, StarGiftOnchainOfferTransaction), GiftOfferPreparationError> in
            guard offerId == nil || offerId == transaction.offerId else { return .fail(.staleOffer) }
            return wallet.prepareStarGiftOnchainOfferTransfer(transaction, walletAddress: info.address)
            |> map { ($0, transaction) }
            |> mapError(GiftOfferPreparationError.wallet)
        }
        let result = fundingForm == nil ? showModalProgress(signal: preparation, for: window, timeout: 0) : (preparation |> deliverOnMainQueue)
        _ = result.startStandalone(next: { prepared, transaction in
            guard fundingForm?.isCurrent() != false else {
                fundingForm?.finishPreparation()
                _ = wallet.discardPreparedTransfer(prepared).startStandalone()
                return
            }
            guard prepared.expiresAt > context.timestamp else {
                if transaction.expiresAt <= context.timestamp {
                    forgetIntent?()
                }
                fundingForm?.finishPreparation()
                fundingForm?.reopen()
                _ = wallet.discardPreparedTransfer(prepared).startStandalone()
                showGiftOfferWalletError(.preparedTransferExpired, window: window, hooks: hooks)
                return
            }
            fundingForm?.close()
            presentGiftOfferWalletReview(
                context: context, window: window, gift: gift, amount: amount, decision: decision, feeBasisPoints: feeBasisPoints,
                transaction: transaction, prepared: prepared, hooks: hooks, approved: {
                    _ = isStillAvailable.startStandalone(next: { available in
                        guard available, prepared.expiresAt > context.timestamp else {
                            if transaction.expiresAt <= context.timestamp {
                                forgetIntent?()
                            }
                            fundingForm?.reopen()
                            _ = wallet.discardPreparedTransfer(prepared).startStandalone()
                            alert(for: window, info: L.walletUI.integrationOfferActionExpired)
                            return
                        }
                        operation.hold(until: prepared.expiresAt)
                        let didSend = Atomic(value: false)
                        let submission = wallet.submitTransfer(prepared, stageUpdated: { stage in
                            if stage == .submitted {
                                _ = didSend.swap(true)
                            }
                        })
                        _ = (submission |> deliverOnMainQueue).startStandalone(next: { pending in
                            withExtendedLifetime(operation) {
                                if pending.status == .submissionUnknown {
                                    showModalText(for: window, text: L.walletUI.integrationCheckServiceChat, title: L.walletUI.integrationSubmissionStatusUnknown, forceDark: true)
                                } else if decision == nil {
                                    forgetIntent?()
                                    showModalText(for: window, text: L.walletUI.integrationAwaitOnchainConfirmation, title: L.walletUI.integrationOfferSubmitted, forceDark: true, onPresented: { dismissNotice in
                                        observeFundedGiftOffer(context: context, window: window, offerId: transaction.offerId, hooks: hooks, dismissSubmissionNotice: dismissNotice)
                                    })
                                } else {
                                    if let messageId, let offerId, didSend.with({ $0 }) {
                                        let flags: StarGiftOnchainOffer.Flags = decision == .accept ? .accepting : .cancelling
                                        _ = context.engine.payments.markStarGiftOnchainOfferLocally(messageId: messageId, offerId: offerId, flags: flags).startStandalone()
                                    }
                                    showModalText(for: window, text: L.walletUI.integrationAwaitOnchainConfirmation, title: L.walletUI.integrationSubmittedToWallet, forceDark: true)
                                }
                            }
                        }, error: { error in
                            if !didSend.with({ $0 }) {
                                operation.hold(until: nil)
                                fundingForm?.reopen()
                            }
                            showGiftOfferWalletError(error, window: window, hooks: hooks)
                        })
                    })
                }, dismissed: {
                    fundingForm?.reopen()
                    withExtendedLifetime(operation) {
                        _ = wallet.discardPreparedTransfer(prepared).startStandalone()
                    }
                }
            )
        }, error: { error in
            withExtendedLifetime(operation) {
                guard fundingForm?.isCurrent() != false else {
                    fundingForm?.finishPreparation()
                    return
                }
                if case let .wallet(.insufficientBalance(required)) = error, decision == nil {
                    operation.finish()
                    fundOnchainGiftPurchase(context: context, window: window, required: required, hooks: hooks, retry: retry, form: fundingForm)
                    return
                }
                fundingForm?.finishPreparation()
                fundingForm?.reopen()
                switch error {
                case let .request(error):
                    showGiftOfferRequestError(error, context: context, window: window, hooks: hooks)
                case let .wallet(error):
                    showGiftOfferWalletError(error, window: window, hooks: hooks)
                case .staleOffer:
                    alert(for: window, info: L.walletUI.integrationOfferUnavailable)
                }
            }
        })
    })
}

func giftOfferDeadline(_ timestamp: Int32) -> String {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("MMMMdjm")
    return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
}

private func observeFundedGiftOffer(context: any AccountContextProtocol, window: Window, offerId: Int64, hooks: WalletOnchainGiftHooks, dismissSubmissionNotice: @escaping () -> Void) {
    let funded = context.engine.recentWalletGiftOfferHistory(account: context.account)
    |> map { view in
        view.entries.lazy.compactMap { hooks.offerCard($0.message) }.first {
            $0.offer.offerId == offerId && $0.allows(.cancel, context.timestamp)
        }?.offer
    }
    |> filter { $0 != nil }
    |> take(1)
    |> timeout(60, queue: .mainQueue(), alternate: .single(nil))
    |> deliverOnMainQueue
    _ = funded.startStandalone(next: { [weak window, weak context] offer in
        guard let window, let context, let offer, offer.expiresAt > context.timestamp else { return }
        let amount = formatTonAmountText(offer.amount, maxDecimalPositions: nil)
        dismissSubmissionNotice()
        showModalText(for: window, text: L.walletUI.integrationGramHeldUntil(amount, giftOfferDeadline(offer.expiresAt)), title: L.walletUI.integrationOfferSent, forceDark: true)
    })
}

@available(macOS 10.15, *)
private func showGiftOfferWalletError(_ error: WalletContext.WalletError, window: Window, hooks: WalletOnchainGiftHooks) {
    switch error {
    case .authorizationCancelled:
        break
    case let .insufficientBalance(required):
        alert(for: window, header: L.wallet.sendControllerTransferFailedTitle, info: L.walletUI.integrationRequiredWalletBalance(hooks.giftDisplayPrice(required)))
    case .preparedTransferExpired:
        alert(for: window, info: L.walletUI.integrationOfferActionExpired)
    default:
        alert(for: window, header: L.wallet.sendControllerTransferFailedTitle, info: L.wallet.sendControllerTransferFailedDetailedInfo)
    }
}


private extension TelegramEngine {
    func recentWalletGiftOfferHistory(account: Account) -> Signal<MessageHistoryView, NoError> {
        let telegram = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(777000))
        return account.postbox.aroundMessageHistoryViewForLocation(
            .peer(peerId: telegram, threadId: nil), anchor: .upperBound,
            ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, trackHoles: false, clipHoles: false,
            fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false,
            namespaces: .just([Namespaces.Message.Cloud]), orderStatistics: []
        )
        |> map { view, _, _ in view }
    }
}

@available(macOS 10.15, *)
private func showWalletForGift(context: any AccountContextProtocol, window: Window) {
    guard let hooks = WalletUIHooks.shared else { return }
    showWallet(context: context, environment: hooks.makeEnvironment(context), walletContext: hooks.walletContext(context), for: window)
}
