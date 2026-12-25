import AppWiring
import PlatformServices
import LoomCore
import InstantPageRendering
import LoomUI
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatUI
import FeatureScreensUI
import WalletContext
import WalletUI
import ChatListUI
import EntertainmentUI
import StatisticsUI
import TelegramCoreBackend
import TelegramUtils
import TelegramTheme
import TelegramMedia
import ChatHistoryModel
import InputDataUI

private func makeChatHistoryWalletHooks() -> Any? {
    if #available(macOS 10.15, *) {
        var hooks = ChatHistoryWalletHooks()
        hooks.withWalletAvailability = { $0.concrete.withWalletAvailability($1) }
        hooks.walletContext = { $0.concrete.walletContext }
        hooks.showWalletTransaction = { context, walletContext, data, timestamp, decryptComment, source in
            guard let context = context as? AccountContext, let walletContext = walletContext as? WalletContext else { return }
            let transaction = chatWalletTransaction(walletContext, data: data, timestamp: timestamp)
            LoomScreens.present("wallet.transaction", context: context, state: ["fromChat": true, "decrypt": .bool(decryptComment)],
                                native: ["wallet": walletContext, "subject": WalletTransactionSubject.transaction(transaction)], source: source)
        }
        hooks.resolveTonAddress = { context, walletContext, address in
            return walletTonAddressActions(context: context, environment: makeAppWalletUIEnvironment(context.concrete), walletContext: walletContext as! WalletContext, address: address)
            |> map { actions in
                actions.map { ChatWalletTonAddress(owner: $0.owner, send: $0.send, openExplorer: $0.openExplorer) }
            }
        }
        return hooks
    } else {
        return nil
    }
}

@available(macOS 10.15, *)
private func chatWalletTransaction(_ walletContext: WalletContext, data: ChatServicePayloads.WalletTransferData, timestamp: Int32) -> WalletContext.Transaction {
    let isLogicalTimeId = !data.transactionId.isEmpty && data.transactionId.allSatisfy(\.isNumber)
    let pendingPresentationId = data.operationId.map { "pending:\($0)" }
    let pendingTransactionId = data.pendingTransactionId.flatMap { $0.isEmpty ? nil : $0 }
    if let current = walletContext.stateValue.transactions.items.first(where: { candidate in
        if let pendingPresentationId, candidate.presentationId == pendingPresentationId {
            return true
        }
        if let pendingTransactionId, walletTransactionHashMatches(candidate.transactionHash, pendingTransactionId) {
            return true
        }
        guard !data.transactionId.isEmpty else {
            return false
        }
        return candidate.id == data.transactionId || walletTransactionHashMatches(candidate.transactionHash, data.transactionId) || (isLogicalTimeId && candidate.logicalTime == data.transactionId)
    }) {
        return current
    }
    let peer: WalletContext.Transaction.Peer
    if let enginePeer = data.peer, enginePeer.id.namespace == Namespaces.Peer.CloudUser, !enginePeer.id.isTelegramNotifications {
        peer = .user(enginePeer, address: data.peerAddress, domain: nil)
    } else if !data.peerAddress.isEmpty {
        peer = .address(data.peerAddress, domain: nil)
    } else {
        peer = .unsupported
    }
    let pendingId = data.isIncoming ? nil : pendingPresentationId
    let logicalTime = data.transactionId.split(separator: ":", maxSplits: 1).first.map(String.init) ?? data.transactionId
    return WalletContext.Transaction(
        id: pendingId ?? data.transactionId,
        logicalTime: pendingId == nil ? logicalTime : "0",
        timestamp: timestamp,
        direction: data.isIncoming ? .incoming : .outgoing,
        amount: pendingId == nil ? data.amount : -data.amount,
        fee: 0,
        peer: peer,
        comment: data.comment,
        commentEncrypted: data.commentEncrypted,
        status: pendingId == nil ? .completed : .pending
    )
}

@available(macOS 10.15, *)
private func chatWalletTransferSnapshot(_ state: WalletContext.State) -> ChatWalletTransferSnapshot {
    return ChatWalletTransferSnapshot(transactions: state.transactions.items.map { transaction in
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
    }, pendingTransfers: state.pendingTransfers.map { pending in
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

@available(macOS 10.15, *)
private func chatWalletFiatRate(_ state: WalletContext.State) -> ChatWalletFiatRate? {
    state.fiat.selectedRate.map { ChatWalletFiatRate(unitsPerGram: $0.unitsPerGram, currencySymbol: state.fiat.selectedCurrency.symbol) }
}

@available(macOS 10.15, *)
extension WalletContext: @retroactive ChatWalletContext {
    public func openChatTonConnectRequest(sessionId: Int64, messageId: MessageId) {
        self.openTonConnectRequest(sessionId: sessionId, messageId: messageId)
    }

    public var chatFiatRate: ChatWalletFiatRate? {
        chatWalletFiatRate(stateValue)
    }

    public var chatFiatRateState: Signal<ChatWalletFiatRate?, NoError> {
        state |> map(chatWalletFiatRate) |> distinctUntilChanged
    }

    public var chatTransferSnapshot: ChatWalletTransferSnapshot {
        return chatWalletTransferSnapshot(self.stateValue)
    }

    public var chatTransferState: Signal<ChatWalletTransferSnapshot, NoError> {
        return self.state |> map { chatWalletTransferSnapshot($0) }
    }
}

func installChatHistoryUIHooks() {
    var hooks = AppHooks.history
    hooks.pushReactionPeerInfo = { context, peerId, messageId, analyticsContext in
        PeerInfoSession.push(navigation: context.bindings.rootNavigation(), context: context.concrete, peerId: peerId, source: .reaction(messageId), analyticsContext: analyticsContext)
    }
    hooks.pushEditPeerInfo = { PeerInfoSession.push(navigation: $0.bindings.rootNavigation(), context: $0.concrete, peerId: $1, initialState: .Edit) }
    hooks.checkForUpdates = { (Platform.current.application.delegate as? AppDelegate)?.checkForUpdates("") }
    hooks.wallet = makeChatHistoryWalletHooks()
    ChatHistoryUIHooks.install(hooks)
}

@available(macOS 10.15, *)
extension WalletChatCardView: @retroactive ChatWalletCardView {}
