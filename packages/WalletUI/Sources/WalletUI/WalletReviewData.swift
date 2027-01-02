import Foundation
import InputDataUI
import LoomApp
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import WalletContext
import WalletRules

@available(macOS 10.15, *)
extension LoomAppDataAccountBackend {
    private static func historyMatch(_ tx: WalletContext.Transaction, in items: [WalletContext.Transaction]) -> WalletContext.Transaction? {
        if let match = items.first(where: { $0.id == tx.id }) ?? items.first(where: { $0.presentationId == tx.presentationId })
            ?? items.first(where: { $0.matchesHistoryTransaction(tx) }) { return match }
        return items.first {
            guard $0.direction == tx.direction, $0.currency == tx.currency, $0.amount == tx.amount, walletTransactionHashesMatch(serverTransactionMessageHash(id: $0.id), serverTransactionMessageHash(id: tx.id)) else { return false }
            guard let lhs = $0.peer.address, let rhs = tx.peer.address else { return true }
            guard let address = WalletContext.transferAddress(from: lhs) else { return false }
            return address == WalletContext.transferAddress(from: rhs)
        }
    }

    func observeReview(_ slot: WalletTransferAuthorization, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let wallet = slot.walletContext, jobs = DisposableSet()
        if !slot.isPreview { jobs.add(wallet.beginWalletScreenUpdates()) }
        else if slot.subjectCollectible == nil { jobs.add(wallet.beginGaslessInfoUpdates()) }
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
            let updated = tx.flatMap { Self.historyMatch($0, in: state.transactions.items) } ?? tx
            slot.receive(state, transaction: updated, reset: reset || tx?.comment != updated?.comment || tx?.commentEncrypted != updated?.commentEncrypted)
        }))
        slot.begin()
        let publish = { [weak slot, id = engine.account.peerId] in
            guard let slot else { return }
            let review = slot.state, prepared = review.preparedTransfer
            var fields: LoomRecord = [
                "previewOperation": .string(review.previewOperation.rawValue), "scale": .double(Double(System.backingScale)),
                "openWalletOnFinish": .bool(slot.origin == .chat), "decryptOnOpen": .bool(slot.decryptCommentOnOpen),
                "explorerBase": .string(config.explorerUrl), "transactionHash": .optionalString(slot.transactionHash),
                "comment": .string(review.comment), "encryptComment": .bool(review.encryptComment), "isAuthorizingComment": .bool(review.isAuthorizingComment),
                "decryptedComment": .optionalString(review.decryptedComment), "isDecryptingComment": .bool(review.isDecryptingComment)
            ]
            let state = wallet.stateValue, tx = slot.transaction, fee = slot.displayedFee, info = state.phase.walletInfo
            let selfTransfer = tx?.isSelfTransfer(walletAddress: info?.address) ?? slot.counterparty.address.map { WalletContext.isSelfTransfer(recipient: $0, walletAddress: info?.address) } ?? false
            let party = Self.walletParty(slot.counterparty)
            let hero = slot.collectibleHero.content
            var owner: String?
            if case let .address(address) = hero?.collectible.nft?.gift?.owner, !address.isEmpty, !WalletContext.isSelfTransfer(recipient: address, walletAddress: info?.address) {
                owner = address
            }
            fields["details"] = ["party": .record(party), "accountId": .peerKey(id), "accountName": .optionalString(slot.context.myPeer?.displayTitle),
                                 "gift": Self.walletOperation(tx), "offer": Self.walletOffer(tx), "giftOwner": .optionalString(owner),
                                 "timestamp": .integer(tx?.timestamp ?? slot.previewTimestamp)]
            fields["hasCollectible"] = .bool(hero != nil)
            fields["heroCollectible"] = hero.map { hero in
                let item = hero.collectible
                return ["name": .string(item.name), "gift": .bool(hero.gift), "other": .bool(item.kind == .other),
                        "collectionName": .string(item.collectionName ?? ""), "description": .string(item.description ?? ""),
                        "collectionUrl": .string(item.collectionUrl ?? "")]
            } ?? .null
            let quota = info == nil ? nil : state.gaslessInfo.currentValue
            fields["transfer"] = slot.isPreview ? [
                "sendAll": .bool(prepared?.isSendAll ?? slot.subjectSendAll), "preparedAmount": .optionalInt(prepared?.amount), "minimum": .integer(config.transferGaslessMinAmount),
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

    func reviewAction(_ slot: WalletTransferAuthorization, _ requestAction: LoomActionRequest, _ call: LoomCall) {
        switch requestAction.fields {
        case .checkFirstTransfer:
            slot.firstIncomingTransferDisposable.set((engine.notices.getServerProvidedSuggestions() |> take(1) |> deliverOnMainQueue).start(next: { [weak slot, engine] suggestions in
                guard suggestions.contains(.walletFirstIncomingTransfer), slot?.firstReceipt() == true else { return }
                _ = engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.walletFirstIncomingTransfer.id).startStandalone()
            }))
        case .confirmTransfer: slot.send()
        case .openWallet: showWallet(context: slot.context, walletContext: slot.walletContext, for: slot.context.window)
        case .setTransferComment(let inputText): slot.updateComment(inputText)
        case .toggleEncryption: slot.toggleEncryptComment()
        case .decryptComment: slot.decrypt()
        case .returnTransfer(let inputFly): slot.returnHome(fly: inputFly)
        case .sendToCounterparty(let inputPeerId, let inputAddress):
            let address = (inputAddress ?? "")
            guard let id = Int64((inputPeerId ?? "")) else { return slot.sendToCounterparty(nil, addressText: address) }
            slot.actionsDisposable.add((engine.data.get(EngineItem.Peer.Peer(id: EnginePeer.Id(id))) |> deliverOnMainQueue).start(next: { [weak slot] peer in
                slot?.sendToCounterparty(peer, addressText: address)
            }))
        case .gramInfo(let inputFromRow): slot.showWhatsGram(fromRow: inputFromRow, call: call)
        default: break
        }
    }
}
