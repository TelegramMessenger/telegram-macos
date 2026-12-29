import ChatCore
import InputDataUI
import SceneEffects
import TelegramContext
import Foundation
import CurrencyFormat
import LoomCore
import LoomTelegramAPI
import LoomUI
import PasscodeCore
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils
import WalletContext
import WalletRules

@available(macOS 10.15, *)
extension LoomAppDataAccountBackend {
    static func walletQuota(_ quota: WalletGaslessInfo?) -> Value {
        quota.map { ["available": .bool($0.available), "left": .integer($0.left), "minimum": .integer($0.minAmount)] } ?? .null
    }

    static func prepareOrder(_ order: LoomTransferOrder, wallet: WalletContext, session: PasscodeSession?, identity: WalletContext.WalletInfo? = nil,
                             key: Data? = nil, registration: WalletContext.PendingTransferRegistration? = nil) -> Signal<WalletContext.PreparedTransfer, WalletContext.WalletError> {
        wallet.state |> filter { $0.activeOperation == nil } |> take(1) |> castError(WalletContext.WalletError.self)
        |> mapToSignal { state in
            if let identity {
                guard case let .wallet(current) = state.phase, current.address == identity.address, current.publicKey == identity.publicKey else {
                    return .fail(.authorizationCancelled)
                }
            }
            switch order.funding(balance: state.balance.currentValue) {
            case .insufficient: return .fail(.insufficientBalance(required: order.amount))
            case .changed: return .fail(.previewFailed)
            case .ready:
                return wallet.prepareTransfer(address: order.address, amount: order.amount, sendAll: order.sendAll,
                    comment: order.comment, commentEncrypted: order.encrypted, recipientPublicKey: key, session: session,
                    pendingRegistration: registration, estimatedFee: order.estimatedFee)
            }
        }
    }

    static func submitTransfer(_ wallet: WalletContext, _ transfer: WalletContext.PreparedTransfer, _ peer: EnginePeer.Id?, _ session: PasscodeSession?) -> Signal<LoomTransferEvent, WalletContext.WalletError> {
        observeSubmission(wallet, id: transfer.id, registered: false, request: wallet.submitTransfer(transfer, recipientPeerId: peer, session: session))
    }

    private static func observeSubmission(_ wallet: WalletContext, id: String, registered: Bool, request: Signal<WalletContext.PendingTransfer, WalletContext.WalletError>) -> Signal<LoomTransferEvent, WalletContext.WalletError> {
        Signal { subscriber in
            let observation = MetaDisposable()
            let work = DisposableSet()
            work.add(observation)
            var progress = LoomTransferProgress(registered: registered)
            func address(_ state: WalletContext.State) -> String? {
                guard case let .wallet(info) = state.phase else { return nil }
                return WalletContext.transferAddress(from: info.address) ?? info.address
            }
            let account = address(wallet.stateValue)
            let presentationId = "pending:\(id)"
            observation.set((wallet.state |> deliverOnMainQueue).start(next: { state in
                let receipt: LoomTransferProgress.Receipt
                if account == nil || address(state) != account {
                    receipt = .walletChanged
                } else if let item = state.transactions.items.first(where: { $0.presentationId == presentationId }) {
                    switch item.status {
                    case .completed: receipt = .confirmed
                    case .failed: receipt = .failed
                    default: receipt = .pending
                    }
                } else {
                    receipt = state.pendingTransfers.contains { $0.id == id } ? .pending : .missing
                }
                if let event = progress.receipt(receipt) { subscriber.putNext(event) }
                if progress.finishedObserving { observation.dispose() }
                if progress.finished { subscriber.putCompletion() }
            }))
            work.add((request |> deliverOnMainQueue).start(next: { transfer in
                for event in progress.submitted(uncertain: transfer.status == .submissionUnknown) {
                    subscriber.putNext(event)
                }
            }, error: subscriber.putError, completed: {
                if let event = progress.release() { subscriber.putNext(event) }
                if progress.finished { subscriber.putCompletion() }
            }))
            return work
        }
    }

    static func registerOrder(_ order: LoomTransferOrder, wallet: WalletContext, identity: WalletContext.WalletInfo, peer: EnginePeer.Id, key: Data?)
        -> Signal<(String, Signal<LoomTransferEvent, WalletContext.WalletError>), WalletContext.WalletError> {
        wallet.state |> filter { $0.activeOperation == nil } |> take(1) |> castError(WalletContext.WalletError.self)
        |> mapToSignal { _ in wallet.beginWalletFlow(reason: "Send Grams") }
        |> mapToSignal { session in
            wallet.registerPendingTransfer(walletAddress: identity.address, walletPublicKey: identity.publicKey, peerId: peer,
                address: order.address, amount: order.amount, sendAll: order.sendAll, estimatedFee: order.estimatedFee,
                comment: order.comment, commentEncrypted: order.encrypted, session: session)
            |> map { registration in
                var prepared: WalletContext.PreparedTransfer?
                let submission = prepareOrder(order, wallet: wallet, session: session, identity: identity, key: key, registration: registration)
                |> deliverOnMainQueue
                |> mapToSignal { transfer -> Signal<WalletContext.PendingTransfer, WalletContext.WalletError> in
                    prepared = transfer
                    return wallet.submitTransfer(transfer, recipientPeerId: peer, session: session, stageUpdated: { stage in
                        if stage == .submitted { session.invalidate() }
                    }) |> deliverOnMainQueue
                }
                |> `catch` { error -> Signal<WalletContext.PendingTransfer, WalletContext.WalletError> in
                    session.invalidate()
                    _ = wallet.discardPendingTransferRegistration(registration).startStandalone()
                    if let prepared { _ = wallet.discardPreparedTransfer(prepared).startStandalone() }
                    return .fail(error)
                }
                |> beforeCompleted { session.invalidate() }
                return (registration.id, observeSubmission(wallet, id: registration.id, registered: true, request: submission))
            }
            |> `catch` { error in session.invalidate(); return .fail(error) }
        }
    }

