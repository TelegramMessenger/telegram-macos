import Foundation; import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramContext
import SceneEffects
import TelegramTheme
import FeatureNavigation
import HiddenChats
import InputDataUI
import WalletContext
import AppAnalytics
import LoomCore
import LoomUI
import LoomTelegram
import TelegramEngineBackend

@available(macOS 10.15, *)
public final class WalletHomeLoomSession: LoomBoundLibrary {
    private let analytics: AnalyticsContext?, lifetime: AnalyticsPresentation?
    let context: any AccountContextProtocol
    public let walletContext: WalletContext
    let collectables: WalletCollectablesStage
    let gramTip: WalletHomeGramTip
    private let cardSession = WalletCardSession()
    private var grid: WalletCollectablesGrid!
    let avatars: any LoomPeerAvatarSource
    weak var modal: LoomScreenModal?
    private weak var screen: LoomScreenController?
    let flights = WalletPendingTransferAnimation()
    private(set) var historyRevision = 0

    private let actionsDisposable = DisposableSet()
    private let waltBalanceDisposable = MetaDisposable()
    private let signingAccessDisposable = MetaDisposable()
    private let restoreAuthorization: WalletFlowAuthorization
    let page = MetaDisposable()
    var refresh: ((Bool) -> Void)?
    private var balanceURL: String?

    private(set) var state: WalletHomeState
    private let publisher = WalletLoomPublisher()
    private var isAwaitingWaltBalanceUrl = false
    private lazy var pending = WalletPendingControl { [weak self] id in
        self?.update { $0.pendingControl = id }
    }
    private var appeared = false
    private var invalidated = false

