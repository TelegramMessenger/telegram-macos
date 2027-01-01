import Foundation
import ChatModeTypes
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramContext
import TelegramTheme
import TelegramLinks
import TelegramUtils
import FeatureNavigation
import InputDataUI
import WalletContext
import WalletRules
import PasscodeCore
import AppAnalytics
import CurrencyFormat
import LoomCore
import LoomUI
import LoomTelegram

import LoomTelegramAPI

func walletParseRecipient(_ value: String) -> LoomTransferLink { LoomTransferLink(value) }

@available(macOS 10.15, *)
struct WalletSendState: Equatable, WalletSendDraft {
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
    var feeEstimate: WalletSendFeeEstimate<WalletContext.WalletError>? = nil
    var isEstimatingFee: Bool = false
    var linkedPeer: WalletSendLinkedPeer<EnginePeer>? = nil
}

@available(macOS 10.15, *)
extension WalletSendState {
    var recipientAddress: String? {
        return resolved?.address
    }

    var sender: WalletSendSender? {
        guard case let .wallet(info) = walletPhase else {
            return nil
        }
        return WalletSendSender(address: info.address, publicKey: info.publicKey)
    }

    var isSelfTransfer: Bool {
        guard let resolved else {
            return false
        }
        return WalletContext.isSelfTransfer(recipient: resolved.address, walletAddress: walletAddress)
    }

    func quotaCoversFees(amount: Int64) -> Bool {
        return WalletContext.isGaslessEligible(amount: amount, gaslessInfo: gaslessInfo, minimumAmount: gaslessMinAmount)
    }
}

@available(macOS 10.15, *)
extension WalletContext.WalletError: WalletApprovalFailure {
    package var isCancellation: Bool {
        return self == .authorizationCancelled
    }
}

@available(macOS 10.15, *)
private extension WalletContext.TransferFeeComment {
    init(_ comment: WalletSendFeeComment) {
        switch comment {
        case .none: self = .none
        case let .plainText(byteCount): self = .plainText(byteCount: byteCount)
        case .encrypted: self = .encrypted
        }
    }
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
func walletOpenRecipientChat(context: any AccountContextProtocol, window: PlatformWindow, peerId: EnginePeer.Id) -> () -> Void {
    return {
        LoomModals.closeAll(in: window)
        context.pushChat(peerId)
    }
}

@available(macOS 10.15, *)
public extension WalletContext {
    func openGramsLink(_ request: ParsedSendGramsLink, context: any AccountContextProtocol, window: PlatformWindow,
                       pending: (Signal<EnginePeer?, NoError>) -> Signal<EnginePeer?, NoError>) {
        switch request {
        case .invalid: LoomAppUI.toast(L.inAppLinks.invalidWalletLink, for: window)
        case .wallet, .staking:
            showWallet(context: context, walletContext: self, for: window, opensStaking: request == .staking)
        case let .send(recipient, amount):
            switch stateValue.phase {
            case .empty, .creating, .failed:
                showWallet(context: context, walletContext: self, for: window)
                return
            case .restoring, .wallet: break
            }
            let initial = amount.map { Value.int(Int($0)) } ?? .null
            switch recipient {
            case let .address(address):
                LoomScreens.present(WalletLoomScreens.transferScreen(address), context: context, state: ["initialAddress": .string(address), "initialAmount": initial], native: ["wallet": self], window: window)
            case let .username(username):
                _ = pending(namedPeer(username, context: context) |> take(1)).start(next: { peer in
                    guard case let .user(user)? = peer else { LoomAppUI.toast(L.alert.userDoesntExists, for: window); return }
                    let completed = walletOpenRecipientChat(context: context, window: window, peerId: user.id)
                    LoomScreens.present("wallet.send", context: context, state: ["initialAmount": initial], native: ["wallet": self, "peer": EnginePeer.user(user), "completed": completed], window: window)
                })
            }
        }
    }
}

@available(macOS 10.15, *)
func showWalletSendMoney(context: any AccountContextProtocol, walletContext: WalletContext, peer: EnginePeer) {
    showWalletSendMoney(context: context, walletContext: walletContext, peer: peer, analyticsContext: Analytics.shared.unresolvedContext())
}

@available(macOS 10.15, *)
public func showWalletSendMoney(context: any AccountContextProtocol, walletContext: WalletContext, peer: EnginePeer, analyticsContext: AnalyticsContext) {
    let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: peer.id, inherited: analyticsContext)
    let presentation = analyticsContext.beginPresentation()
    let completed = walletOpenRecipientChat(context: context, window: context.window, peerId: peer.id)
    let success = {
        let presentation = analyticsContext.beginPresentation()
        withExtendedLifetime(presentation) { completed() }
    }
    guard let controller = LoomScreens.modal("wallet.send", context: context, native: ["wallet": walletContext, "peer": peer, "completed": success]) else {
        presentation.end()
        return
    }
    controller.attachWalletAnalytics(analyticsContext, presentation: presentation)
    LoomScreens.present(controller, for: context.window)
}

