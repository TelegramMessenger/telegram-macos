import Foundation
import LoomCore
import LoomTelegramAPI
import PasscodeCore
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import TelegramEngineBackend
@testable import TelegramWalletBackend
import WalletContext

final class TestDestination: LoomWalletDestination {
    typealias Opened = (address: String?, key: Data?, peer: EnginePeer?, typed: Bool, amount: Int64?, comment: String?)
    let walletContext: WalletContext, initialQuery: String, isCollectible = false
    var opened: [Opened] = [], deposits: [String] = [], movesToGifts = 0
    init(_ wallet: WalletContext, _ query: String) { (walletContext, initialQuery) = (wallet, query) }
    func eligible(_ peer: EnginePeer) -> Bool { true }
    func title(_ peer: EnginePeer) -> String { "" }
    func update(_ peers: [EnginePeer]) {}
    func open(_ address: String?, _ key: Data?, _ peer: EnginePeer?, _ typed: Bool, _ amount: Int64?, _ comment: String?) { opened.append((address, key, peer, typed, amount, comment)) }
    func moveToGifts() { movesToGifts += 1 }
    func deposit(_ address: String) { deposits.append(address) }
}

final class TestApproval: LoomWalletApproval {
    let wallet: WalletContext, botName: String?
    var connection: WalletContext.TonConnectRequest?, operation: WalletContext.TonConnectOperationRequest?
    var cell: [(String, String, Int)] = [], testnets: [Bool] = []
    init(_ wallet: WalletContext, botName: String? = nil) { (self.wallet, self.botName) = (wallet, botName) }
    func observe(_ call: LoomCall) -> Signal<(Bool, Bool, Int, Bool), NoError> { .single((true, false, 3, true)) }
    func render(_ state: WalletContext.State, owner: String) {}
    func decodeCell(_ schema: String, _ cell: Data, _ testnet: Bool) -> [(String, String, Int)] {
        testnets.append(testnet)
        return self.cell
    }
    func approve(_ notices: LoomRecord) {}
    func reject() {}
}

final class TestReview: LoomTransferReview {
    let walletContext: WalletContext
    let decryptCommentDisposable = MetaDisposable(), actionsDisposable = DisposableSet(), firstIncomingTransferDisposable = MetaDisposable()
    var transaction: WalletContext.Transaction?, counterparty: WalletContext.Transaction.Peer = .unsupported
    var isPreview = false, subjectAmount: Int64 = 0, subjectCollectible: WalletContext.Collectible?, displayedFee: Int64?
    var prepare: ((String, Int64, Bool, String?, Bool, PasscodeSession?, Int64?) -> Signal<WalletContext.PreparedTransfer, WalletContext.WalletError>)?
    var discard: ((WalletContext.PreparedTransfer) -> Void)?, monitor: ((String) -> Signal<Bool, NoError>)?, decrypt: (() -> Void)?
    var reviewState = (operation: "", sendAll: false, amount: Int64?.none, timestamp: Int32(7), scale: 1.0, chat: false, decrypt: false)
    var commentState = (text: "", encrypted: false, authorizing: false, decrypted: String?.none, decrypting: false)
    var artworkItem: (WalletContext.Collectible, Bool)?, transactionHash: String?
    var received: [(transaction: WalletContext.Transaction?, reset: Bool)] = [], decryptions: [(Bool, String?, WalletContext.WalletError?)] = [], authorizations = 0
    private var update: (() -> Void)?
    init(_ wallet: WalletContext) { walletContext = wallet }
    func matchesExternal(_ candidate: WalletContext.Transaction, _ original: WalletContext.Transaction) -> Bool { true }
    func receive(_ walletState: WalletContext.State, transaction: WalletContext.Transaction?, reset: Bool) {
        received.append((transaction, reset))
        self.transaction = transaction
        update?()
    }
    func decryptionState(_ busy: Bool, text: String?, error: WalletContext.WalletError?) { decryptions.append((busy, text, error)) }
    func authorizeComment(_ info: WalletContext.WalletInfo, resume: @escaping () -> Void, cancel: @escaping () -> Void) {
        authorizations += 1
        cancel()
    }
    func attach(_ call: LoomCall) {}
    func begin() {}
    func title(_ peer: EnginePeer?) -> String? { nil }
    func subscribe(_ update: @escaping () -> Void) -> () -> Void {
        self.update = update
        update()
        return { [weak self] in self?.update = nil }
    }
    func firstReceipt() -> Bool { false }
    func send() {}
    func openWallet() {}
    func updateComment(_ text: String) {}
    func toggleEncryptComment() {}
    func returnHome(fly: Bool) {}
    func sendToCounterparty(_ target: EnginePeer?, addressText: String) {}
    func showWhatsGram(fromRow: Bool, call: LoomCall) {}
}

