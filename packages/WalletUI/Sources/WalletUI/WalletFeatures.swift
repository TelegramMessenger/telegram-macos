import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramUtils
import WalletContext

@available(macOS 10.15, *)
public extension WalletContext {
    var settingsBalance: Signal<Int64?, NoError> {
        state |> map { state in
            guard case .wallet = state.phase else { return nil }
            return state.balance.currentValue
        } |> distinctUntilChanged
    }

    var refreshedBalance: Signal<Int64?, NoError> {
        Signal { subscriber in
            let refresh = self.refreshBalance()
            let state = self.state.start(next: { subscriber.putNext($0.balance.currentValue) })
            return ActionDisposable { state.dispose(); refresh.dispose() }
        }
    }
}

@available(macOS 10.15, *)
public final class WalletFeatures: LoomBackendFeatures {
    private weak var context: (any AccountContextProtocol)?
    private var destinations: [ObjectIdentifier: WalletLookup] = [:]
    private var wallet: WalletContext? { context.flatMap { WalletUIHooks.shared?.walletContext($0) } }

    public init(context: any AccountContextProtocol) { self.context = context }

    private func page<Page: AnyObject>(_ call: LoomCall, _ key: String = "") -> Page? { call.host() ?? call.ownerScreen?.hostObject(key) }

    private func collectible(_ call: LoomCall) -> WalletCollectibleAssets? { call.ownerScreen?.hostObject("collectible") }

    private func approval(_ call: LoomCall) -> WalletApproval? { call.ownerScreen?.hostObject("walletApproval") }

    public func observe(_ request: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        let screen = call.ownerScreen
        switch request.operation {
        case .walletRecipients:
            guard let target: WalletDestination = screen?.host() else { return nil }
            let key = ObjectIdentifier(target), lookup = WalletLookup(backend.engine, backend.hooks.visibility, target, emit)
            destinations[key] = lookup
            lookup.start()
            return { [weak self] in
                lookup.cancel()
                if self?.destinations[key] === lookup { self?.destinations[key] = nil }
            }
        case .collectible: return collectible(call).map { backend.watchCollectible($0, emit) } ?? {}
        case .walletKeys:
            guard let keys: WalletKeyAccess = screen?.host() else { return nil }
            keys.attach(call)
            return backend.observeKeys(keys, emit)
        case .secretWords: return (screen?.host() as WalletPhraseInput?).map { backend.observeWords($0, call, emit) }
        case .walletDashboard:
            guard let home: WalletHomeLoomSession = screen?.host() else { return {} }
            home.attach(call)
            return backend.observeDashboard(home, emit)
        case .transferDraft: return (screen?.host() as WalletSendSession?).map { backend.observeTransfer($0, emit) } ?? {}
        case .transferReview:
            guard let review: WalletTransferAuthorization = screen?.host() else { return {} }
            review.attach(call)
            return backend.observeReview(review, emit)
        case .walletRequest: return approval(call).map { backend.walletRequest($0, call: call, emit: emit) }
        case .walletApps: return wallet.map { backend.walletApps($0, icons: page(call), emit: emit) }
        case .walletCard: return (page(call, "walletCard") as WalletCardMedia?)?.observe(call, emit)
        case .depositFee:
            guard let deposit: WalletGiftDeposit = page(call) else { return nil }
            return (deposit.fee |> take(1) |> deliverOnMainQueue).start(next: { emit(LoomAppDataUpdate(.optionalInt($0))) }).dispose
        default: return nil
        }
    }

    public func observe(_ request: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (Value) -> Void) -> (() -> Void)? {
        nil
    }

    public func signal(_ request: LoomReadRequest, _ backend: LoomAppDataAccountBackend) -> AppDataSignal? {
        switch request.fields {
        case .staking(let mode, let active):
            guard let wallet, !mode.isEmpty else { return .single(.emptyUpdate) }
            return backend.staking(wallet, history: mode == "history", active: active) |> map { LoomAppDataUpdate($0) }
        case .walletRate:
            guard let wallet else { return .single(LoomAppDataUpdate(["unitsPerGram": .null, "currencySymbol": ""])) }
            return wallet.state |> map { state in
                let units = state.fiat.selectedRate?.unitsPerGram, symbol = state.fiat.selectedCurrency.symbol
                return LoomAppDataUpdate(["unitsPerGram": units.flatMap { $0.isFinite ? .double($0) : nil } ?? .null, "currencySymbol": .string(symbol)])
            } |> distinctUntilChanged(isEqual: { $0.value == $1.value })
        default: return nil
        }
    }