    public init?(_ arguments: LoomScreenArguments) {
        guard let (context, walletContext) = arguments.walletServices else { return nil }
        (analytics, lifetime) = (arguments.native("analytics"), arguments.native("lifetime"))
        self.context = context
        self.walletContext = walletContext
        self.collectables = WalletCollectablesStage(context: context, walletContext: walletContext)
        self.gramTip = WalletHomeGramTip(context: context)
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)
        let images = LoomImagePipeline()
        self.avatars = LoomPeerAvatars.make(account: context.account, fallback: images)
        self.state = WalletHomeState()
        grid = WalletCollectablesGrid(home: self)
        cardSession.receive = { [weak self, weak cardSession] in
            self?.openReceive(.region { [weak cardSession] in
                cardSession?.view.map { .init(view: $0, rect: $0.bounds) }
            })
        }
        cardSession.show(balance: nil, fiatRates: .null, name: "", address: "")
        collectables.attach(card: cardSession)
        collectables.attach(grid: grid)
        let loomUI = (context as? LoomUIContextProviding)?.loomUI
        flights.scene = { [weak context] (element: any LoomMediaSlot) -> PremiumScene? in
            guard let context, let loomUI else { return nil }
            return PremiumScene("diamond", document: "diamond", element: element, environment: loomUI, account: context)
        }
        images.register("theme:GiftRibbon") { _, _, _, deliver in
            deliver(themeImage(.giftRibbon).precomposed(), true)
            return nil
        }
        WalletCollectibleImages.register(images, context: context, item: { [weak self] address in
            self?.grid.items[address] ?? self?.state.walletState?.transactions.items.lazy.compactMap(\.collectible).first { $0.address == address }.map(walletTransactionDisplayCollectible)
        })
        collectables.limitReached = { [weak self] in
            self?.notify("saveCardFailed")
        }
        actionsDisposable.add(waltBalanceDisposable)
        actionsDisposable.add(page)
        actionsDisposable.add(signingAccessDisposable)
    }

    deinit {
        invalidate()
    }

    func start() {
        for name in [LoomModals.stackDidChange, Platform.current.application.notification(.windowDidChangeOcclusion)] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: context.window, queue: .main) { [weak self] _ in
                self?.updateStakingVisibility()
            }
            actionsDisposable.add(ActionDisposable { NotificationCenter.default.removeObserver(observer) })
        }
        actionsDisposable.add((HiddenChatsContext.context(for: context.account).visibility |> deliverOnMainQueue).start(next: { [weak self] visibility in
            self?.update { $0.hiddenChats = visibility }
        }))

    }

    func configure(_ config: WalletConfiguration) {
        collectables.updateConfiguration(config)
    }

    func setAccount(_ peer: EnginePeer?) {
        update { $0.accountName = peer.map { $0._asPeer().displayTitle } ?? "" }
    }

    func setBalanceURL(_ url: String?, available: Bool) {
        balanceURL = url
        if available, let url { openPendingWaltBalanceUrl(url) }
    }

    func invalidate() {
        guard !invalidated else { return }
        invalidated = true
        actionsDisposable.dispose()
        gramTip.invalidate()
        screen?.onScroll = nil
        grid.close()
        collectables.invalidate()
        flights.invalidate()
    }

    private func update(_ f: (inout WalletHomeState) -> Void) {
        var next = state
        f(&next)
        guard next != state else { return }
        if state.hiddenChats != next.hiddenChats { historyRevision &+= 1 }
        state = next
        publish()
    }

    private func publish() {
        updateAvatars()
        grid.update(state.walletState?.collectibles.items ?? [])
        publisher.send(.null)
        collectables.update(state: state.walletState ?? walletContext.stateValue)
        DispatchQueue.main.async { [weak self] in
            self?.flights.track()
        }
    }

    func subscribe(_ update: @escaping () -> Void) -> () -> Void {
        grid.update(state.walletState?.collectibles.items ?? [])
        return publisher.subscribe(initial: .null) { _ in update() }
    }

    public func attach(_ screen: LoomScreenController) {
        guard let modal = screen.hostModal else { return invalidate() }
        self.modal = modal
        modal.onDeinit = invalidate
        if let analytics, let lifetime { modal.attachWalletAnalytics(analytics, presentation: lifetime) }
        screen.onEvent = { [weak self] event, arguments in
            switch event {
            case "homeOpening": self?.willAppear()
            case "homeVisible": self?.didAppear()
            case "homeHidden": self?.didDisappear()
            default: self?.gramTip.handle(event, arguments: arguments)
            }
        }
    }

    func attach(_ call: LoomCall) {
        if screen == nil { screen = call.ownerScreen }
        if let view = call.origin as? any LoomPageView {
            gramTip.attach(view)
            flights.home = view
            cardSession.install(in: view)
        }
    }

    func receive(_ walletState: WalletContext.State) {
        let previousWalletState = state.walletState
        if walletState.collectibles.items != previousWalletState?.collectibles.items {
            let known = Set(previousWalletState?.collectibles.items.map(\.address) ?? [])
            for item in walletState.collectibles.items where item.kind == .username && !known.contains(item.address) {
                let name = item.name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
                WalletUsernameBotPayments.resume(context: context, username: name.hasSuffix(".t.me") ? String(name.dropLast(5)) : name)
            }
        }
        if let error = walletState.cardStickerSaveError, error != previousWalletState?.cardStickerSaveError {
            screen?.handle("cardSaveFailed", [.string(walletCardSaveErrorCode(error))])
        }
        if case let .wallet(previousInfo) = previousWalletState?.phase {
            switch walletState.phase {
            case let .wallet(info) where previousInfo.address == info.address && previousInfo.publicKey == info.publicKey:
                break
            default:
                abandonRestoration()
            }
        }
        update { $0.walletState = walletState }
    }

    func willAppear() {
        guard let screen = modal?.screen, let view = screen.platformView else { return }
        self.screen = screen
        gramTip.attach(view)
        screen.onScroll = { [weak self] _, _ in
            self?.grid.refreshVisibility()
            self?.flights.track()
        }
    }

    private func updateStakingVisibility() {
        let window = context.window
        let isVisible = !invalidated && modal != nil && Platform.current.application.windowState(window).isVisible
            && LoomModals.controllers(in: window).last === modal
        _ = screen?.handle("stakingVisibility", [.bool(isVisible)])
    }

    func didAppear() {
        updateStakingVisibility()
        gramTip.visibilityChanged(true)
        refresh?(appeared)
        appeared = true
    }

    func didDisappear() {
        gramTip.visibilityChanged(false)
    }

    func showCard(_ balance: Int64?) {
        cardSession.show(balance: balance, fiatRates: state.walletState.map(walletFiatRates) ?? .null, name: state.accountName, address: state.walletState?.walletAddress ?? "")
    }

    func tabChanged() {
        grid.refreshVisibility()
        DispatchQueue.main.async { [weak self] in
            self?.flights.track()
        }
    }

    private func showTransactions() {
        screen?.handle("showTransactions")
    }

    private func setResolving(_ value: Bool) {
        update { $0.isResolvingSigningAccess = value }
    }

    private func abandonRestoration() {
        signingAccessDisposable.set(nil)
        restoreAuthorization.end()
        setResolving(false)
    }

    func openReceive(_ morphSource: LoomModalSource?) {
        guard let address = walletContext.stateValue.walletAddress else { return }
        let walletContext = self.walletContext
        let appeared = { [weak self] in
            guard walletContext.stateValue.walletAddress == address else { return }
            self?.showTransactions()
        }
        LoomScreens.present("wallet.receive", context: context, state: ["address": .string(address)], native: ["wallet": walletContext, "appeared": appeared], source: morphSource ?? .automatic)
    }

    private var transferAnimation: WalletSendTransferAnimation {
        return { [weak self] id, source in
            guard let self, !self.invalidated else { return false }
            let walletState = self.walletContext.stateValue
            let transaction = walletState.transactions.items.first { $0.presentationId == id }
            let record = transaction.map { ["history": .bool($0.isVisibleInWalletHistory), "status": LoomAppDataAccountBackend.walletStatus($0)] as Value } ?? .null
            guard let screen = self.screen, screen.handle("askTransferFlies", [record, .bool(source.map { $0.window == nil } ?? false)]),
                  screen.slotValue("transferFliesAnswer")?.isTruthy == true else { return false }
            if self.state.walletState != walletState { self.receive(walletState) }
            let now = PlatformClock.now
            let launched = source.map { self.flights.launch(id, $0, at: now) } == true
            self.screen?.handle("transferStarted", [.string(id), launched ? .double(now) : .null])
            DispatchQueue.main.async { [weak self] in self?.flights.track() }
            return true
        }
    }

    private func presentSend(_ morphSource: LoomModalSource?) {
        LoomScreens.present("wallet.recipient", context: context, native: ["wallet": walletContext, "animation": transferAnimation], source: morphSource ?? .automatic)
    }

    func send(_ morphSource: LoomModalSource? = nil) {
        guard !state.isResolvingSigningAccess else { return }
        openSend(morphSource)
    }

    private func openSend(_ morphSource: LoomModalSource?) {
        let context = self.context
        let walletContext = self.walletContext
        switch walletContext.stateValue.phase {
        case let .wallet(info) where info.canSign:
            abandonRestoration()
            presentSend(morphSource)
        case let .wallet(info) where info.canExportPhrase:
            setResolving(true)
            signingAccessDisposable.set(walletRestoreSigningAccess(context: context, window: context.window, walletContext: walletContext, authorization: restoreAuthorization, progress: pending.progress("send"), retry: { [weak self] in
                self?.openSend(morphSource)
            }, next: { [weak self] in
                self?.setResolving(false)
                self?.presentSend(morphSource)
            }, failed: { [weak self] in
                self?.setResolving(false)
            }))
        case .wallet:
            screen?.handle("phraseRequired")
        case .restoring where walletContext.stateValue.walletAddress != nil:
            abandonRestoration()
            presentSend(morphSource)
        default:
            notify("stillSyncing")
        }
    }

    private func notify(_ name: String) {
        screen?.handle("notice", [.string(name)])
    }

    func enterPhrase(_ imported: @escaping () -> Void) {
        LoomScreens.present("wallet.import", context: context, native: ["wallet": walletContext, "mode": WalletImportMode.enterRecoveryPhrase], onResult: { [weak self] result in
            guard result == "imported" else { return }
            self?.notify("walletImported")
            imported()
        })
    }

    func openStaking(mode: String, amount: Value, closesAt: Value, morphSource: LoomModalSource? = nil) {
        guard !invalidated else { return }
        if mode == "stake" || mode == "unstake" {
            let unstake = mode == "unstake"
            let completed: () -> Void = { [weak self] in self?.showTransactions() }
            LoomScreens.present("wallet.send", context: context, state: ["stakingMode": unstake ? "unstake" : "stake"],
                                native: ["wallet": walletContext, "animation": transferAnimation, "completed": completed], source: morphSource ?? .automatic)
            return
        }
        LoomScreens.present("wallet.staking", context: context, state: ["mode": .string(mode), "amount": amount, "closesAt": closesAt], source: morphSource ?? .automatic, onResult: { [weak self] value in
            let result = value.text
            guard result == "stake" || result == "unstake" else { return }
            Queue.mainQueue().async { [weak self] in
                self?.openStaking(mode: result, amount: .null, closesAt: .null)
            }
        })
    }

    func openTransaction(_ id: String, at index: Int?, morphSource: LoomModalSource?) {
        guard let transactions = state.walletState?.transactions.items,
              let transaction = Self.transaction(in: transactions, presentationId: id, at: index) else { return }
        openTransaction(transaction, morphSource: morphSource)
    }

    private func openTransaction(_ transaction: WalletContext.Transaction, morphSource: LoomModalSource?) {
        let shown = walletTransactionHidingPeer(transaction, visibility: state.hiddenChats)
        LoomScreens.present("wallet.transaction", context: context, native: ["wallet": walletContext, "subject": WalletTransactionSubject.transaction(shown), "animation": transferAnimation], source: morphSource ?? .automatic)
    }

    func openCollectible(_ collectible: WalletContext.Collectible, action: String) {
        let source = screen?.platformView.map { LoomModalSource.element(WalletCollectablesGrid.elementId(collectible.address), in: $0) } ?? .automatic
        if action == "assignUsername" {
            LoomScreens.present("wallet.recipient", context: context, native: ["wallet": walletContext, "usernameItem": collectible], source: source)
            return
        }
        LoomScreens.present("wallet.collectible", context: context, state: ["initialAction": .string(action)], native: ["wallet": walletContext, "collectible": collectible, "stage": collectables], source: source, onResult: { [weak self] address in
            guard address.asString != nil else { return }
            _ = self?.screen?.handle("collectibleSent", [address])
            self?.showTransactions()
        })
    }

    func openWaltBalance(_ request: Signal<String?, NoError>) {
        let window = context.window
        if let url = balanceURL {
            if let navigate = walletOnrampNavigation(context, url) {
                navigate()
            } else {
                notify("walletUnavailable")
            }
            return
        }
        isAwaitingWaltBalanceUrl = true
        waltBalanceDisposable.set((walletSpinner(request, progress: pending.progress("walt"), window: window)
        |> deliverOnMainQueue).start(next: { [weak self, context] url in
            guard let url, let navigate = walletOnrampNavigation(context, url) else {
                self?.notify("walletUnavailable")
                return
            }
            navigate()
        }))
    }

    private func openPendingWaltBalanceUrl(_ url: String) {
        guard isAwaitingWaltBalanceUrl else { return }
        isAwaitingWaltBalanceUrl = false
        if let navigate = walletOnrampNavigation(context, url) {
            navigate()
        }
    }

    static func transaction(in transactions: [WalletContext.Transaction], presentationId: String, at index: Int?) -> WalletContext.Transaction? {
        if let index, transactions.indices.contains(index), transactions[index].presentationId == presentationId {
            return transactions[index]
        }
        return transactions.first { $0.presentationId == presentationId }
    }

    private func updateAvatars() {
        avatars.update((state.walletState?.transactions.items ?? []).compactMap { transaction in
            switch walletTransactionHidingPeer(transaction, visibility: state.hiddenChats).peer {
            case let .user(peer, _, _), let .channel(peer, _, _): return peer._asPeer()
            default: return nil
            }
        })
    }

    func morphSource(_ id: String, call: LoomCall) -> LoomModalSource? {
        guard let view = call.origin as? any LoomPageView else { return nil }
        return .element(id, in: view)
    }

    func restoreSend(_ call: LoomCall) {
        let source = morphSource("actionSend", call: call)
        enterPhrase { [weak self] in self?.presentSend(source) }
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        installWalletAuthorizationPrompt(on: libraries)
        libraries.bind.app.collectibleTiles { [weak self] emit in self?.grid.subscribe(emit.update) ?? {} }
        grid.bind(libraries)
        libraries.bind.app.transferPlace { [weak self] id in self?.flights.place(id) ?? "" }
        start()
        screen.libraries = libraries
        screen.images = avatars
        screen.media = { [flights] element, _ in
            let prefix = "wallet.transfer:"
            guard element.kind == .media, element.style.image.hasPrefix(prefix) else { return nil }
            return flights.rowControl(String(element.style.image.dropFirst(prefix.count)), element)
        }
        screen.layers = { [weak self] element in
            guard let self else { return nil }
            return WalletCollectibleImages.lottie(element, context: context, synchronous: false, item: { self.grid.items[$0] })
        }
    }
}

