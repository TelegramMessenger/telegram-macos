import Foundation
import LoomCore
import LoomTelegramAPI
import PasscodeCore
import Postbox
import SwiftSignalKit
import TelegramCore
import WalletContext

@available(macOS 10.15, *)
public protocol LoomTransferReview: AnyObject {
    var walletContext: WalletContext { get }
    var decryptCommentDisposable: MetaDisposable { get }
    func matchesExternal(_ candidate: WalletContext.Transaction, _ original: WalletContext.Transaction) -> Bool
    func receive(_ walletState: WalletContext.State, transaction: WalletContext.Transaction?, reset: Bool)
    func decryptionState(_ busy: Bool, text: String?, error: WalletContext.WalletError?)
    func authorizeComment(_ info: WalletContext.WalletInfo, resume: @escaping () -> Void, cancel: @escaping () -> Void)
    var transaction: WalletContext.Transaction? { get }
    var counterparty: WalletContext.Transaction.Peer { get }
    var isPreview: Bool { get }
    var subjectAmount: Int64 { get }
    var subjectCollectible: WalletContext.Collectible? { get }
    var displayedFee: Int64? { get }
    var actionsDisposable: DisposableSet { get }
    var firstIncomingTransferDisposable: MetaDisposable { get }
    var prepare: ((String, Int64, Bool, String?, Bool, PasscodeSession?, Int64?) -> Signal<WalletContext.PreparedTransfer, WalletContext.WalletError>)? { get set }
    var discard: ((WalletContext.PreparedTransfer) -> Void)? { get set }
    var monitor: ((String) -> Signal<Bool, NoError>)? { get set }
    var decrypt: (() -> Void)? { get set }
    func attach(_ call: LoomCall)
    func begin()
    var reviewState: (operation: String, sendAll: Bool, amount: Int64?, timestamp: Int32, scale: Double, chat: Bool, decrypt: Bool) { get }
    var commentState: (text: String, encrypted: Bool, authorizing: Bool, decrypted: String?, decrypting: Bool) { get }
    var artworkItem: (WalletContext.Collectible, Bool)? { get }
    var transactionHash: String? { get }
    func title(_ peer: EnginePeer?) -> String?
    func subscribe(_ update: @escaping () -> Void) -> () -> Void
    func firstReceipt() -> Bool
    func send()
    func openWallet()
    func updateComment(_ text: String)
    func toggleEncryptComment()
    func returnHome(fly: Bool)
    func sendToCounterparty(_ target: EnginePeer?, addressText: String)
    func showWhatsGram(fromRow: Bool, call: LoomCall)
}

@available(macOS 10.15, *)
extension LoomAppDataAccountBackend {
    func transferReview(_ call: LoomCall) -> (any LoomTransferReview)? {
        let slot = hooks.hostObject("transferReview", call) as? any LoomTransferReview
        slot?.attach(call)
        return slot
    }

    private static func historyMatch(_ tx: WalletContext.Transaction, in items: [WalletContext.Transaction], external: (WalletContext.Transaction, WalletContext.Transaction) -> Bool) -> WalletContext.Transaction? {
        if let match = items.first(where: { $0.id == tx.id }) ?? items.first(where: { $0.presentationId == tx.presentationId })
            ?? items.first(where: { $0.matchesHistoryTransaction(tx) }) { return match }
        return items.first {
            guard $0.direction == tx.direction, $0.currency == tx.currency, $0.amount == tx.amount, external($0, tx) else { return false }
            guard let lhs = $0.peer.address, let rhs = tx.peer.address else { return true }
            guard let address = WalletContext.transferAddress(from: lhs) else { return false }
            return address == WalletContext.transferAddress(from: rhs)
        }
    }

