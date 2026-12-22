import Foundation
import LoomAppKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import FeatureNavigation
import InputDataUI
import WalletContext
import PasscodeCore
import AppAnalytics
import CurrencyFormat
import LoomCore
import LoomUI
import LoomTelegram

import LoomTelegramAPI

func walletParseRecipient(_ value: String) -> LoomTransferLink { LoomTransferLink(value) }

enum WalletSendAmountSource: Equatable {
    case manual
    case transferLink
}

@available(macOS 10.15, *)
struct WalletSendState: Equatable {
    var amount: Int64 = 0
    var comment: String? = nil
    var isCommentPublic: Bool = false
    var isSending: Bool = false
    var revision: Int = 0
    var balance: Int64? = nil
    var isLoading: Bool = true
    var isResolvingSigningAccess: Bool = false
    var gaslessInfo: WalletGaslessInfo? = nil
    var gaslessMinAmount: Int64 = 0
    var minimumAmount: Int64 = 0
    var walletPhase: WalletContext.Phase? = nil
    var walletAddress: String? = nil
    var amountSource: WalletSendAmountSource = .manual
    var currency: WalletContext.FiatCurrency = .usd
    var rate: Double? = nil
    var selectedPeer: EnginePeer? = nil
    var isPeerMode: Bool {
        return selectedPeer != nil
    }
    var resolved: WalletContext.ResolvedTransferRecipient? = nil
    var recipientPublicKey: Data? = nil
    var isResolving: Bool = false
    var feeEstimate: WalletSendFeeEstimate? = nil
    var isEstimatingFee: Bool = false
    var linkedPeer: WalletSendLinkedPeer? = nil
}

struct WalletSendLinkedPeer: Equatable {
    let address: String
    let peer: EnginePeer
}

@available(macOS 10.15, *)
func walletSendRecipientAddress(_ value: String) -> String? {
    return WalletContext.transferAddress(from: value, preserveBounce: true)
}

@available(macOS 10.15, *)
func walletSendPeerPublicKey(address: String, peerAddress: String, publicKey: Data?) -> Data? {
    guard let account = WalletContext.transferAddress(from: address), account == WalletContext.transferAddress(from: peerAddress) else {
        return nil
    }
    return publicKey
}

@available(macOS 10.15, *)
func walletSendLinkedPeer(_ state: WalletSendState) -> EnginePeer? {
    guard !state.isPeerMode, !state.isResolving, let resolved = state.resolved, let linkedPeer = state.linkedPeer, linkedPeer.address == resolved.address else {
        return nil
    }
    return linkedPeer.peer
}

@available(macOS 10.15, *)
func walletSendCanOpenRecipientChat(_ state: WalletSendState) -> Bool {
    return !state.isSending && !state.isResolvingSigningAccess
}

@available(macOS 10.15, *)
func walletSendIsSelfTransfer(_ state: WalletSendState) -> Bool {
    guard let resolved = state.resolved else {
        return false
    }
    return WalletContext.isSelfTransfer(recipient: resolved.address, walletAddress: state.walletAddress)
}

@available(macOS 10.15, *)
func walletSendFeesAreCovered(_ state: WalletSendState, amount: Int64) -> Bool {
    guard !walletSendIsSelfTransfer(state) else {
        return false
    }
    return WalletContext.isGaslessEligible(amount: amount, gaslessInfo: state.gaslessInfo, minimumAmount: state.gaslessMinAmount)
}

@available(macOS 10.15, *)
func walletShouldSendAll(_ state: WalletSendState) -> Bool {
    guard state.amountSource == .manual, state.amount > 0, let balance = state.balance else {
        return false
    }
    return state.amount == balance && !walletSendFeesAreCovered(state, amount: state.amount)
}

@available(macOS 10.15, *)
struct WalletSendFeeRequest: Equatable {
    let walletAddress: String
    let walletPublicKey: String
    let address: String
    let comment: WalletContext.TransferFeeComment
}

@available(macOS 10.15, *)
struct WalletSendFeeEstimate: Equatable {
    let request: WalletSendFeeRequest
    let fee: Int64?
    var error: WalletContext.WalletError? = nil
}

@available(macOS 10.15, *)
enum WalletSendFeeReadiness: Equatable {
    case estimating
    case ready(Int64)
    case failed(WalletContext.WalletError)
    case changed
}

