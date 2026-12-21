import Foundation
import LoomCore
import LoomTelegramAPI
import PasscodeCore
import Postbox
import SwiftSignalKit
import TelegramCore
import WalletContext

@available(macOS 10.15, *)
public protocol LoomTransferDraft: LoomWalletFeed {
    var peerId: PeerId? { get }
    var address: String? { get }
    var locked: Bool { get }
    var staking: Bool { get }
    var register: ((WalletContext.WalletInfo, PeerId, LoomTransferOrder, Data?) -> Signal<(String, Signal<LoomTransferEvent, WalletContext.WalletError>), WalletContext.WalletError>)? { get set }
    var draftInput: (amount: Int64, revision: Int, comment: String?, loading: Bool, resolving: Bool, authorizing: Bool, sending: Bool) { get }
    var feeInput: (requested: Bool, matches: Bool?, fee: Int64?, quota: WalletGaslessInfo?) { get }
    var draftAppearance: (peer: EnginePeer?, title: String, family: String, scale: Double, digits: Int, time: Double) { get }
    func subscribe(_ update: @escaping () -> Void) -> () -> Void
    func connect(_ quote: @escaping (String, WalletContext.TransferFeeComment) -> Signal<Int64, WalletContext.WalletError>)
    func link(_ peer: EnginePeer, address: String)
    func resolve(_ address: String?, publicKey: Data?)
    func setAmount(_ amount: Int64, refresh: Bool)
    func submit()
    func deposit(anchor: String?, call: LoomCall)
    func editComment()
    func showRecipientInfo()
    func openPeer()
    func cancelSend()
    func dismiss()
    func prepareTransfer()
    func launchTransfer(fly: Bool)
    func refract(_ value: Value)
}

@available(macOS 10.15, *)
extension LoomAppDataAccountBackend {
    func transferDraft(_ call: LoomCall) -> (any LoomTransferDraft)? {
        hooks.hostObject("transferDraft", call) as? any LoomTransferDraft
    }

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

    public static func submitTransfer(_ wallet: WalletContext, _ transfer: WalletContext.PreparedTransfer, _ peer: PeerId?, _ session: PasscodeSession?) -> Signal<LoomTransferEvent, WalletContext.WalletError> {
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

    private static func registerOrder(_ order: LoomTransferOrder, wallet: WalletContext, identity: WalletContext.WalletInfo, peer: PeerId, key: Data?)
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
                    })
                }
                |> deliverOnMainQueue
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

    func observeTransfer(_ host: any LoomTransferDraft, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let wallet = host.walletContext
        host.register = { Self.registerOrder($2, wallet: wallet, identity: $0, peer: $1, key: $3) }
        host.connect { address, comment in
            let ready = wallet.state |> filter { $0.activeOperation == nil } |> take(1) |> castError(WalletContext.WalletError.self)
            return Signal<Int64, WalletContext.WalletError>.complete() |> delay(0.4, queue: .mainQueue())
            |> then(ready |> mapToSignal { _ in wallet.estimateTransferFee(address: address, comment: comment) |> map { $0.fee } })
        }
        let jobs = DisposableSet()
        jobs.add(wallet.refreshBalance())
        if !host.staking { jobs.add(wallet.beginGaslessInfoUpdates()) }
        if let id = host.peerId {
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
        let unsubscribe = host.subscribe { [weak host, avatar = hooks.avatarName] in
            guard let host, var record = fields else { return }
            let draft = host.draftInput, fees = host.feeInput, visual = host.draftAppearance
            let peer = visual.peer, address = host.address
            record["ready"] = true
            record["isPeerMode"] = .bool(host.peerId != nil)
            record["hasSelectedPeer"] = .bool(host.peerId != nil)
            record["hasRecipient"] = .bool(address != nil)
            record["isResolving"] = .bool(draft.resolving)
            record["rateObservationTime"] = .double(visual.time)
            record["recipient"] = peer == nil && (address ?? "").isEmpty ? .null : [
                "hasPeer": .bool(peer != nil), "peerId": peer.map { .peerKey($0.id) } ?? .null,
                "avatar": .string(peer.map { avatar($0.id) } ?? ""), "name": .string(visual.title),
                "username": .string(peer?.addressName ?? ""), "address": .string(address ?? ""),
                "fontFamily": .string(visual.family), "scale": .double(visual.scale)]
            record["amount"] = .integer(draft.amount)
            record["fiatDigits"] = .int(visual.digits)
            record["amountRevision"] = .int(draft.revision)
            record["scale"] = .double(max(1, visual.scale))
            record["comment"] = .string(draft.comment ?? "")
            record["isLoading"] = .bool(draft.loading)
            record["isResolvingSigningAccess"] = .bool(draft.authorizing)
            record["isSending"] = .bool(draft.sending)
            record["isSelfTransfer"] = .bool(address.map { WalletContext.isSelfTransfer(recipient: $0, walletAddress: wallet.stateValue.walletAddress) } ?? false)
            record["quota"] = Self.walletQuota(fees.quota)
            record["hasFeeRequest"] = .bool(fees.requested)
            record["feeEstimate"] = fees.matches.map { ["matchesRequest": .bool($0), "fee": .optionalInt(fees.fee)] } ?? .null
            emit(LoomAppDataUpdate(.record(record)))
        }
        return { unsubscribe(); jobs.dispose() }
    }

    func transferAction(_ host: any LoomTransferDraft, _ requestAction: LoomActionRequest) {
        switch requestAction.fields {
        case .setTransferAmount(let inputNanograms, let inputRefresh): if let value = Value.double(inputNanograms).asInt { host.setAmount(Int64(value), refresh: inputRefresh) }
        case .submitTransfer: host.submit()
        case .transferComment: host.editComment()
        case .transferDetails: host.showRecipientInfo()
        case .transferPeer: host.openPeer()
        case .cancelTransfer: host.cancelSend()
        case .dismissTransfer: host.dismiss()
        case .prepareTransfer: host.prepareTransfer()
        case .launchTransfer(let inputFly): host.launchTransfer(fly: inputFly)
        case .refractDiamond(let inputDiamond): host.refract(inputDiamond["refraction"] ?? .null)
        default: break
        }
    }
}