    func observeReview(_ slot: any LoomTransferReview, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let wallet = slot.walletContext, jobs = DisposableSet()
        if !slot.isPreview { jobs.add(wallet.beginWalletScreenUpdates()) }
        else if slot.subjectCollectible == nil { jobs.add(wallet.beginGaslessInfoUpdates()) }
        let collectible = slot.subjectCollectible, timestamp = slot.reviewState.timestamp
        slot.prepare = { address, amount, all, comment, encrypt, session, fee in
            let age = Date().timeIntervalSince1970 - TimeInterval(timestamp)
            let estimate = !all && !encrypt && age >= 0 && age < 300 ? fee : nil
            if let collectible {
                return wallet.state |> filter { $0.activeOperation == nil } |> take(1) |> castError(WalletContext.WalletError.self)
                |> mapToSignal { _ in wallet.prepareCollectibleTransfer(address: address, collectible: collectible, comment: comment) }
            }
            let order = LoomTransferOrder(address: address, amount: amount, sendAll: all, comment: comment, encrypted: encrypt, estimatedFee: estimate)
            return Self.prepareOrder(order, wallet: wallet, session: order.encrypted ? session : nil)
        }
        slot.discard = { _ = wallet.discardPreparedTransfer($0).startStandalone() }
        slot.monitor = { id in
            wallet.state |> filter { state in
                state.pendingTransfers.contains { $0.id == id } && state.transactions.items.contains { $0.presentationId == "pending:\(id)" && $0.status != .failed }
            } |> take(1) |> deliverOnMainQueue |> map { _ in true }
        }
        slot.decrypt = { [weak slot] in
            guard let slot, !slot.commentState.decrypting, slot.commentState.decrypted == nil,
                  let tx = slot.transaction, tx.commentEncrypted, tx.comment?.isEmpty == false else { return }
            guard case let .wallet(info) = wallet.stateValue.phase else { return slot.decryptionState(false, text: nil, error: .unavailable) }
            func matches(_ state: WalletContext.State) -> Bool {
                guard case let .wallet(current) = state.phase else { return false }
                return current.address == info.address && current.publicKey == info.publicKey
            }
            slot.decryptionState(true, text: nil, error: nil)
            slot.authorizeComment(info, resume: { [weak slot] in
                guard let slot, slot.commentState.decrypting, slot.transaction?.comment == tx.comment else { return }
                if case .wallet = wallet.stateValue.phase, !matches(wallet.stateValue) {
                    return slot.decryptionState(false, text: nil, error: .unavailable)
                }
                let result = wallet.state |> filter { state in
                    guard case let .wallet(current) = state.phase else { return false }
                    return current.canSign && state.activeOperation == nil && matches(state)
                } |> take(1) |> castError(WalletContext.WalletError.self)
                |> mapToSignal { _ in wallet.decryptTransactionComment(tx) } |> deliverOnMainQueue
                slot.decryptCommentDisposable.set(result.start(next: { [weak slot] text in
                    if matches(wallet.stateValue), slot?.transaction?.comment == tx.comment { slot?.decryptionState(false, text: text, error: nil) }
                }, error: { [weak slot] in slot?.decryptionState(false, text: nil, error: $0) }))
            }, cancel: { [weak slot] in slot?.decryptionState(false, text: nil, error: nil) })
        }
        var config = WalletConfiguration.defaultValue, previous = wallet.stateValue.phase
        let settings = engine.data.subscribe(EngineItem.Configuration.App()) |> map { WalletConfiguration.with(appConfiguration: $0) }
        var invalidate: (() -> Void)?
        jobs.add((settings |> deliverOnMainQueue).start(next: {
            config = $0
            invalidate?()
        }))
        jobs.add((wallet.state |> deliverOnMainQueue).start(next: { [weak slot] state in
            guard let slot else { return }
            var reset = false
            if case let .wallet(old) = previous {
                if case let .wallet(new) = state.phase { reset = old.address != new.address || old.publicKey != new.publicKey }
                else { reset = true }
            }
            previous = state.phase
            let tx = slot.transaction
            let updated = tx.flatMap { Self.historyMatch($0, in: state.transactions.items, external: slot.matchesExternal) } ?? tx
            slot.receive(state, transaction: updated, reset: reset || tx?.comment != updated?.comment || tx?.commentEncrypted != updated?.commentEncrypted)
        }))
        slot.begin()
        let publish = { [weak slot, id = engine.account.peerId, avatar = hooks.avatarName] in
            guard let slot else { return }
            let review = slot.reviewState, comment = slot.commentState
            var fields: LoomRecord = [
                "previewOperation": .string(review.operation), "scale": .double(review.scale),
                "openWalletOnFinish": .bool(review.chat), "decryptOnOpen": .bool(review.decrypt),
                "explorerBase": .string(config.explorerUrl), "transactionHash": .optionalString(slot.transactionHash),
                "comment": .string(comment.text), "encryptComment": .bool(comment.encrypted), "isAuthorizingComment": .bool(comment.authorizing),
                "decryptedComment": .optionalString(comment.decrypted), "isDecryptingComment": .bool(comment.decrypting)
            ]
            let state = wallet.stateValue, tx = slot.transaction, fee = slot.displayedFee
            var info: WalletContext.WalletInfo?
            if case let .wallet(current) = state.phase { info = current }
            let selfTransfer = tx?.isSelfTransfer(walletAddress: info?.address) ?? slot.counterparty.address.map { WalletContext.isSelfTransfer(recipient: $0, walletAddress: info?.address) } ?? false
            let party = Self.walletParty(slot.counterparty, title: { slot.title($0) ?? "" }, avatar: avatar)
            let hero = slot.artworkItem
            var owner: String?
            if case let .address(address) = hero?.0.nft?.gift?.owner, !address.isEmpty, !WalletContext.isSelfTransfer(recipient: address, walletAddress: info?.address) {
                owner = address
            }
            fields["details"] = ["party": .record(party), "accountId": .peerKey(id), "accountName": .optionalString(slot.title(nil)),
                                 "gift": Self.walletOperation(tx), "offer": Self.walletOffer(tx), "giftOwner": .optionalString(owner),
                                 "timestamp": .integer(tx?.timestamp ?? review.timestamp)]
            fields["hasCollectible"] = .bool(hero != nil)
            fields["heroCollectible"] = hero.map { item, gift in
                ["name": .string(item.name), "gift": .bool(gift), "other": .bool(item.kind == .other),
                 "collectionName": .string(item.collectionName ?? ""), "description": .string(item.description ?? ""),
                 "collectionUrl": .string(item.collectionUrl ?? "")]
            } ?? .null
            let quota = info == nil ? nil : state.gaslessInfo.currentValue
            fields["transfer"] = slot.isPreview ? [
                "sendAll": .bool(review.sendAll), "preparedAmount": .optionalInt(review.amount), "minimum": .integer(config.transferGaslessMinAmount),
                "quota": Self.walletQuota(quota)
            ] : .null
            fields["ready"] = true
            fields["isPreview"] = .bool(slot.isPreview)
            fields["canSign"] = .bool(info?.canSign == true)
            fields["isKeyChange"] = .bool(tx?.kind == .keyChange)
            fields["direction"] = Self.walletDirection(tx)
            fields["isSelfTransfer"] = .bool(selfTransfer)
            fields["amount"] = .integer(tx?.amount ?? slot.subjectAmount)
            fields["currency"] = .string(tx?.currency == .usdt ? "usdt" : "ton")
            fields["status"] = Self.walletStatus(tx)
            fields["fiatRate"] = state.fiat.selectedRate.map { .double($0.unitsPerGram) } ?? .null
            fields["fiatUsdRate"] = state.fiat.selectedRate.map { .double($0.unitsPerUsd) } ?? .null
            fields["fiatSymbol"] = .string(state.fiat.selectedCurrency.symbol)
            fields["fee"] = .integer(tx?.fee ?? fee ?? 0)
            fields["displayedFee"] = .optionalInt(fee)
            fields["gasless"] = .bool(tx?.gasless == true)
            fields["commentText"] = .optionalString(tx?.comment)
            fields["commentEncrypted"] = .bool(tx?.commentEncrypted == true)
            fields["stakingAction"] = tx?.stakingAction.map { .int(Int($0.rawValue)) } ?? .null
            fields["freeTransfers"] = .integer(config.transferGaslessDailyLimit)
            emit(LoomAppDataUpdate(.record(fields)))
        }
        invalidate = publish
        let cancel = slot.subscribe(publish)
        return { invalidate = nil; cancel(); jobs.dispose() }
    }