@available(macOS 10.15, *)
public func showWallet(context: any AccountContextProtocol, walletContext: WalletContext?, for window: PlatformWindow, morphRegion: (() -> ModalMorphRegion?)? = nil, opensCollectibles: Bool = false, opensStaking: Bool = false) {
    presentWallet(context: context, walletContext: walletContext, for: window, morphRegion: morphRegion, analyticsContext: nil, opensCollectibles: opensCollectibles, opensStaking: opensStaking)
}

@available(macOS 10.15, *)
public func showWallet(context: any AccountContextProtocol, walletContext: WalletContext?, for window: PlatformWindow, analyticsContext: AnalyticsContext, opensCollectibles: Bool = false) {
    presentWallet(context: context, walletContext: walletContext, for: window, morphRegion: nil, analyticsContext: analyticsContext, opensCollectibles: opensCollectibles, opensStaking: false)
}

extension ModalPresentable {
    func attachWalletAnalytics(_ analyticsContext: AnalyticsContext, presentation: AnalyticsPresentation) {
        self.analyticsContext = analyticsContext
        (self as? LoomScreenModal)?.screen.analyticsContext = analyticsContext
        let onDeinit = self.onDeinit
        self.onDeinit = {
            onDeinit?()
            presentation.end()
        }
    }
}