@available(macOS 10.15, *)
func submitWalletTransferDetached(context: any AccountContextProtocol, walletContext: WalletContext, prepared: WalletContext.PreparedTransfer, window: PlatformWindow, recipientName: String?, recipientPeerId: EnginePeer.Id? = nil, session: PasscodeSession? = nil, showTransferSuccess: Bool = true, submitted: @escaping () -> Void = {}, failed: @escaping () -> Void = {}) {
    submitWalletTransferDetached(context: context, walletContext: walletContext, prepared: prepared, window: window, recipientName: recipientName, recipientPeerId: recipientPeerId, session: session, showTransferSuccess: showTransferSuccess, submitted: submitted, failed: failed, analyticsContext: Analytics.shared.unresolvedContext())
}

@available(macOS 10.15, *)
func submitWalletTransferDetached(context: any AccountContextProtocol, walletContext: WalletContext, prepared: WalletContext.PreparedTransfer, window: PlatformWindow, recipientName: String?, recipientPeerId: EnginePeer.Id? = nil, session: PasscodeSession? = nil, showTransferSuccess: Bool = true, submitted: @escaping () -> Void = {}, failed: @escaping () -> Void = {}, analyticsContext: AnalyticsContext) {
    let analyticsContext = Analytics.shared.captureContext(engine: context.engine, peerId: recipientPeerId ?? context.peerId, inherited: analyticsContext)
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    let submission = LoomAppDataAccountBackend.submitTransfer(walletContext, prepared, recipientPeerId, session)
    let collectible = showTransferSuccess && prepared.collectible != nil
    let destination = prepared.recipient
    watchWalletSubmission(analyticsContext, window, submission, submitted: submitted, released: { session?.invalidate() }, confirmed: {
        guard collectible, let base = InputDataUIHooks.loomEnvironment(theme) else { return }
        let address = WalletContext.transferAddress(from: destination, preserveBounce: true) ?? destination
        let recipient = Value.record(["name": recipientName.map(Value.string) ?? .null, "address": .string(address)])
        let feedbackPresentation = recipientPeerId.map { _ in analyticsContext.beginPresentation() }
        var answer = Value.null
        LoomScreens.notice(.bundled(id: "wallet.transaction.notice", bundle: .module), environment: base, account: context, event: "toast", arguments: [.string("collectibleSent"), recipient, .bool(recipientPeerId != nil)], for: window, onResult: { answer = $0 }, onClose: {
            withExtendedLifetime(feedbackPresentation) {
                guard answer.asString != nil, let recipientPeerId else { return }
                LoomModals.closeAll(in: window)
                context.pushChat(recipientPeerId)
            }
        })
    }, failed: { error in
        session?.invalidate()
        showWalletErrorNotice("sendFailed", error, context: context, for: window)
        failed()
    })
}