@available(macOS 10.15, *)
func walletSendFeeRequest(_ state: WalletSendState) -> WalletSendFeeRequest? {
    guard case let .wallet(info) = state.walletPhase, let resolved = state.resolved, !resolved.address.isEmpty else {
        return nil
    }
    let comment: WalletContext.TransferFeeComment
    if let text = walletTransactionComment(state.comment) {
        comment = state.isPeerMode && !state.isCommentPublic ? .encrypted : .plainText(byteCount: text.utf8.count)
    } else {
        comment = .none
    }
    return WalletSendFeeRequest(walletAddress: info.address, walletPublicKey: info.publicKey, address: resolved.address, comment: comment)
}

@available(macOS 10.15, *)
func walletSendFeeReadiness(_ state: WalletSendState, request: WalletSendFeeRequest) -> WalletSendFeeReadiness {
    guard walletSendFeeRequest(state) == request else {
        return .changed
    }
    guard let estimate = state.feeEstimate, estimate.request == request else {
        return .estimating
    }
    if let fee = estimate.fee {
        return .ready(fee)
    }
    return .failed(estimate.error ?? .previewFailed)
}

@available(macOS 10.15, *)
func walletSendInitialFee(_ state: WalletSendState) -> Int64? {
    guard let request = walletSendFeeRequest(state), let estimate = state.feeEstimate, estimate.request == request else {
        return nil
    }
    return estimate.fee
}

@available(macOS 10.15, *)
func walletSendRecipientIsLoading(_ state: WalletSendState) -> Bool {
    return state.isPeerMode && state.resolved == nil && state.isResolving
}

@available(macOS 10.15, *)
func walletSendStateForRestoreRetry(_ state: WalletSendState) -> WalletSendState {
    var state = state
    state.isResolvingSigningAccess = false
    return state
}

@available(macOS 10.15, *)
func walletCanSend(_ state: WalletSendState) -> Bool {
    guard state.amount > 0, !state.isResolvingSigningAccess, !state.isSending else {
        return false
    }
    guard !state.isLoading, let balance = state.balance, state.amount <= balance else {
        return false
    }
    return state.resolved != nil
}

@available(macOS 10.15, *)
func walletOpenRecipientChat(environment: WalletUIEnvironment, window: Window, peerId: PeerId) -> () -> Void {
    return {
        LoomModals.closeAll(in: window)
        environment.openChat(peerId)
    }
}

@available(macOS 10.15, *)
func showWalletSendMoney(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, peer: Peer) {
    showWalletSendMoney(context: context, environment: environment, walletContext: walletContext, peer: peer, analyticsContext: Analytics.shared.unresolvedContext())
}

@available(macOS 10.15, *)
public func showWalletSendMoney(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, peer: Peer, analyticsContext: AnalyticsContext) {
    let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peer.id, inherited: analyticsContext)
    let presentation = analyticsContext.beginPresentation()
    let completed = walletOpenRecipientChat(environment: environment, window: context.window, peerId: peer.id)
    let success = {
        let presentation = analyticsContext.beginPresentation()
        withExtendedLifetime(presentation) { completed() }
    }
    guard let controller = LoomScreens.modal("wallet.send", context: context, native: ["wallet": walletContext, "environment": environment, "peer": peer, "completed": success]) else {
        presentation.end()
        return
    }
    controller.attachWalletAnalytics(analyticsContext, presentation: presentation)
    LoomScreens.present(controller, for: context.window)
}

@available(macOS 10.15, *)
func submitWalletTransferDetached(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, prepared: WalletContext.PreparedTransfer, window: Window, recipientName: String?, recipientPeerId: PeerId? = nil, session: PasscodeSession? = nil, showTransferSuccess: Bool = true, submitted: @escaping () -> Void = {}, failed: @escaping () -> Void = {}) {
    submitWalletTransferDetached(context: context, environment: environment, walletContext: walletContext, prepared: prepared, window: window, recipientName: recipientName, recipientPeerId: recipientPeerId, session: session, showTransferSuccess: showTransferSuccess, submitted: submitted, failed: failed, analyticsContext: Analytics.shared.unresolvedContext())
}