@available(macOS 10.15, *)
private func presentWallet(context: any AccountContextProtocol, walletContext: WalletContext?, for window: PlatformWindow, morphRegion: (() -> ModalMorphRegion?)?, analyticsContext: AnalyticsContext?, opensCollectibles: Bool, opensStaking: Bool) {
    guard let walletContext = walletContext else {
        return
    }

    let presentation = analyticsContext?.beginPresentation()
    switch walletContext.stateValue.phase {
    case .restoring, .empty, .creating, .wallet:
        let wallet = LoomScreens.open("wallet.home", context: context, state: ["opensStaking": .bool(opensStaking), "opensCollectibles": .bool(opensCollectibles)],
            native: ["wallet": walletContext, "analytics": analyticsContext as Any, "lifetime": presentation as Any], window: window,
            source: morphRegion.map(LoomModalSource.region) ?? .automatic)
        if wallet == nil { presentation?.end() }
    case let .failed(error):
        let code: String
        switch error {
        case .identityMismatch: code = "mismatch"
        case .corrupted, .unsupportedVersion: code = "unreadable"
        case .keychainStatus: code = "storage"
        }
        if let settings = LoomScreens.controller("wallet.settings", context: context, native: ["wallet": walletContext]) as? ModalPresentable {
            if let analyticsContext, let presentation { settings.attachWalletAnalytics(analyticsContext, presentation: presentation) }
            LoomScreens.present(settings, for: window)
        }
        showWalletNotice("openFailed", ["code": .string(code)], context: context, for: window)
    }
}