final class TestDraft: LoomTransferDraft {
    let walletContext: WalletContext, peerId: PeerId? = nil, address: String?, locked = false, staking = true
    var register: ((WalletContext.WalletInfo, PeerId, LoomTransferOrder, Data?) -> Signal<(String, Signal<LoomTransferEvent, WalletContext.WalletError>), WalletContext.WalletError>)?
    var draftInput = (amount: Int64(30), revision: 2, comment: String?.none, loading: false, resolving: false, authorizing: false, sending: false)
    var feeInput = (requested: true, matches: Bool?.some(true), fee: Int64?.some(4), quota: WalletGaslessInfo?.none)
    let draftAppearance = (peer: EnginePeer?.none, title: "", family: "", scale: 0.5, digits: 2, time: 0.0)
    private var update: (() -> Void)?
    init(_ wallet: WalletContext, _ address: String?) { (walletContext, self.address) = (wallet, address) }
    func configure(_ config: WalletConfiguration) {}
    func receive(_ state: WalletContext.State) { update?() }
    func subscribe(_ update: @escaping () -> Void) -> () -> Void {
        self.update = update
        return { [weak self] in self?.update = nil }
    }
    func connect(_ quote: @escaping (String, WalletContext.TransferFeeComment) -> Signal<Int64, WalletContext.WalletError>) {}
    func link(_ peer: EnginePeer, address: String) {}
    func resolve(_ address: String?, publicKey: Data?) {}
    func setAmount(_ amount: Int64, refresh: Bool) {}
    func submit() {}
    func deposit(anchor: String?, call: LoomCall) {}
    func editComment() {}
    func showRecipientInfo() {}
    func openPeer() {}
    func cancelSend() {}
    func dismiss() {}
    func prepareTransfer() {}
    func launchTransfer(fly: Bool) {}
    func refract(_ value: Value) {}
}

final class TestDashboard: LoomWalletDashboard {
    let walletContext: WalletContext, page = MetaDisposable(), historyRevision = 0
    var refresh: ((Bool) -> Void)?, flightRecord: ((WalletContext.Transaction) -> Value)?
    var dashboardState: (String, Bool, String, ObjectIdentifier) { ("", false, "", ObjectIdentifier(self)) }
    init(_ wallet: WalletContext) { walletContext = wallet }
    func configure(_ config: WalletConfiguration) {}
    func receive(_ state: WalletContext.State) {}
    func attach(_ call: LoomCall) {}
    func visibleTransaction(_ tx: WalletContext.Transaction) -> WalletContext.Transaction { tx }
    func title(_ peer: EnginePeer) -> String { "" }
    func subscribe(_ update: @escaping () -> Void) -> () -> Void { {} }
    func setAccount(_ peer: EnginePeer?) {}
    func setBalanceURL(_ url: String?, available: Bool) {}
    func openWaltBalance(_ request: Signal<String?, NoError>) {}
    func openAccountProtection() {}
    func openPasscode() {}
    func openSettings() {}
    func openEarnings() {}
    func hide(_ ids: [String]) {}
    func endTransfer(_ id: String) {}
    func showNotice(_ kind: String) {}
    func showCard(_ balance: Int64?) {}
    func tabChanged() {}
    func receiveFunds(_ call: LoomCall) {}
    func sendFunds(_ call: LoomCall) {}
    func restoreSend(_ call: LoomCall) {}
    func stake(_ mode: String, amount: Value, closesAt: Value, source: String?, call: LoomCall) {}
    func transaction(_ id: String, source: String?, index: Int?, call: LoomCall) {}
}