@available(macOS 10.15, *)
func submitWalletTransferDetached(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, prepared: WalletContext.PreparedTransfer, window: Window, recipientName: String?, recipientPeerId: PeerId? = nil, session: PasscodeSession? = nil, showTransferSuccess: Bool = true, submitted: @escaping () -> Void = {}, failed: @escaping () -> Void = {}, analyticsContext: AnalyticsContext) {
    let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: recipientPeerId ?? context.peerId, inherited: analyticsContext)
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    let submission = WalletUIHooks.shared?.submit(walletContext, prepared, recipientPeerId, session) ?? .fail(.unavailable)
    let collectible = showTransferSuccess && prepared.collectible != nil
    let destination = prepared.recipient
    watchWalletSubmission(analyticsContext, environment, window, submission, submitted: submitted, released: { session?.invalidate() }, confirmed: {
        guard collectible, let base = InputDataUIHooks.shared.loomEnvironment(theme) else { return }
        let address = WalletContext.transferAddress(from: destination, preserveBounce: true) ?? destination
        let recipient = Value.record(["name": recipientName.map(Value.string) ?? .null, "address": .string(address)])
        let feedbackPresentation = recipientPeerId.map { _ in analyticsContext.beginPresentation() }
        var answer = Value.null
        LoomScreens.notice(.bundled(id: "wallet.transaction.notice", bundle: .module), environment: base, account: environment.account, event: "toast", arguments: [.string("collectibleSent"), recipient, .bool(recipientPeerId != nil)], for: window, onResult: { answer = $0 }, onClose: {
            withExtendedLifetime(feedbackPresentation) {
                guard answer.asString != nil, let recipientPeerId else { return }
                LoomModals.closeAll(in: window)
                environment.openChat(recipientPeerId)
            }
        })
    }, failed: { error in
        session?.invalidate()
        showWalletErrorNotice("sendFailed", error, environment: environment, for: window)
        failed()
    })
}

@available(macOS 10.15, *)
private func watchWalletSubmission(_ analytics: AnalyticsContext, _ environment: WalletUIEnvironment, _ window: Window,
                                   _ submission: Signal<LoomTransferEvent, WalletContext.WalletError>,
                                   submitted: @escaping () -> Void = {}, released: @escaping () -> Void = {},
                                   confirmed: @escaping () -> Void = {}, failed: @escaping (WalletContext.WalletError) -> Void) {
    var dismiss: (() -> Void)?
    _ = analytics.preservingPresentation(submission).startStandalone(next: { event in
        switch event {
        case .submitted: submitted()
        case .released: released()
        case .walletChanged, .confirmed:
            dismiss?()
            dismiss = nil
            if event == .confirmed { confirmed() }
        case .uncertain:
            dismiss?()
            if case let .record(notice) = walletNoticeRecord("question", ["transferPending", .record([:])]) {
                dismiss = environment.presentDismissableAlert(window: window, header: notice["title"]?.text, text: notice["text"]?.text, ok: notice["ok"]?.text ?? "")
            }
        }
    }, error: failed)
}

@available(macOS 10.15, *)
public final class WalletSendSession {
    let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    public let walletContext: WalletContext
    let transferAnimation: WalletSendTransferAnimation?
    let transferAnimationWillStart: ((String) -> Void)?
    let completed: (() -> Void)?
    public let staking: Bool
    weak var signing: WalletSigning?

    private let actionsDisposable = DisposableSet()
    private let signingAccessDisposable = MetaDisposable()
    private let feeEstimateDisposable = MetaDisposable()
    private let sendDisposable = MetaDisposable()
    private var transferLaunch: ((Bool) -> Void)?
    private var transferPreparation: (() -> Void)?
    private let restoreAuthorization: WalletFlowAuthorization

    let statePromise: ValuePromise<WalletSendState>
    let stateValue: Atomic<WalletSendState>
    private var lockedPeerPublicKey: (address: String, publicKey: Data)?