    public func perform(_ request: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let screen = call.ownerScreen
        switch request.fields {
        case .walletReceive(let value):
            if let draft: WalletSendSession = screen?.host() { draft.deposit(anchor: value, call: call) }
            else if let home: WalletHomeLoomSession = screen?.host() { home.openReceive(home.morphSource("actionReceive", call: call)) }
            else if let slot = collectible(call) { slot.openTopUp(walletAddress: value ?? "") }
            else { lookup(call)?.perform(request, call) }
        case .searchRecipients, .walletPeer, .walletRecipient, .moveToGifts: lookup(call)?.perform(request, call)
        case .craftCollectible(let address): collectible(call)?.craftCollectible(address, call)
        case .selectCollectible, .collectiblesNext, .transferCollectible, .ownListing, .giftTrait, .giftValue, .displayOnProfile, .placeCollectible, .cardCollection:
            if let slot = collectible(call), slot.isActive { backend.collectibleAction(slot, request, call) }
        case .enterPhrase:
            if let home: WalletHomeLoomSession = screen?.host() { home.restoreSend(call) } else { keys(call)?.enterRecoveryPhrase() }
        case .showPhrase: keys(call)?.showRecoveryPhrase()
        case .enableBackup: keys(call)?.backup(true)
        case .disableBackup: keys(call)?.backup(false)
        case .deleteWallet: keys(call)?.deleteWallet()
        case .walletAnswer(let id, let accepted, let choice): keys(call)?.questions.reply(id, accepted: accepted, choice: choice)
        case .openPrevious(let id): keys(call)?.showPreviousWallet(id)
        case .wordCount, .editWord, .applySuggestion, .pasteWords, .submitWords, .wordSuggestions, .clearWords, .pasteIntoWord, .wordClipboard, .cancelWords:
            (screen?.host() as WalletPhraseInput?)?.perform(request, call)
        case .walletSend, .hideCollectibles, .staking, .walletTransaction, .walletNext, .showWalletCard, .refreshWalletMedia, .endTransfer, .accountProtection, .walletNotice, .walletFunds, .setFiatCurrency, .openPasscode, .walletSettings, .tonEarnings:
            if let home: WalletHomeLoomSession = screen?.host() { backend.dashboardAction(home, request, call) }
        case .setTransferAmount, .submitTransfer, .transferComment, .transferDetails, .transferPeer, .cancelTransfer, .dismissTransfer, .prepareTransfer, .launchTransfer:
            (screen?.host() as WalletSendSession?)?.perform(request)
        case .checkFirstTransfer, .confirmTransfer, .openWallet, .setTransferComment, .toggleEncryption, .decryptComment, .returnTransfer, .sendToCounterparty, .gramInfo:
            guard let review: WalletTransferAuthorization = screen?.host() else { return true }
            review.attach(call)
            backend.reviewAction(review, request, call)
        case .prepareOnramp, .openOnramp:
            guard let slot: LoomOnramp = screen?.hostObject("onramp") else { call.send("buyResult", ["failed"]); return true }
            if request.operation == .openOnramp { slot.open() } else { backend.prepareOnramp(slot, wallet: wallet, call) }
        case .approveWalletRequest(let notices): approval(call)?.approve(notices)
        case .rejectWalletRequest: approval(call)?.reject()
        case .disconnectWallet(let id):
            guard let wallet, let icons: WalletAppIcons = page(call) else { call.send("disconnected", [false]); return true }
            backend.disconnect(wallet, id: id.flatMap { Int64($0) }, operation: icons.operation, call: call)
        case .refreshStaking: wallet?.staking.refresh()
        case .resetWalletTooltip:
            let reset = context.map { ApplicationSpecificNotice.resetWalletGramTooltip(accountManager: $0.sharedContext.accountManager) } ?? .single(())
            _ = (reset |> deliverOnMainQueue).startStandalone(next: { call.send("walletTooltipReset", []) })
        case .submitStake(let withdraw, let inputAmount, let all):
            guard let wallet, let signing: WalletSigning = page(call, "walletSigning"), let amount = Value.double(inputAmount).asInt else {
                call.send("stakingResult", ["cancelled", .null])
                return true
            }
            backend.submitStake(wallet, signing, call, withdraw: withdraw, amount: Int64(amount), all: all)
        case .createWallet:
            guard let creation: WalletKeyCreation = page(call, "walletKeyCreation") else { call.send("createFailed", [.null]); return true }
            creation.authorize { ok, reason in call.send(ok ? "walletCreated" : "createFailed", ok ? [] : [reason]) }
        case .prepareDeposit:
            guard let deposit: WalletGiftDeposit = page(call) else { call.send("moved", [false, .null]); return true }
            let transfer = backend.engine.payments.depositStarGift(peerId: backend.engine.account.peerId, slug: deposit.slug, hideSender: false)
            |> mapToSignal { [prepare = deposit.prepare] payload in prepare(payload) |> castError(DepositStarGiftError.self) }
            deposit.pending.set((transfer |> deliverOnMainQueue).start(next: { ok, failure in
                call.send("moved", [.bool(ok), failure])
            }, error: { _ in call.send("moved", [false, ["kind": "deposit"]]) }))
        default: return false
        }
        return true
    }

    private func lookup(_ call: LoomCall) -> WalletLookup? {
        (call.ownerScreen?.host() as WalletDestination?).flatMap { destinations[ObjectIdentifier($0)] }
    }

    private func keys(_ call: LoomCall) -> WalletKeyAccess? {
        let keys: WalletKeyAccess? = call.ownerScreen?.host()
        keys?.attach(call)
        return keys
    }

    public func write(_ request: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        let slot = collectible(call)
        switch request.fields {
        case .usernameTargets(let username):
            if let slot { slot.usernameTargets(username, call) } else { call.reply(.null) }
        case .assignUsername(let username, let target):
            if let slot { slot.assignUsername(username, target, call) } else { call.reply(.null) }
        case .cardCollections:
            if let slot { backend.cardCollections(slot, call) } else { call.reply(.list([])) }
        default: return false
        }
        return true
    }
}
