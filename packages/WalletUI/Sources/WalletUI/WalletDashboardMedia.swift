import Cocoa
import LoomAppKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramContext
import TelegramTheme
import FeatureNavigation
import InputDataUI
import WalletContext
import AppAnalytics
import LoomCore
import LoomUI
import LoomTelegram

@available(macOS 10.15, *)
public final class WalletHomeLoomSession {
    let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    public let walletContext: WalletContext
    let collectables: WalletCollectablesStage
    let gramTip: WalletHomeGramTip
    private(set) var media: WalletHomeLoomMedia!
    let avatars: any FeaturePeerAvatarSource
    weak var modal: LoomScreenModal?
    private weak var screen: LoomScreenController?
    private let flights = WalletPendingTransferAnimation()
    public private(set) var historyRevision = 0

    private let actionsDisposable = DisposableSet()
    private let waltBalanceDisposable = MetaDisposable()
    private let signingAccessDisposable = MetaDisposable()
    private let restoreAuthorization: WalletFlowAuthorization
    public let page = MetaDisposable()
    public var refresh: ((Bool) -> Void)?
    private var balanceURL: String?

    private(set) var state: WalletHomeState
    private let publisher = WalletLoomPublisher()
    private var isAwaitingWaltBalanceUrl = false
    private lazy var pending = WalletPendingControl { [weak self] id in
        self?.update { $0.pendingControl = id }
    }
    private var appeared = false
    private var invalidated = false
    private var scrollObserver: Int?

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.collectables = WalletCollectablesStage(context: context, walletContext: walletContext)
        self.gramTip = WalletHomeGramTip(context: context)
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)
        let images = LoomImagePipeline()
        self.avatars = FeaturePeerAvatars.make(account: context.account, fallback: images)
        self.state = WalletHomeState()
        self.media = WalletHomeLoomMedia(context: context, environment: environment, stage: collectables, receive: { [weak self] source in
            self?.openReceive(source)
        }, openCollectible: { [weak self] collectible in
            self?.openCollectible(collectible)
        })
        collectables.attach(card: media.cardSession)
        self.media.transferControl = { [weak self] in self?.flights.rowControl($0) }
        self.media.gridHost = { [weak self] in self?.modal?.screen.loomView }
        registerTransactionImages(images)
        media.registerImages(images)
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
        for name in [LoomModals.stackDidChange, NSWindow.didChangeOcclusionStateNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: context.window, queue: .main) { [weak self] _ in
                self?.updateStakingVisibility()
            }
            actionsDisposable.add(ActionDisposable { NotificationCenter.default.removeObserver(observer) })
        }
        actionsDisposable.add((FeatureHiddenChatsHooks.context(for: context.account).visibility |> deliverOnMainQueue).start(next: { [weak self] visibility in
            self?.update { $0.hiddenChats = visibility }
        }))

    }

    public func configure(_ config: WalletConfiguration) {
        collectables.updateConfiguration(config)
    }

    public func setAccount(_ peer: EnginePeer?) {
        update { $0.accountName = peer.map { environment.peerTitle($0._asPeer(), compact: false) } ?? "" }
    }

    public func setBalanceURL(_ url: String?, available: Bool) {
        balanceURL = url
        if available, let url { openPendingWaltBalanceUrl(url) }
    }

    func invalidate() {
        guard !invalidated else { return }
        invalidated = true
        actionsDisposable.dispose()
        gramTip.invalidate()
        if let scrollObserver {
            screen?.loomView?.removeScrollObserver(scrollObserver)
        }
        media.removeGrid()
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
        avatars.update(peers)
        media.update(collectibles: state.walletState?.collectibles.items ?? [])
        publisher.send(.null)
        collectables.update(state: state.walletState ?? walletContext.stateValue)
        DispatchQueue.main.async { [weak self] in
            self?.flights.track()
        }
    }

    public func subscribe(_ update: @escaping () -> Void) -> () -> Void {
        media.update(collectibles: state.walletState?.collectibles.items ?? [])
        return publisher.subscribe(initial: .null) { _ in update() }
    }

    func attach(to modal: LoomScreenModal) {
        self.modal = modal
        _ = modal.screen.hostObject("dashboard") { self }
        modal.screen.onEvent = { [weak self] event, arguments in
            switch event {
            case "homeOpening": self?.willAppear()
            case "homeVisible": self?.didAppear()
            case "homeHidden": self?.didDisappear()
            default: self?.gramTip.handle(event, arguments: arguments)
            }
        }
    }

    public func attach(_ call: LoomCall) {
        if screen == nil { screen = call.walletScreen }
        if let view = call.origin as? LoomView {
            gramTip.attach(view)
            flights.attach(view)
            media.cardSession.install(in: view)
        }
    }

    public func receive(_ walletState: WalletContext.State) {
        let previousWalletState = state.walletState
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
        if scrollObserver == nil, let screen = modal?.screen, let loomView = screen.loomView {
            self.screen = screen
            gramTip.attach(loomView)
            scrollObserver = loomView.addScrollObserver { [weak self] _ in
                self?.media.refreshCollectibleVisibility()
                self?.flights.track()
            }
        }
    }

    private func updateStakingVisibility() {
        let window = context.window
        let isVisible = !invalidated && modal != nil && window.occlusionState.contains(.visible)
            && LoomModals.controllers(in: window).last === modal
        _ = screen?.loomView?.handle("stakingVisibility", [.bool(isVisible)])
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

    public func showCard(_ balance: Int64?) {
        media.cardSession.show(balance: balance, fiatRates: state.walletState.map(walletFiatRates) ?? .null, name: state.accountName, address: state.walletState?.walletAddress ?? "")
    }

    public func tabChanged() {
        media.refreshCollectibleVisibility()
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
        LoomScreens.present("wallet.receive", context: context, state: ["address": .string(address)], native: ["environment": environment, "wallet": walletContext, "appeared": appeared], source: morphSource ?? .automatic)
    }

    private var transferAnimation: WalletSendTransferAnimation {
        return { [weak self] id, source in
            guard let self, !self.invalidated else { return false }
            let walletState = self.walletContext.stateValue
            let transaction = walletState.transactions.items.first { $0.presentationId == id }
            let record = transaction.flatMap { self.flightRecord?($0) } ?? .null
            guard let screen = self.screen, screen.handle("askTransferFlies", [record, .bool(source.map { $0.window == nil } ?? false)]),
                  screen.loomView?.runtime.value(of: "transferFliesAnswer")?.isTruthy == true else { return false }
            if self.state.walletState != walletState { self.receive(walletState) }
            let now = CACurrentMediaTime()
            let launched = source.map { self.flights.launch(id, $0, at: now) } == true
            self.screen?.handle("transferStarted", [.string(id), launched ? .double(now) : .null])
            DispatchQueue.main.async { [weak self] in self?.flights.track() }
            return true
        }
    }

    private func presentSend(_ morphSource: LoomModalSource?) {
        LoomScreens.present("wallet.recipient", context: context, native: ["environment": environment, "wallet": walletContext, "animation": transferAnimation], source: morphSource ?? .automatic)
    }

    func send(_ morphSource: LoomModalSource? = nil) {
        guard !state.isResolvingSigningAccess else { return }
        openSend(morphSource)
    }

    private func openSend(_ morphSource: LoomModalSource?) {
        let context = self.context
        let environment = self.environment
        let walletContext = self.walletContext
        switch walletContext.stateValue.phase {
        case let .wallet(info) where info.canSign:
            abandonRestoration()
            presentSend(morphSource)
        case let .wallet(info) where info.canExportPhrase:
            setResolving(true)
            signingAccessDisposable.set(walletRestoreSigningAccess(context: context, environment: environment, window: context.window, walletContext: walletContext, authorization: restoreAuthorization, progress: pending.progress("send"), retry: { [weak self] in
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
                                native: ["environment": environment, "wallet": walletContext, "animation": transferAnimation, "completed": completed], source: morphSource ?? .automatic)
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
        LoomScreens.present("wallet.transaction", context: context, native: ["environment": environment, "wallet": walletContext, "subject": WalletTransactionSubject.transaction(shown), "animation": transferAnimation], source: morphSource ?? .automatic)
    }

    func openCollectible(_ collectible: WalletContext.Collectible) {
        LoomScreens.present("wallet.collectible", context: context, native: ["environment": environment, "wallet": walletContext, "collectible": collectible, "stage": collectables], onResult: { [weak self] address in
            guard address.asString != nil else { return }
            _ = self?.screen?.handle("collectibleSent", [address])
            self?.showTransactions()
        })
    }

    public func openAccountProtection() {
        environment.openAccountProtection()
    }

    public func openEarnings() {
        AppActions.perform(.walletOpenTonEarnings, context)
    }

    public func openSettings() {
        LoomScreens.present("wallet.settings", context: context, native: ["environment": environment, "wallet": walletContext])
    }

    public func openWaltBalance(_ request: Signal<String?, NoError>) {
        let window = context.window
        let environment = self.environment
        if let url = balanceURL {
            if let navigate = environment.prepareOnrampNavigation(url) {
                navigate()
            } else {
                notify("walletUnavailable")
            }
            return
        }
        isAwaitingWaltBalanceUrl = true
        waltBalanceDisposable.set((walletSpinner(request, progress: pending.progress("walt"), window: window)
        |> deliverOnMainQueue).start(next: { [weak self] url in
            guard let url, let navigate = environment.prepareOnrampNavigation(url) else {
                self?.notify("walletUnavailable")
                return
            }
            navigate()
        }))
    }

    private func openPendingWaltBalanceUrl(_ url: String) {
        guard isAwaitingWaltBalanceUrl else { return }
        isAwaitingWaltBalanceUrl = false
        if let navigate = environment.prepareOnrampNavigation(url) {
            navigate()
        }
    }

    public func openPasscode() {
        environment.openPasscodeSettings()
    }

    static func transaction(in transactions: [WalletContext.Transaction], presentationId: String, at index: Int?) -> WalletContext.Transaction? {
        if let index, transactions.indices.contains(index), transactions[index].presentationId == presentationId {
            return transactions[index]
        }
        return transactions.first { $0.presentationId == presentationId }
    }

    private var peers: [Peer] {
        (state.walletState?.transactions.items ?? []).compactMap { transaction in
            switch walletTransactionHidingPeer(transaction, visibility: state.hiddenChats).peer {
            case let .user(peer, _, _): return peer._asPeer()
            case let .channel(peer, _, _): return peer._asPeer()
            default: return nil
            }
        }
    }

    public var flightRecord: ((WalletContext.Transaction) -> Value)?
    public var dashboardState: (String, Bool, String, ObjectIdentifier) {
        (state.accountName, state.isResolvingSigningAccess, state.pendingControl, ObjectIdentifier(appAppearance.language))
    }
    public func visibleTransaction(_ tx: WalletContext.Transaction) -> WalletContext.Transaction {
        walletTransactionHidingPeer(tx, visibility: state.hiddenChats)
    }
    public func title(_ peer: EnginePeer) -> String {
        environment.peerTitle(peer._asPeer(), compact: false)
    }

    private func transactionCollectible(_ address: String) -> WalletContext.Transaction.CollectibleTransfer? {
        return state.walletState?.transactions.items.lazy.compactMap { $0.collectible }.first { $0.address == address }
    }

    private func registerTransactionImages(_ images: LoomImagePipeline) {
        register(images, "walletHome:collectible:") { session, collectible, size, scale, deliver in
            guard let file = walletCollectibleWebFile(collectible.thumbnail ?? collectible.image) else {
                deliver(nil, true)
                return nil
            }
            return walletCollectiblePhoto(file, context: session.context, environment: session.environment, size: size, scale: scale, corners: LoomImageOptions(), actualDimensions: true, deliver: deliver)
        }
        registerArtwork(images, "walletHome:giftBackground:") { walletCollectibleBackground($0, side: $1.width, patternOnly: false) }
        images.register("walletHome:giftArt@") { [weak self] name, _, _, deliver in
            let parts = name.dropFirst("walletHome:giftArt@".count).split(separator: ":", maxSplits: 1).map(String.init)
            guard let self, parts.count == 2, let inset = Double(parts[0]), let collectible = self.transactionCollectible(parts[1]) else {
                deliver(nil, true)
                return nil
            }
            let gift = walletTransactionDisplayCollectible(collectible)
            let artwork = (WalletCollectibleArtworks.shared.artwork(gift, context: self.context)
            |> deliverOnMainQueue).start(next: { artwork in
                deliver(artwork.artInset == inset ? artwork.art : WalletCollectibleArtworks.shared.art(gift.address, inset: inset), false)
            })
            return { artwork.dispose() }
        }
    }

    private func registerArtwork(_ images: LoomImagePipeline, _ prefix: String, draw: @escaping (WalletCollectibleArtwork, CGSize) -> CGImage?) {
        register(images, prefix) { session, collectible, size, _, deliver in
            let artwork = (WalletCollectibleArtworks.shared.artwork(walletTransactionDisplayCollectible(collectible), context: session.context)
            |> deliverOnMainQueue).start(next: { deliver(draw($0, size), false) })
            return { artwork.dispose() }
        }
    }

    private func register(_ images: LoomImagePipeline, _ prefix: String, load: @escaping (WalletHomeLoomSession, WalletContext.Transaction.CollectibleTransfer, CGSize, CGFloat, @escaping LoomImagePipeline.Deliver) -> (() -> Void)?) {
        images.register(prefix) { [weak self] name, size, scale, deliver in
            guard let self, let collectible = self.transactionCollectible(String(name.dropFirst(prefix.count))) else {
                deliver(nil, true)
                return nil
            }
            return load(self, collectible, size, scale, deliver)
        }
    }

    private static func morphSource(_ id: String, call: LoomCall) -> LoomModalSource? {
        guard let view = call.origin as? LoomView else { return nil }
        return .element(id, in: view)
    }

    public func hide(_ ids: [String]) { collectables.hide(Set(ids)) }
    public func endTransfer(_ id: String) { flights.end(id) }
    public func showNotice(_ kind: String) { showWalletNotice(kind, environment: environment, for: context.window) }
    public func receiveFunds(_ call: LoomCall) { openReceive(Self.morphSource("actionReceive", call: call)) }
    public func sendFunds(_ call: LoomCall) { send(Self.morphSource("actionSend", call: call)) }
    public func restoreSend(_ call: LoomCall) {
        let source = Self.morphSource("actionSend", call: call)
        enterPhrase { [weak self] in self?.presentSend(source) }
    }
    public func stake(_ mode: String, amount: Value, closesAt: Value, source: String?, call: LoomCall) {
        openStaking(mode: mode, amount: amount, closesAt: closesAt, morphSource: source.flatMap { Self.morphSource($0, call: call) })
    }
    public func transaction(_ id: String, source: String?, index: Int?, call: LoomCall) {
        openTransaction(id, at: index, morphSource: source.flatMap { Self.morphSource($0, call: call) })
    }

    static func make(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext) -> (session: WalletHomeLoomSession, libraries: LoomLibraries) {
        let session = WalletHomeLoomSession(context: context, environment: environment, walletContext: walletContext)
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        installWalletAuthorizationPrompt(on: libraries)
        libraries.bindSource("app.collectibleTiles") { [weak session] emit in
            session?.media.subscribeTiles(emit.update) ?? {}
        }
        WalletCollectablesGrid.implement(libraries) { [weak session] in
            session?.media.activeGrid
        }
        libraries.bindPure("app.transferPlace") { [weak session] (id: String) in session?.flights.place(id) ?? "" }
        session.start()
        return (session, libraries)
    }
}

@available(macOS 10.15, *)
public func showWallet(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext?, for window: Window, morphSource: (() -> NSView?)? = nil, opensCollectibles: Bool = false, opensStaking: Bool = false) {
    presentWallet(context: context, environment: environment, walletContext: walletContext, for: window, morphSource: morphSource, analyticsContext: nil, opensCollectibles: opensCollectibles, opensStaking: opensStaking)
}

@available(macOS 10.15, *)
public func showWallet(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext?, for window: Window, morphSource: (() -> NSView?)? = nil, analyticsContext: AnalyticsContext, opensCollectibles: Bool = false) {
    presentWallet(context: context, environment: environment, walletContext: walletContext, for: window, morphSource: morphSource, analyticsContext: analyticsContext, opensCollectibles: opensCollectibles, opensStaking: false)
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
private func presentWallet(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext?, for window: Window, morphSource: (() -> NSView?)?, analyticsContext: AnalyticsContext?, opensCollectibles: Bool, opensStaking: Bool) {
    guard let walletContext = walletContext else {
        return
    }

    let presentation = analyticsContext?.beginPresentation()
    switch walletContext.stateValue.phase {
    case .restoring, .empty, .creating, .wallet:
        if let wallet = WalletController(context: context, environment: environment, walletContext: walletContext, opensCollectibles: opensCollectibles, opensStaking: opensStaking) {
            if let analyticsContext, let presentation { wallet.attachWalletAnalytics(analyticsContext, presentation: presentation) }
            LoomScreens.present(wallet, for: window, source: morphSource.map { source in .region { source().map { .init(view: $0, rect: $0.bounds) } } } ?? .automatic)
        } else {
            presentation?.end()
        }
    case let .failed(error):
        let code: String
        switch error {
        case .identityMismatch: code = "mismatch"
        case .corrupted, .unsupportedVersion: code = "unreadable"
        case .keychainStatus: code = "storage"
        }
        if let settings = LoomScreens.controller("wallet.settings", context: context, native: ["environment": environment, "wallet": walletContext]) as? ModalPresentable {
            if let analyticsContext, let presentation { settings.attachWalletAnalytics(analyticsContext, presentation: presentation) }
            LoomScreens.present(settings, for: window)
        }
        showWalletNotice("openFailed", ["code": .string(code)], environment: environment, for: window)
    }
}