    weak var modal: LoomScreenModal?
    weak var screen: LoomScreenController?
    let avatars: any FeaturePeerAvatarSource
    let visuals = WalletSendVisuals()

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, initialAddress: String?, initialRecipientPublicKey: Data?, peer: Peer?, initialAmount: Int64?, initialComment: String?, transferAnimation: WalletSendTransferAnimation?, transferAnimationWillStart: ((String) -> Void)?, completed: (() -> Void)?, staking: Bool) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        let avatars = FeaturePeerAvatars.make(account: context.account, fallback: nil)
        avatars.loadsPlaceholdersSynchronously = true
        self.avatars = avatars
        self.transferAnimation = transferAnimation
        self.transferAnimationWillStart = transferAnimationWillStart
        self.completed = completed
        self.staking = staking
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)

        var initialState = WalletSendState()
        initialState.selectedPeer = peer.map(EnginePeer.init)
        if let initialAmount, initialAmount > 0 {
            initialState.amount = initialAmount
            initialState.amountSource = .transferLink
        }
        if let initialAddress, !initialAddress.isEmpty {
            let parsed = walletParseRecipient(initialAddress)
            if let amount = parsed.amount {
                initialState.amount = amount
                initialState.amountSource = .transferLink
            }
            initialState.comment = parsed.comment ?? initialComment
            if let address = walletSendRecipientAddress(parsed.address) {
                initialState.resolved = WalletContext.ResolvedTransferRecipient(address: address, displayName: peer.map { environment.peerTitle($0, compact: true) })
                if let initialRecipientPublicKey, !initialRecipientPublicKey.isEmpty {
                    initialState.recipientPublicKey = initialRecipientPublicKey
                    self.lockedPeerPublicKey = (address, initialRecipientPublicKey)
                }
            }
        }
        initialState.isResolving = peer != nil && initialState.resolved == nil
        self.statePromise = ValuePromise(initialState, ignoreRepeated: true)
        self.stateValue = Atomic(value: initialState)

        actionsDisposable.add(signingAccessDisposable)
        actionsDisposable.add(feeEstimateDisposable)
        actionsDisposable.add(sendDisposable)

    }

    public var register: ((WalletContext.WalletInfo, PeerId, LoomTransferOrder, Data?) -> Signal<(String, Signal<LoomTransferEvent, WalletContext.WalletError>), WalletContext.WalletError>)?
    private var quote: ((String, WalletContext.TransferFeeComment) -> Signal<Int64, WalletContext.WalletError>)?
    public var peerId: PeerId? { stateValue.with { $0.selectedPeer?.id } }
    public var address: String? { stateValue.with { $0.resolved?.address } }
    public var locked: Bool { lockedPeerPublicKey != nil }

    public func connect(_ quote: @escaping (String, WalletContext.TransferFeeComment) -> Signal<Int64, WalletContext.WalletError>) {
        guard self.quote == nil else { return }
        self.quote = quote
        if !staking { observeFeeRequest() }
    }

    deinit {
        restoreAuthorization.end()
        actionsDisposable.dispose()
    }

    var window: Window {
        return walletUIWindow(context, screen ?? modal)
    }

    var analyticsContext: AnalyticsContext {
        return screen?.analyticsContext ?? modal?.analyticsContext ?? Analytics.shared.unresolvedContext()
    }

    func updateState(_ mutate: (inout WalletSendState) -> Void) {
        statePromise.set(stateValue.modify { current in
            var updated = current
            mutate(&updated)
            return updated
        })
    }

    public var draftInput: (amount: Int64, revision: Int, comment: String?, loading: Bool, resolving: Bool, authorizing: Bool, sending: Bool) {
        stateValue.with { ($0.amount, $0.revision, $0.comment, $0.isLoading, $0.isResolving, $0.isResolvingSigningAccess, $0.isSending) }
    }

    public var feeInput: (requested: Bool, matches: Bool?, fee: Int64?, quota: WalletGaslessInfo?) {
        stateValue.with { state in
            let request = walletSendFeeRequest(state)
            return (request != nil, state.feeEstimate.map { $0.request == request }, state.feeEstimate?.fee, state.gaslessInfo)
        }
    }

    public var draftAppearance: (peer: EnginePeer?, title: String, family: String, scale: Double, digits: Int, time: Double) {
        let state = stateValue.with { $0 }
        let peer = state.selectedPeer ?? walletSendLinkedPeer(state)
        let title = peer.map { environment.peerTitle($0._asPeer(), compact: false) } ?? ""
        return (peer, title, theme.fonts.id, Double(Platform.current.screens.main?.backingScaleFactor ?? 2), currencyDecimalDigits(state.currency.code), ProcessInfo.processInfo.systemUptime)
    }

    public func subscribe(_ update: @escaping () -> Void) -> () -> Void {
        let disposable = combineLatest(queue: .mainQueue(), statePromise.get(), appearanceSignal).start(next: { [weak self] state, _ in
            guard let self else { return }
            if let peer = state.selectedPeer ?? walletSendLinkedPeer(state) { self.avatars.update([peer._asPeer()]) }
            update()
        })
        return { disposable.dispose() }
    }

    private func presentChild(_ id: String, _ analyticsContext: AnalyticsContext, _ targetWindow: Window, state: [String: Value] = [:], native: [String: Any] = [:], source: LoomModalSource = .automatic, onResult: ((Value) -> Void)? = nil) {
        let presentation = analyticsContext.beginPresentation()
        guard let controller = LoomScreens.modal(id, context: context, state: state, native: native, onResult: onResult) else {
            presentation.end()
            return
        }
        controller.attachWalletAnalytics(analyticsContext, presentation: presentation)
        LoomScreens.present(controller, for: targetWindow, source: source)
    }

    private func applyResolvedAddress(_ address: String, displayName: String?) {
        let lockedPeerPublicKey = self.lockedPeerPublicKey
        updateState {
            $0.resolved = WalletContext.ResolvedTransferRecipient(address: address, displayName: displayName)
            if let lockedPeerPublicKey, lockedPeerPublicKey.address == address {
                $0.recipientPublicKey = lockedPeerPublicKey.publicKey
            }
            $0.isResolving = false
        }
    }

    public func link(_ peer: EnginePeer, address: String) {
        walletContext.rememberWalletPeer(peer, address: address)
        updateState { $0.linkedPeer = WalletSendLinkedPeer(address: address, peer: peer) }
    }

    private func startFeeEstimate(_ request: WalletSendFeeRequest) {
        updateState {
            $0.isEstimatingFee = true
            if $0.feeEstimate?.request == request {
                $0.feeEstimate = nil
            }
        }
        guard let quote else { return }
        let estimate = quote(request.address, request.comment)
        |> map { WalletSendFeeEstimate(request: request, fee: $0) }
        |> `catch` { error in
            Signal<WalletSendFeeEstimate, NoError>.single(WalletSendFeeEstimate(request: request, fee: nil, error: error))
        }
        feeEstimateDisposable.set((estimate
        |> deliverOnMainQueue).start(next: { [weak self] estimate in
            self?.updateState {
                $0.feeEstimate = estimate
                $0.isEstimatingFee = false
            }
        }))
    }

    private func observeFeeRequest() {
        actionsDisposable.add((statePromise.get()
        |> map { walletSendFeeRequest($0) }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] request in
            guard let self else { return }
            guard let request else {
                self.feeEstimateDisposable.set(nil)
                self.updateState { $0.isEstimatingFee = false }
                return
            }
            guard self.stateValue.with({ $0.feeEstimate?.request }) != request else {
                return
            }
            self.startFeeEstimate(request)
        }))
    }

    public func configure(_ config: WalletConfiguration) {
        updateState {
            $0.gaslessMinAmount = config.transferGaslessMinAmount
            $0.minimumAmount = config.transferMinAmount
        }
    }

    public func receive(_ walletState: WalletContext.State) {
        if case let .wallet(previousInfo) = self.stateValue.with({ $0.walletPhase }) {
            switch walletState.phase {
            case let .wallet(info) where previousInfo.address == info.address && previousInfo.publicKey == info.publicKey:
                break
            default:
                self.abandonRestoration()
            }
        }
        self.updateState { current in
            current.walletPhase = walletState.phase
            current.walletAddress = walletState.walletAddress
            current.balance = walletState.balance.currentValue
            if case .stale = walletState.gaslessInfo {
                current.gaslessInfo = nil
            } else {
                current.gaslessInfo = walletState.gaslessInfo.currentValue
            }
            let ownPreparation = current.isEstimatingFee && walletState.activeOperation == .preparingTransfer
            let hasWallet = walletState.phase.walletInfo != nil
            switch walletState.balance {
            case .loading:
                current.isLoading = !hasWallet || walletState.balance.currentValue == nil || (walletState.activeOperation != nil && !ownPreparation)
            default:
                current.isLoading = !hasWallet || (walletState.activeOperation != nil && !ownPreparation)
            }
            current.currency = walletState.fiat.selectedCurrency
            if let rate = walletState.fiat.selectedRate, rate.unitsPerGram.isFinite, rate.unitsPerGram > 0 {
                current.rate = rate.unitsPerGram
            } else {
                current.rate = nil
            }
        }
    }

    public func resolve(_ address: String?, publicKey: Data?) {
        guard let peer = stateValue.with({ $0.selectedPeer }) else { return }
        if let current = self.address {
            if let address { walletContext.rememberWalletPeer(peer, address: address) }
            if locked { return }
            updateState { state in
                if let address {
                    if let key = walletSendPeerPublicKey(address: current, peerAddress: address, publicKey: publicKey) { state.recipientPublicKey = key }
                } else { state.resolved = nil }
            }
        } else if let address, let resolved = walletSendRecipientAddress(address) {
            walletContext.rememberWalletPeer(peer, address: resolved)
            if let publicKey, !publicKey.isEmpty { lockedPeerPublicKey = (resolved, publicKey) }
            applyResolvedAddress(resolved, displayName: environment.peerTitle(peer._asPeer(), compact: true))
        } else {
            updateState { $0.isResolving = false }
        }
    }

    public func dismiss() { closeWithoutConfirmation(animationType: .common) }
    public func refract(_ value: Value) { visuals.refractDiamond(value) }

    public func setAmount(_ amount: Int64, refresh: Bool) {
        guard signing?.busy != true, amount >= 0 else { return }
        updateState { current in
            current.amount = amount
            if refresh { current.revision += 1 } else { current.amountSource = .manual }
        }
    }

    public func deposit(anchor: String?, call: LoomCall) {
        guard case let .wallet(info) = walletContext.stateValue.phase else {
            return
        }
        let morphSource: LoomModalSource? = anchor.flatMap { id in
            guard !id.isEmpty, let view = call.origin as? LoomView else { return nil }
            return .element(id, in: view)
        }
        presentChild("wallet.receive", analyticsContext, window, state: ["address": .string(info.address)], native: ["environment": environment, "wallet": walletContext], source: morphSource ?? .automatic)
    }

    public func editComment() {
        let current = stateValue.with { $0 }
        presentChild("wallet.sendComment", analyticsContext, window, state: ["comment": .string(walletTransactionComment(current.comment) ?? ""), "isPublic": .bool(current.isCommentPublic)]) { [weak self] result in
            guard case let .record(record) = result else { return }
            self?.updateState {
                $0.comment = record["comment"]?.asString.flatMap { $0.isEmpty ? nil : $0 }
                $0.isCommentPublic = record["isPublic"]?.isTruthy == true
            }
        }
    }

    public func showRecipientInfo() {
        let state = stateValue.with { $0 }
        let recipientPeer = state.isPeerMode ? state.selectedPeer : walletSendLinkedPeer(state)
        let recipientAddress = state.resolved?.address ?? ""
        guard !walletSendRecipientIsLoading(state), !recipientAddress.isEmpty else {
            return
        }
        let canOpenPeer = walletSendCanOpenRecipientChat(state)
        let openPeer: (() -> Void)? = canOpenPeer ? recipientPeer.map { peer in
            { [weak self] in self?.openLinkedPeer(peer) }
        } : nil
        guard let base = InputDataUIHooks.shared.loomEnvironment(walletAlertPresentation) else { return }
        LoomScreens.present("wallet.recipientInfo", environment: base, account: environment.account, for: window,
                            state: ["peerId": recipientPeer.map { .string(String($0.id.toInt64())) } ?? .null, "address": .string(recipientAddress), "linksPeer": .bool(openPeer != nil)],
                            style: .alert, onResult: { if $0.asString == "openPeer" { openPeer?() } })
    }

    public func openPeer() {
        let state = stateValue.with { $0 }
        let recipientPeer = state.isPeerMode ? state.selectedPeer : walletSendLinkedPeer(state)
        guard let recipientPeer, walletSendCanOpenRecipientChat(state) else {
            return
        }
        openLinkedPeer(recipientPeer)
    }

    private func openLinkedPeer(_ linkedPeer: EnginePeer) {
        LoomModals.closeAll(in: window)
        environment.openChat(linkedPeer.id)
    }

    public func cancelSend() {
        sendDisposable.set(nil)
        transferLaunch = nil
        updateState { $0.isSending = false }
    }

    private func abandonRestoration() {
        signingAccessDisposable.set(nil)
        restoreAuthorization.end()
        updateState { $0.isResolvingSigningAccess = false }
    }

    func closeWithoutConfirmation(animationType: ModalAnimationCloseBehaviour) {
        guard let screen, modal?.currentPage === screen else { return }
        modal?.closeDirectly(animationType: animationType)
    }

    func closeAfterTransferRegistration(_ presentationId: String) {
        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            self.updateState { $0.isSending = false }
            self.closeWithoutConfirmation(animationType: .noMorph)
            self.completed?()
        }
        guard let transferAnimation else {
            finish()
            return
        }
        let launch: (Bool) -> Void = { [weak self] fly in
            guard let self, self.isFormVisible else { return }
            let walletState = self.walletContext.stateValue
            if walletState.transactions.items.contains(where: { $0.presentationId == presentationId && $0.status != .failed }) {
                #if arch(arm64)
                let source = fly ? self.visuals.takeTransferDiamond() : nil
                #else
                let source: WalletSendTransferAnimationSource? = nil
                #endif
                if !transferAnimation(presentationId, source) {
                    source?.diamond.isRenderingEnabled = false
                    source?.diamond.slot.view.removeFromSuperview()
                }
            }
            finish()
        }
        #if arch(arm64)
        transferPreparation = { [weak self] in self?.transferAnimationWillStart?(presentationId) }
        #endif
        transferLaunch = launch
        if screen?.handle("transferRegistered") != true {
            launchTransfer(fly: false)
        }
    }

    public func prepareTransfer() {
        let prepare = transferPreparation
        transferPreparation = nil
        prepare?()
    }

    public func launchTransfer(fly: Bool) {
        let launch = transferLaunch
        transferLaunch = nil
        launch?(fly)
    }

    private var isFormVisible: Bool {
        guard let screen, modal?.currentPage === screen, screen.isLoaded() else { return false }
        return screen.view.window != nil
    }

    private func sendDirectly(_ resolved: WalletContext.ResolvedTransferRecipient) {
        let analyticsContext = self.analyticsContext
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        let targetWindow = window
        let state = stateValue.with { $0 }
        let comment = walletTransactionComment(state.comment)
        let finish: (WalletContext.WalletError?) -> Void = { [weak self] error in
            guard let self else { return }
            self.updateState { $0.isSending = false }
            guard let error else {
                return
            }
            showWalletErrorNotice("transferFailed", error, environment: self.environment, for: targetWindow)
        }
        guard let register, let recipientPeerId = state.selectedPeer?.id, case let .wallet(info) = state.walletPhase, let feeRequest = walletSendFeeRequest(state) else {
            finish(.unavailable)
            return
        }
        if case .failed = walletSendFeeReadiness(state, request: feeRequest) {
            startFeeEstimate(feeRequest)
        }
        updateState { $0.isSending = true }
        let environment = self.environment
        sendDisposable.set(analyticsContext.preservingPresentation(statePromise.get()
        |> map { walletSendFeeReadiness($0, request: feeRequest) }
        |> filter { $0 != .estimating }
        |> take(1)
        |> castError(WalletContext.WalletError.self)
        |> mapToSignal { readiness -> Signal<(String, Signal<LoomTransferEvent, WalletContext.WalletError>), WalletContext.WalletError> in
            switch readiness {
            case let .ready(fee):
                let order = LoomTransferOrder(address: resolved.address, amount: state.amount, sendAll: walletShouldSendAll(state),
                                              comment: comment, encrypted: !state.isCommentPublic, estimatedFee: fee)
                return register(info, recipientPeerId, order, state.recipientPublicKey)
            case let .failed(error): return .fail(error)
            case .estimating, .changed: return .fail(.authorizationCancelled)
            }
        }
        |> deliverOnMainQueue).start(next: { [weak self] id, submission in
            guard let self else { return }
            let analytics = analyticsContext.restricting(peerId: recipientPeerId)
            watchWalletSubmission(analytics, environment, targetWindow, submission, failed: { error in
                showWalletErrorNotice("transferFailed", error, environment: environment, for: targetWindow)
            })
            self.closeAfterTransferRegistration("pending:\(id)")
        }, error: { error in
            finish(error)
        }))
    }

    public func submit() {
        let analyticsContext = self.analyticsContext
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        let state = stateValue.with { $0 }
        guard !state.isResolvingSigningAccess else {
            return
        }
        let minimum = state.minimumAmount
        if state.amount > 0 && state.amount < minimum {
            updateState { $0.minimumAmount = minimum }
            screen?.handle("minimumChanged", [.int(Int(minimum))])
            return
        }
        guard walletCanSend(state) else {
            return
        }
        guard let resolved = state.resolved else {
            return
        }
        _ = screen?.handle("openingInterrupted")
        let targetWindow = window
        let openPreview: () -> Void = { [weak self] in
            guard let self else { return }
            let presentation = analyticsContext.beginPresentation()
            defer { withExtendedLifetime(presentation) {} }
            let current = self.stateValue.with { $0 }
            guard !current.isPeerMode else {
                self.sendDirectly(resolved)
                return
            }
            self.closeWithoutConfirmation(animationType: .common)
            let subject = WalletTransactionSubject.preview(address: resolved.address, amount: current.amount, sendAll: walletShouldSendAll(current), comment: current.comment, initialFee: walletSendInitialFee(current))
            self.presentChild("wallet.transaction", analyticsContext, targetWindow, native: ["environment": self.environment, "wallet": self.walletContext, "subject": subject, "animation": self.transferAnimation as Any])
        }
        let setResolvingSigningAccess: (Bool) -> Void = { [weak self] value in
            self?.updateState { $0.isResolvingSigningAccess = value }
        }
        switch walletContext.stateValue.phase {
        case let .wallet(info) where info.canSign:
            abandonRestoration()
            openPreview()
        case let .wallet(info) where info.canExportPhrase:
            setResolvingSigningAccess(true)
            let restorationPresentation = analyticsContext.beginPresentation()
            let restoration = walletRestoreSigningAccess(context: context, environment: environment, window: targetWindow, walletContext: walletContext, authorization: restoreAuthorization, retry: { [weak self] in
                let delivery = analyticsContext.beginPresentation()
                withExtendedLifetime(delivery) {
                    self?.updateState { $0 = walletSendStateForRestoreRetry($0) }
                    self?.submit()
                }
            }, next: {
                let delivery = analyticsContext.beginPresentation()
                withExtendedLifetime(delivery) {
                    setResolvingSigningAccess(false)
                    openPreview()
                }
            }, failed: {
                let delivery = analyticsContext.beginPresentation()
                withExtendedLifetime(delivery) { setResolvingSigningAccess(false) }
            })
            signingAccessDisposable.set(ActionDisposable {
                restoration.dispose()
                restorationPresentation.end()
            })
        case .wallet:
            presentChild("wallet.import", analyticsContext, targetWindow, native: ["wallet": walletContext, "mode": WalletImportMode.enterRecoveryPhrase]) { if $0 == "imported" { openPreview() } }
        default:
            _ = screen?.handle("stillSyncing")
        }
    }

    static func make(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, initialAddress: String?, initialRecipientPublicKey: Data?, peer: Peer?, initialAmount: Int64?, initialComment: String?, transferAnimation: WalletSendTransferAnimation?, transferAnimationWillStart: ((String) -> Void)?, completed: (() -> Void)?, staking: Bool = false) -> (libraries: LoomLibraries, images: LoomImageSource, media: LoomNativeControlFactory, bind: (LoomScreenController, LoomScreenModal) -> Void) {
        let libraries = LoomLibraries([LoomTelegramLibraries.walletAmount])
        _ = WalletCardAssets.shadersRegistered
        let session = WalletSendSession(context: context, environment: environment, walletContext: walletContext, initialAddress: initialAddress, initialRecipientPublicKey: initialRecipientPublicKey, peer: peer, initialAmount: initialAmount, initialComment: initialComment, transferAnimation: transferAnimation, transferAnimationWillStart: transferAnimationWillStart, completed: completed, staking: staking)

        libraries.bindAction("walletAmount.spinDiamond") { (velocity: Double, decay: Double, _: LoomCall) in
            session.visuals.spinDiamond(velocity, decay: decay)
        }

        let media: LoomNativeControlFactory = { element, _ in
            session.visuals.makeControl(element)
        }
        let bind: (LoomScreenController, LoomScreenModal) -> Void = { [weak session] screen, modal in
            guard let session else { return }
            _ = screen.hostObject("transferDraft") { session }
            session.modal = modal
            session.screen = screen
            session.visuals.bind(screen)
            if staking {
                session.signing = screen.hostObject("walletSigning") {
                    WalletSigning(context: context, environment: environment, wallet: walletContext, window: { [weak session] in session?.window ?? context.window },
                                  registered: { [weak session] in session?.closeAfterTransferRegistration($0) })
                }
            }
        }

        return (libraries, session.avatars, media, bind)
    }
}