@available(macOS 10.15, *)
private func watchWalletSubmission(_ analytics: AnalyticsContext, _ window: PlatformWindow,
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
                let question = LoomQuestion()
                LoomAppUI.ask(notice["text"]?.text ?? "", title: notice["title"]?.text, ok: notice["ok"]?.text, single: true, palette: "wallet", question: question, for: window)
                dismiss = question.dismiss
            }
        }
    }, error: failed)
}

@available(macOS 10.15, *)
public final class WalletSendSession: LoomBoundLibrary {
    private weak var parent: LoomScreenModal?
    let context: any AccountContextProtocol
    public let walletContext: WalletContext
    let transferAnimation: WalletSendTransferAnimation?
    let transferAnimationWillStart: ((String) -> Void)?
    let completed: (() -> Void)?
    let staking: Bool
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
    let avatars: any LoomPeerAvatarSource
    let hero: WalletAmountHeroLoom

    public init?(_ arguments: LoomScreenArguments) {
        guard let (context, walletContext) = arguments.walletServices else { return nil }
        let peer: EnginePeer? = arguments.native("peer"), initialRecipientPublicKey: Data? = arguments.native("publicKey")
        parent = arguments.native("parent")
        hero = WalletAmountHeroLoom(arguments)
        self.context = context
        self.walletContext = walletContext
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: nil)
        avatars.loadsPlaceholdersSynchronously = true
        self.avatars = avatars
        transferAnimation = arguments.native("animation")
        transferAnimationWillStart = arguments.native("willStart")
        completed = arguments.native("completed")
        staking = arguments.state["stakingMode"]?.asString != nil
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)

        var initialState = WalletSendState()
        initialState.selectedPeer = peer
        if let initialAmount = arguments.state["initialAmount"]?.asInt, initialAmount > 0 {
            initialState.amount = Int64(initialAmount)
            initialState.amountSource = .transferLink
        }
        if let initialAddress = arguments.state["initialAddress"]?.asString, !initialAddress.isEmpty {
            let parsed = walletParseRecipient(initialAddress)
            if let amount = parsed.amount {
                initialState.amount = amount
                initialState.amountSource = .transferLink
            }
            initialState.comment = parsed.comment ?? arguments.state["initialComment"]?.asString
            if let address = walletSendRecipientAddress(parsed.address) {
                initialState.resolved = WalletContext.ResolvedTransferRecipient(address: address, displayName: peer.map { $0._asPeer().compactDisplayTitle })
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

    private var estimatesFees = false
    var address: String? { stateValue.with { $0.resolved?.address } }
    var locked: Bool { lockedPeerPublicKey != nil }

    func startFeeEstimates() {
        guard !estimatesFees else { return }
        estimatesFees = true
        if !staking { observeFeeRequest() }
    }

    deinit {
        restoreAuthorization.end()
        actionsDisposable.dispose()
    }

    var window: PlatformWindow {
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

    func subscribe(_ update: @escaping () -> Void) -> () -> Void {
        let disposable = combineLatest(queue: .mainQueue(), statePromise.get(), appearanceSignal).start(next: { [weak self] state, _ in
            guard let self else { return }
            if let peer = state.selectedPeer ?? walletSendLinkedPeer(state) { self.avatars.update([peer._asPeer()]) }
            update()
        })
        return { disposable.dispose() }
    }

    private func presentChild(_ id: String, _ analyticsContext: AnalyticsContext, _ targetWindow: PlatformWindow, state: [String: Value] = [:], native: [String: Any] = [:], source: LoomModalSource = .automatic, onResult: ((Value) -> Void)? = nil) {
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

    func link(_ peer: EnginePeer, address: String) {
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
        let wallet = walletContext
        let ready = wallet.state |> filter { $0.activeOperation == nil } |> take(1) |> castError(WalletContext.WalletError.self)
        let estimate = Signal<Int64, WalletContext.WalletError>.complete() |> delay(0.4, queue: .mainQueue())
        |> then(ready |> mapToSignal { _ in wallet.estimateTransferFee(address: request.address, comment: WalletContext.TransferFeeComment(request.comment)) |> map { $0.fee } })
        |> map { WalletSendFeeEstimate<WalletContext.WalletError>(request: request, fee: $0) }
        |> `catch` { error in
            Signal<WalletSendFeeEstimate<WalletContext.WalletError>, NoError>.single(WalletSendFeeEstimate(request: request, fee: nil, error: error))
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

    func configure(_ config: WalletConfiguration) {
        updateState {
            $0.gaslessMinAmount = config.transferGaslessMinAmount
            $0.minimumAmount = config.transferMinAmount
        }
    }

    func receive(_ walletState: WalletContext.State) {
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

    func resolve(_ address: String?, publicKey: Data?) {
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
            applyResolvedAddress(resolved, displayName: peer._asPeer().compactDisplayTitle)
        } else {
            updateState { $0.isResolving = false }
        }
    }

    func perform(_ request: LoomActionRequest) {
        switch request.fields {
        case .setTransferAmount(let nanograms, let refresh): if let value = Value.double(nanograms).asInt { setAmount(Int64(value), refresh: refresh) }
        case .submitTransfer: submit()
        case .transferComment: editComment()
        case .transferDetails: showRecipientInfo()
        case .transferPeer: openPeer()
        case .cancelTransfer: cancelSend()
        case .dismissTransfer: closeWithoutConfirmation(animationType: .common)
        case .prepareTransfer: prepareTransfer()
        case .launchTransfer(let fly): launchTransfer(fly: fly)
        default: break
        }
    }

    func setAmount(_ amount: Int64, refresh: Bool) {
        guard signing?.busy != true, amount >= 0 else { return }
        updateState { current in
            current.amount = amount
            if refresh { current.revision += 1 } else { current.amountSource = .manual }
        }
    }

    func deposit(anchor: String?, call: LoomCall) {
        guard case let .wallet(info) = walletContext.stateValue.phase else {
            return
        }
        let morphSource: LoomModalSource? = anchor.flatMap { id in
            guard !id.isEmpty, let view = call.origin as? any LoomPageView else { return nil }
            return .element(id, in: view)
        }
        presentChild("wallet.receive", analyticsContext, window, state: ["address": .string(info.address)], native: ["wallet": walletContext], source: morphSource ?? .automatic)
    }

    func editComment() {
        let current = stateValue.with { $0 }
        presentChild("wallet.sendComment", analyticsContext, window, state: ["comment": .string(walletTransactionComment(current.comment) ?? ""), "isPublic": .bool(current.isCommentPublic)]) { [weak self] result in
            guard case let .record(record) = result else { return }
            self?.updateState {
                $0.comment = record["comment"]?.asString.flatMap { $0.isEmpty ? nil : $0 }
                $0.isCommentPublic = record["isPublic"]?.isTruthy == true
            }
        }
    }

    func showRecipientInfo() {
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
        guard let base = InputDataUIHooks.loomEnvironment(walletAlertPresentation) else { return }
        LoomScreens.present("wallet.recipientInfo", environment: base, account: context, for: window,
                            state: ["peerId": recipientPeer.map { .string(String($0.id.toInt64())) } ?? .null, "address": .string(recipientAddress), "linksPeer": .bool(openPeer != nil)], native: ["presentation": walletAlertPresentation],
                            style: .alert, onResult: { if $0.asString == "openPeer" { openPeer?() } })
    }

    func openPeer() {
        let state = stateValue.with { $0 }
        let recipientPeer = state.isPeerMode ? state.selectedPeer : walletSendLinkedPeer(state)
        guard let recipientPeer, walletSendCanOpenRecipientChat(state) else {
            return
        }
        openLinkedPeer(recipientPeer)
    }

    private func openLinkedPeer(_ linkedPeer: EnginePeer) {
        LoomModals.closeAll(in: window)
        context.pushChat(linkedPeer.id)
    }

    func cancelSend() {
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
                let source = fly ? self.hero.takeTransferDiamond() : nil
                if !transferAnimation(presentationId, source) {
                    source?.discard()
                }
            }
            finish()
        }
        if walletDrawsDiamond {
            transferPreparation = { [weak self] in self?.transferAnimationWillStart?(presentationId) }
        }
        transferLaunch = launch
        if screen?.handle("transferRegistered") != true {
            launchTransfer(fly: false)
        }
    }

    func prepareTransfer() {
        let prepare = transferPreparation
        transferPreparation = nil
        prepare?()
    }

    func launchTransfer(fly: Bool) {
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
            showWalletErrorNotice("transferFailed", error, context: context, for: targetWindow)
        }
        guard let recipientPeerId = state.selectedPeer?.id, case let .wallet(info) = state.walletPhase, let feeRequest = walletSendFeeRequest(state) else {
            finish(.unavailable)
            return
        }
        if case .failed = walletSendFeeReadiness(state, request: feeRequest, unknownFailure: .previewFailed) {
            startFeeEstimate(feeRequest)
        }
        updateState { $0.isSending = true }
        sendDisposable.set(analyticsContext.preservingPresentation(statePromise.get()
        |> map { walletSendFeeReadiness($0, request: feeRequest, unknownFailure: .previewFailed) }
        |> filter { $0 != .estimating }
        |> take(1)
        |> castError(WalletContext.WalletError.self)
        |> mapToSignal { [walletContext] readiness -> Signal<(String, Signal<LoomTransferEvent, WalletContext.WalletError>), WalletContext.WalletError> in
            switch readiness {
            case let .ready(fee):
                let order = LoomTransferOrder(address: resolved.address, amount: state.amount, sendAll: walletShouldSendAll(state),
                                              comment: comment, encrypted: !state.isCommentPublic, estimatedFee: fee)
                return LoomAppDataAccountBackend.registerOrder(order, wallet: walletContext, identity: info, peer: recipientPeerId, key: state.recipientPublicKey)
            case let .failed(error): return .fail(error)
            case .estimating, .changed: return .fail(.authorizationCancelled)
            }
        }
        |> deliverOnMainQueue).start(next: { [weak self] id, submission in
            guard let self else { return }
            let analytics = analyticsContext.restricting(peerId: recipientPeerId)
            watchWalletSubmission(analytics, targetWindow, submission, failed: { [context] error in
                showWalletErrorNotice("transferFailed", error, context: context, for: targetWindow)
            })
            self.closeAfterTransferRegistration("pending:\(id)")
        }, error: { error in
            finish(error)
        }))
    }

    func submit() {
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
            self.presentChild("wallet.transaction", analyticsContext, targetWindow, native: ["wallet": self.walletContext, "subject": subject, "animation": self.transferAnimation as Any])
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
            let restoration = walletRestoreSigningAccess(context: context, window: targetWindow, walletContext: walletContext, authorization: restoreAuthorization, retry: { [weak self] in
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

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = LoomLibraries([LoomTelegramLibraries.walletAmount])
        hero.implement(libraries)
        (screen.libraries, screen.images) = (libraries, avatars)
        screen.media = hero.media
        screen.state["drawsFooter"] = .bool(parent == nil)
        if parent != nil { screen.meta["presentation"] = "page" }
        if let mode = screen.state["stakingMode"]?.asString { screen.meta["analytics"] = .string("wallet." + mode) }
    }

    public func attach(_ screen: LoomScreenController) {
        guard let modal = screen.hostModal ?? parent else { return }
        self.modal = modal
        self.screen = screen
        hero.onHold = { [weak screen] in _ = screen?.handle("openingInterrupted") }
        if staking {
            signing = screen.hostObject("walletSigning") {
                WalletSigning(context: context, wallet: walletContext, window: { [weak self, context] in self?.window ?? context.window },
                              registered: { [weak self] in self?.closeAfterTransferRegistration($0) })
            }
        }
        guard let parent else { return }
        screen.analyticsContext = parent.screen.analyticsContext ?? parent.analyticsContext
        screen.leftModalHeader = ModalHeaderData(image: theme.icons[.chatNavigationBack], handler: { [weak screen] in screen?.handle("back") }, isCloseButton: false)
    }
}