    func observeTransfer(_ host: WalletSendSession, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let wallet = host.walletContext
        host.startFeeEstimates()
        let jobs = DisposableSet()
        jobs.add(wallet.refreshBalance())
        if !host.staking { jobs.add(wallet.beginGaslessInfoUpdates()) }
        if let id = host.stateValue.with({ $0.selectedPeer?.id }) {
            if host.locked { host.resolve(host.address, publicKey: nil) }
            else {
                jobs.add((engine.transferTarget(id) |> take(1) |> deliverOnMainQueue).start(next: { [weak host] target in
                    host?.resolve(target?.address, publicKey: target?.key)
                }))
            }
        } else if !host.staking, let address = host.address {
            jobs.add((engine.walletAddressOwner(address) |> deliverOnMainQueue).start(next: { [weak host] peer, _ in
                if let peer { host?.link(peer, address: address) }
            }))
        }
        let config = engine.data.subscribe(EngineItem.Configuration.App()) |> map { WalletConfiguration.with(appConfiguration: $0) }
        var fields: LoomRecord?
        jobs.add(combineLatest(queue: .mainQueue(), config, wallet.state).start(next: { [weak host] config, state in
            guard let host else { return }
            if !host.staking, case .idle = state.gaslessInfo { wallet.ensureGaslessInfo() }
            let rate = state.fiat.selectedRate?.unitsPerGram
            fields = ["balance": .optionalInt(state.balance.currentValue), "hasWallet": .bool(Self.walletPhase(state.phase) == "wallet"),
                      "currency": .string(state.fiat.selectedCurrency.code), "currencySymbol": .string(state.fiat.selectedCurrency.symbol),
                      "rate": rate.flatMap { $0.isFinite && $0 > 0 ? .double($0) : nil } ?? .null,
                      "minimumAmount": .integer(config.transferMinAmount), "gaslessMinimum": .integer(config.transferGaslessMinAmount)]
            host.configure(config)
            host.receive(state)
        }))
        let unsubscribe = host.subscribe { [weak host] in
            guard let host, var record = fields else { return }
            let draft = host.stateValue.with { $0 }, address = draft.resolved?.address, request = walletSendFeeRequest(draft)
            let peer = draft.selectedPeer ?? walletSendLinkedPeer(draft), scale = Double(Platform.current.screens.main?.backingScaleFactor ?? 2)
            record["ready"] = true
            record["isPeerMode"] = .bool(draft.isPeerMode)
            record["hasSelectedPeer"] = .bool(draft.isPeerMode)
            record["hasRecipient"] = .bool(address != nil)
            record["isResolving"] = .bool(draft.isResolving)
            record["rateObservationTime"] = .double(PlatformClock.now)
            record["recipient"] = peer == nil && (address ?? "").isEmpty ? .null : [
                "hasPeer": .bool(peer != nil), "peerId": peer.map { .peerKey($0.id) } ?? .null,
                "avatar": .string(peer?.id.avatarName ?? ""), "name": .string(peer?._asPeer().displayTitle ?? ""),
                "username": .string(peer?.addressName ?? ""), "address": .string(address ?? ""),
                "fontFamily": .string(theme.fonts.id), "scale": .double(scale)]
            record["amount"] = .integer(draft.amount)
            record["fiatDigits"] = .int(currencyDecimalDigits(draft.currency.code))
            record["amountRevision"] = .int(draft.revision)
            record["scale"] = .double(max(1, scale))
            record["comment"] = .string(draft.comment ?? "")
            record["isLoading"] = .bool(draft.isLoading)
            record["isResolvingSigningAccess"] = .bool(draft.isResolvingSigningAccess)
            record["isSending"] = .bool(draft.isSending)
            record["isSelfTransfer"] = .bool(address.map { WalletContext.isSelfTransfer(recipient: $0, walletAddress: wallet.stateValue.walletAddress) } ?? false)
            record["quota"] = Self.walletQuota(draft.gaslessInfo)
            record["hasFeeRequest"] = .bool(request != nil)
            record["feeEstimate"] = draft.feeEstimate.map { ["matchesRequest": .bool($0.request == request), "fee": .optionalInt($0.fee)] } ?? .null
            emit(LoomAppDataUpdate(.record(record)))
        }
        return { unsubscribe(); jobs.dispose() }
    }
}