    func reviewAction(_ slot: any LoomTransferReview, _ requestAction: LoomActionRequest, _ call: LoomCall) {
        switch requestAction.fields {
        case .checkFirstTransfer:
            slot.firstIncomingTransferDisposable.set((engine.notices.getServerProvidedSuggestions() |> take(1) |> deliverOnMainQueue).start(next: { [weak slot, engine] suggestions in
                guard suggestions.contains(.walletFirstIncomingTransfer), slot?.firstReceipt() == true else { return }
                _ = engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.walletFirstIncomingTransfer.id).startStandalone()
            }))
        case .confirmTransfer: slot.send()
        case .openWallet: slot.openWallet()
        case .setTransferComment(let inputText): slot.updateComment(inputText)
        case .toggleEncryption: slot.toggleEncryptComment()
        case .decryptComment: slot.decrypt?()
        case .returnTransfer(let inputFly): slot.returnHome(fly: inputFly)
        case .sendToCounterparty(let inputPeerId, let inputAddress):
            let address = (inputAddress ?? "")
            guard let id = Int64((inputPeerId ?? "")) else { return slot.sendToCounterparty(nil, addressText: address) }
            slot.actionsDisposable.add((engine.data.get(EngineItem.Peer.Peer(id: PeerId(id))) |> deliverOnMainQueue).start(next: { [weak slot] peer in
                slot?.sendToCounterparty(peer, addressText: address)
            }))
        case .gramInfo(let inputFromRow): slot.showWhatsGram(fromRow: inputFromRow, call: call)
        default: break
        }
    }
}