@available(macOS 10.15, *)
private extension WalletContext.State {
    var chatTransferSnapshot: ChatWalletTransferSnapshot {
        return ChatWalletTransferSnapshot(transactions: transactions.items.map { transaction in
            let status: ChatWalletTransferSnapshot.TransactionStatus
            switch transaction.status {
            case .pending:
                status = .pending
            case .completed:
                status = .completed
            case .failed:
                status = .failed
            }
            return ChatWalletTransferSnapshot.Transaction(
                id: transaction.id,
                presentationId: transaction.presentationId,
                transactionHash: transaction.transactionHash,
                isOutgoingTransfer: transaction.direction == .outgoing && transaction.collectible == nil && transaction.kind == .transfer,
                status: status
            )
        }, pendingTransfers: pendingTransfers.map { pending in
            let status: ChatWalletTransferSnapshot.PendingStatus
            switch pending.status {
            case .broadcasting:
                status = .broadcasting
            case .pending:
                status = .pending
            case .submissionUnknown:
                status = .submissionUnknown
            case .confirmed:
                status = .confirmed
            }
            return ChatWalletTransferSnapshot.PendingTransfer(id: pending.id, transactionHash: pending.transactionHash, isCollectible: pending.collectibleAddress != nil, status: status)
        })
    }

    var chatFiatRate: ChatWalletFiatRate? {
        fiat.selectedRate.map { ChatWalletFiatRate(unitsPerGram: $0.unitsPerGram, currencySymbol: fiat.selectedCurrency.symbol) }
    }
}

@available(macOS 10.15, *)
extension WalletContext: @retroactive ChatWalletContext {
    public func normalizeTransferAddress(_ address: String) -> String? {
        WalletContext.transferAddress(from: address, preserveBounce: true)
    }

    public func showTransaction(context: any AccountContextProtocol, data: ChatServicePayloads.WalletTransferData, timestamp: Int32, decrypt: Bool, source: LoomModalSource) {
        let subject = WalletTransactionSubject(walletContext: self, transfer: data, timestamp: timestamp)
        LoomScreens.present("wallet.transaction", context: context, state: ["fromChat": true, "decrypt": .bool(decrypt)],
                            native: ["wallet": self, "subject": subject], source: source)
    }

    public func presentSend(context: any AccountContextProtocol, chat chatInteraction: ChatInteraction, recipient: ChatWalletSendRecipient, flyIntoChat: Bool, region: (() -> ModalMorphRegion?)?) {
        let peerId = switch recipient {
        case let .peer(user): user.id
        case .address: chatInteraction.peerId
        }
        let origin = chatInteraction.captureAnalyticsContext().restricting(peerId: peerId)
        let presentation = origin.beginPresentation()
        var acceptedTransferAnimation = false
        let willStart: ((String) -> Void)? = !flyIntoChat ? nil : { [weak chatInteraction] id in
            let presentation = origin.beginPresentation()
            withExtendedLifetime(presentation) { (chatInteraction?.walletTransferAnimationStorage as? any DiamondFlightReceiver)?.prepare(id: id) }
        }
        let animation: ((String, DiamondFlight?) -> Bool)? = !flyIntoChat ? nil : { [weak chatInteraction] id, source in
            let presentation = origin.beginPresentation()
            defer { withExtendedLifetime(presentation) {} }
            acceptedTransferAnimation = (chatInteraction?.walletTransferAnimationStorage as? any DiamondFlightReceiver)?.receive(id: id, source: source) ?? false
            return acceptedTransferAnimation
        }
        let completed: () -> Void = { [weak chatInteraction] in
            let presentation = origin.beginPresentation()
            defer { withExtendedLifetime(presentation) {} }
            if !acceptedTransferAnimation {
                chatInteraction?.scrollToLatest(true)
            }
        }
        let modal: ModalPresentable?
        switch recipient {
        case let .peer(peer):
            modal = LoomScreens.modal("wallet.send", context: context, native: ["wallet": self, "peer": EnginePeer.user(peer), "animation": animation as Any, "willStart": willStart as Any, "completed": completed])
        case let .address(address):
            modal = LoomScreens.modal(WalletLoomScreens.transferScreen(address), context: context, state: ["initialAddress": .string(address)], native: ["wallet": self])
        }
        guard let controller = modal else {
            presentation.end()
            return
        }
        controller.adoptAnalyticsPresentation(origin, presentation: presentation)
        LoomScreens.present(controller, for: context.window, source: region.map { .region($0) } ?? .automatic)
    }

    public var chatFiatRate: ChatWalletFiatRate? {
        stateValue.chatFiatRate
    }

    public var chatFiatRateState: Signal<ChatWalletFiatRate?, NoError> {
        state |> map(\.chatFiatRate) |> distinctUntilChanged
    }

    public var chatTransferSnapshot: ChatWalletTransferSnapshot {
        stateValue.chatTransferSnapshot
    }

    public var chatTransferState: Signal<ChatWalletTransferSnapshot, NoError> {
        state |> map(\.chatTransferSnapshot)
    }
}
