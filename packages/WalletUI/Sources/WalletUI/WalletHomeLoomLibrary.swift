import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import Localization
import TelegramContext
import TelegramTheme
import HiddenChatHooks
import PeerAvatarHooks
import InputDataUI
import WalletContext
import CurrencyFormat
import AppAnalytics
import LoomCore
import LoomUI
import LoomTelegram

@available(macOS 10.15, *)
final class WalletHomeLoomModalController: WalletLoomModalController {
    var session: WalletHomeLoomSession?

    override var headerContentInset: CGFloat { 56 }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        session?.willAppear(screen.view)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        session?.didAppear()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        session?.didDisappear()
    }
}

@available(macOS 10.15, *)
private final class WalletHomeShimmerClock: WalletIntroParticipant {
    var onPlay: (() -> Void)?
    private var start: CFTimeInterval = 0

    func prepareIntro() {}

    func cancelIntro() {}

    func playIntro(at time: CFTimeInterval, pace: Double) {
        let begin = time + WalletHomeIntro.shimmerDelay * pace
        guard begin + WalletHomeIntro.shimmerDuration > CACurrentMediaTime(), !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        start = begin
        onPlay?()
    }

    func remaining(at now: CFTimeInterval) -> (wait: Double, length: Double)? {
        let end = start + WalletHomeIntro.shimmerDuration
        guard start > 0, end > now else { return nil }
        return (max(0, start - now), end - max(start, now))
    }
}

@available(macOS 10.15, *)
final class WalletHomeLoomSession {
    let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    let walletContext: WalletContext
    let staking: WalletStakingSession
    let stakingVisibility = ValuePromise(false, ignoreRepeated: true)
    let collectables: WalletCollectablesStage
    let gramTip: WalletHomeGramTip
    let intro = WalletHomeIntro.make()
    private(set) var media: WalletHomeLoomMedia!
    let avatars: any FeaturePeerAvatarSource
    let images: LoomImagePipeline
    weak var modal: LoomModalController?
    private weak var screen: LoomScreenController?
    private let shimmerClock = WalletHomeShimmerClock()
    private let transactionRecords = WalletHomeTransactionRecordCache()
    private var shimmerListeners: [Int: (Double, Double) -> Void] = [:]

    private let actionsDisposable = DisposableSet()
    private let waltBalanceDisposable = MetaDisposable()
    private let loadMoreDisposable = MetaDisposable()
    private let twoStepAuthDisposable = MetaDisposable()
    private let signingAccessDisposable = MetaDisposable()
    private let existingWaltBalanceDisposable = MetaDisposable()
    private let previousWalletsDisposable = MetaDisposable()
    private let restoreAuthorization: WalletFlowAuthorization
    private var earningsContext: StarsRevenueStatsContext?

    private(set) var state: WalletHomeState
    private var listeners: [Int: (Value) -> Void] = [:]
    private var collapseListeners: [Int: (Value) -> Void] = [:]
    private var nextListener = 0

    private var isAwaitingAccountProtection = false
    private var isAwaitingWaltBalanceUrl = false
    private var revealsSentTransfer = false
    private var transferToReveal: String?
    private var revealsLatestTransactions = false
    private var headerCollapsed = false
    private var appeared = false
    private var invalidated = false
    private var paginationScrollObserver: Int?
    private var paginationScrollOffset: CGFloat = 0
    private var lastPaginationScrollRetry: CFTimeInterval = 0

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, opensCollectibles: Bool, stakingSource: WalletStakingSource) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.staking = WalletStakingSession(source: stakingSource)
        self.collectables = WalletCollectablesStage(context: context, environment: environment, walletContext: walletContext)
        self.gramTip = WalletHomeGramTip(context: context)
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)
        let images = LoomImagePipeline()
        self.images = images
        self.avatars = FeaturePeerAvatars.make(account: context.account, fallback: images, placeholderFont: { _ in .avatar(15) })
        let configuration = WalletConfiguration.with(appConfiguration: context.appConfiguration)
        var initial = WalletHomeState()
        initial.transferMinimumAmount = configuration.transferMinAmount
        initial.gaslessDailyTransfers = configuration.transferGaslessDailyLimit
        initial.selectedTab = opensCollectibles ? .collectibles : .transactions
        self.state = initial
        self.media = WalletHomeLoomMedia(context: context, environment: environment, stage: collectables, receive: { [weak self] source in
            self?.openReceive(source)
        }, openCollectible: { [weak self] collectible in
            self?.openCollectible(collectible)
        }, cardDidLayout: { [weak self] card in
            guard let self else { return }
            self.gramTip.update(cardView: card, address: self.media.cardData.address)
            self.intro.attach(card)
            self.collectables.attach(card: card)
        })
        self.media.gridHost = { [weak self] in self?.modal?.screen.view }
        self.media.onCollapseFraction = { [weak self] fraction in
            self?.collapse(fraction)
        }
        shimmerClock.onPlay = { [weak self] in
            self?.announceShimmer()
        }
        intro.attach(shimmerClock)
        WalletHomeLoomSession.registerImages(images)
        registerTransactionImages(images)
        collectables.limitReached = { [weak self] in
            guard let self else { return }
            self.environment.showModalText(for: self.context.window, text: L.wallet.controllerSaveCardFailed)
        }
        [waltBalanceDisposable, loadMoreDisposable, twoStepAuthDisposable, signingAccessDisposable, existingWaltBalanceDisposable, previousWalletsDisposable].forEach { actionsDisposable.add($0) }
    }

    deinit {
        invalidate()
    }

    func start() {
        actionsDisposable.add(staking.source.beginWalletUpdates())
        for name in [Notification.Name.modalStackDidChange, NSWindow.didChangeOcclusionStateNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: context.window, queue: .main) { [weak self] _ in
                self?.updateStakingVisibility()
            }
            actionsDisposable.add(ActionDisposable { NotificationCenter.default.removeObserver(observer) })
        }
        refreshTwoStepAuth()

        actionsDisposable.add((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App())
        |> map { WalletConfiguration.with(appConfiguration: $0) }
        |> deliverOnMainQueue).start(next: { [weak self] configuration in
            guard let self else { return }
            self.collectables.updateConfiguration(configuration)
            self.update { current in
                current.transferMinimumAmount = configuration.transferMinAmount
                current.gaslessDailyTransfers = configuration.transferGaslessDailyLimit
            }
        }))

        actionsDisposable.add((staking.source.walletState |> deliverOnMainQueue).start(next: { [weak self] walletState in
            self?.walletStateChanged(walletState)
        }))

        actionsDisposable.add((FeatureHiddenChatsHooks.context(for: context.account).visibility |> deliverOnMainQueue).start(next: { [weak self] visibility in
            self?.update { $0.hiddenChats = visibility }
        }))

        actionsDisposable.add((walletContext.tonConnectState
        |> map { !walletConnectedAppSessions($0.sessions).isEmpty }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] hasConnectedApps in
            self?.update { $0.hasConnectedApps = hasConnectedApps }
        }))

        refreshExistingWaltBalance()

        let earningsContext = context.engine.payments.peerStarsRevenueContext(peerId: context.peerId, ton: true)
        self.earningsContext = earningsContext
        actionsDisposable.add((earningsContext.state |> deliverOnMainQueue).start(next: { [weak self] revenueState in
            guard let availableBalance = revenueState.stats?.balances.availableBalance, availableBalance.currency == .ton else { return }
            self?.update { $0.availableEarnings = availableBalance.amount.value }
        }))

        refreshPreviousWalletsBalance()

        let environment = self.environment
        actionsDisposable.add((walletUIPeerView(peerId: context.peerId, postbox: context.account.postbox) |> deliverOnMainQueue).start(next: { [weak self] peer in
            self?.update { $0.accountName = peer.map { environment.peerTitle($0, compact: false).uppercased() } ?? "" }
        }))
    }

    func invalidate() {
        guard !invalidated else { return }
        invalidated = true
        stakingVisibility.set(false)
        actionsDisposable.dispose()
        gramTip.invalidate()
        shimmerListeners.removeAll()
        if let paginationScrollObserver {
            screen?.loomView?.removeScrollObserver(paginationScrollObserver)
        }
        media.removeGrid()
        collectables.invalidate()
        for animation in state.pendingTransferAnimations.values {
            animation.onFinished = nil
            animation.suspend()
        }
    }

    // MARK: state

    private func update(_ f: (inout WalletHomeState) -> Void) {
        var next = state
        f(&next)
        guard next != state else { return }
        state = next
        publish()
    }

    private func publish() {
        let record = WalletHomeLoomSession.record(state, environment: environment, accountPeerId: context.peerId, cache: transactionRecords)
        avatars.update(WalletHomeLoomSession.peers(state))
        media.update(collectibles: record.collectibles)
        media.update(transferAnimations: state.pendingTransferAnimations)
        for listener in listeners.values { listener(record.value) }
        media.update(card: record.card)
        collectables.update(state: state.walletState ?? staking.source.stateValue(), suppressed: state.suppressedCollectibleAddresses)
        DispatchQueue.main.async { [weak self] in
            self?.afterTransaction()
        }
    }

    func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextListener
        nextListener += 1
        listeners[id] = update
        let record = WalletHomeLoomSession.record(state, environment: environment, accountPeerId: context.peerId, cache: transactionRecords)
        media.update(collectibles: record.collectibles)
        media.update(transferAnimations: state.pendingTransferAnimations)
        update(record.value)
        return { [weak self] in self?.listeners[id] = nil }
    }

    func subscribeCollapse(_ update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextListener
        nextListener += 1
        collapseListeners[id] = update
        update(.bool(headerCollapsed))
        return { [weak self] in self?.collapseListeners[id] = nil }
    }

    func attach(_ call: LoomCall) {
        if screen == nil, let view = call.origin as? NSView {
            screen = LoomScreenController.owner(of: view)
        }
    }

    private func walletStateChanged(_ walletState: WalletContext.State) {
        let pendingTransferAnimations = observePendingTransfers(walletState)
        let previousWalletState = state.walletState
        if let error = walletState.cardStickerSaveError, error != previousWalletState?.cardStickerSaveError {
            walletShowCardSaveError(error, context: context, environment: environment)
        }
        let walletAddressChanged = previousWalletState != nil && previousWalletState?.walletAddress != walletState.walletAddress
        let reloadsPreviousWallets = walletAddressChanged || (previousWalletState != nil && previousWalletState?.phase != walletState.phase)
        if case let .wallet(previousInfo) = previousWalletState?.phase {
            switch walletState.phase {
            case let .wallet(info) where previousInfo.address == info.address && previousInfo.publicKey == info.publicKey:
                break
            default:
                abandonRestoration()
                revealsLatestTransactions = false
            }
        }
        var revealsTransfer = false
        if revealsSentTransfer, let previousTransactions = state.walletState?.transactions.items {
            let previousIds = Set(previousTransactions.map(\.presentationId))
            if let sent = walletState.transactions.items.first(where: { !previousIds.contains($0.presentationId) && walletShowsTransferAnimation($0) }) {
                revealsSentTransfer = false
                transferToReveal = sent.presentationId
                revealsLatestTransactions = false
                revealsTransfer = true
            }
        }
        update { current in
            let previousCollectibles = current.walletState?.collectibles
            current.walletState = walletState
            current.pendingTransferAnimations = pendingTransferAnimations
            current.updateSuppressedCollectibles(previous: previousCollectibles)
            if revealsTransfer {
                current.selectedTab = .transactions
            }
            if walletAddressChanged {
                current.previousWalletsBalance = 0
            }
        }
        if reloadsPreviousWallets {
            refreshPreviousWalletsBalance()
        }
    }

    private func observePendingTransfers(_ walletState: WalletContext.State) -> [String: WalletPendingTransferAnimation] {
        var animations = state.pendingTransferAnimations
        let transactions = Dictionary(walletState.transactions.items.map { ($0.presentationId, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, animation) in animations {
            switch walletObservePendingTransfer(transactions[id], isFlying: animation.isFlying, isVisible: animation.isVisible) {
            case let .keep(isPending):
                animation.isPending = isPending
            case .remove:
                animation.onFinished = nil
                animation.suspend()
                animations.removeValue(forKey: id)
            }
        }
        for transaction in walletState.transactions.items where walletShowsTransferAnimation(transaction) && animations[transaction.presentationId] == nil {
            animations[transaction.presentationId] = makePendingTransferAnimation(transaction)
        }
        return animations.filter { !$0.value.finished }
    }

    private func makePendingTransferAnimation(_ transaction: WalletContext.Transaction) -> WalletPendingTransferAnimation {
        let id = transaction.presentationId
        let animation = WalletPendingTransferAnimation(id: id, isCollectible: transaction.collectible != nil)
        animation.onChange = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.invalidated else { return }
                self.publish()
            }
        }
        animation.onFinished = { [weak self, weak animation] in
            DispatchQueue.main.async { [weak self, weak animation] in
                guard let self, let animation, !self.invalidated, self.state.pendingTransferAnimations[id] === animation else { return }
                self.update { $0.pendingTransferAnimations[id] = nil }
            }
        }
        return animation
    }

    // MARK: refreshes

    private func refreshTwoStepAuth() {
        twoStepAuthDisposable.set((context.engine.auth.twoStepAuthData()
        |> map(Optional.init)
        |> `catch` { _ in Signal<TwoStepAuthData?, NoError>.single(nil) }
        |> deliverOnMainQueue).start(next: { [weak self] data in
            guard let self else { return }
            if self.isAwaitingAccountProtection, data?.currentPasswordDerivation != nil {
                self.isAwaitingAccountProtection = false
                let environment = self.environment
                let window = self.context.window
                delay(0.4, closure: {
                    environment.showModalText(for: window, text: L.wallet.controllerAccountProtected, title: L.wallet.controllerPasswordSet)
                })
            }
            self.update { $0.hasTwoStepAuth = data.map { $0.currentPasswordDerivation != nil || $0.unconfirmedEmailPattern != nil } }
        }))
    }

    private func refreshExistingWaltBalance() {
        existingWaltBalanceDisposable.set((context.engine.wallet.getExistingWaltBalance() |> deliverOnMainQueue).start(next: { [weak self] balance in
            guard let self else { return }
            self.update { $0.existingWaltBalance = balance }
            if let balance, balance.hasBalance, let url = balance.url {
                self.openPendingWaltBalanceUrl(url)
            }
        }))
    }

    private func refreshPreviousWalletsBalance() {
        previousWalletsDisposable.set((walletContext.previousWallets(refreshBalances: true) |> deliverOnMainQueue).start(next: { [weak self] wallets in
            let balance = walletUniquePreviousWallets(wallets).reduce(Int64(0)) { $0 + ($1.balance ?? 0) }
            self?.update { $0.previousWalletsBalance = balance }
        }, error: { [weak self] _ in
            self?.update { $0.previousWalletsBalance = 0 }
        }))
    }

    private func refreshAdditionalBalances() {
        refreshExistingWaltBalance()
        refreshPreviousWalletsBalance()
        earningsContext?.reload()
    }

    // MARK: lifecycle

    func willAppear(_ view: NSView) {
        if paginationScrollObserver == nil, let screen = modal?.screen, let loomView = screen.loomView {
            self.screen = screen
            paginationScrollOffset = loomView.firstScroll()?.scrollOffset.y ?? 0
            paginationScrollObserver = loomView.addScrollObserver { [weak self] scroll in
                self?.retryPaginationAfterScroll(scroll)
                self?.media.refreshCollectibleVisibility()
            }
        }
        intro.begin(with: view, isReady: { [weak self] in
            guard let walletState = self?.state.walletState, case .wallet = walletState.phase else { return false }
            return walletDisplayBalance(walletState) != nil
        })
    }

    private func updateStakingVisibility() {
        let window = context.window
        let isVisible = !invalidated && modal != nil && window.occlusionState.contains(.visible)
            && activeModalControllers(for: window).last === modal
        stakingVisibility.set(isVisible)
        _ = screen?.loomView?.handle("stakingVisibility", [.bool(isVisible)])
    }

    func didAppear() {
        updateStakingVisibility()
        let tip = gramTip
        delay(max(0.35, (intro.endTime ?? 0) - CACurrentMediaTime()), closure: {
            tip.setVisible(true)
        })
        refreshTwoStepAuth()
        if appeared {
            refreshAdditionalBalances()
        }
        appeared = true
    }

    func didDisappear() {
        gramTip.setVisible(false)
    }

    // MARK: header

    private func collapse(_ fraction: CGFloat) {
        let collapsed = headerCollapsed ? fraction > 0.5 : fraction >= 0.6
        guard collapsed != headerCollapsed else { return }
        headerCollapsed = collapsed
        for listener in collapseListeners.values { listener(.bool(collapsed)) }
    }

    // MARK: reveal

    private func afterTransaction() {
        if let id = transferToReveal, state.selectedTab == .transactions, reveal(transactionId: id) {
            transferToReveal = nil
        }
        revealLatestTransactions()
    }

    private func revealLatestTransactions() {
        guard revealsLatestTransactions, screen != nil, state.selectedTab == .transactions else { return }
        revealsLatestTransactions = false
        let id = state.walletState.flatMap { walletVisibleTransactions($0.transactions.items).first?.presentationId }
        if let id, reveal(transactionId: id) {
            return
        }
        screen?.pageScroll(toY: 0)
    }

    @discardableResult
    private func reveal(transactionId id: String) -> Bool {
        guard let view = screen?.loomView, let scroll = view.firstScroll() else { return false }
        let elementId = WalletHomeLoomSession.transactionElementId(id)
        guard let rowOffset = view.contentOffset(of: elementId, in: scroll), let row = view.element(id: elementId) else { return false }
        let viewport = view.absoluteFrame(scroll)
        let frame = view.absoluteFrame(row)
        let top = viewport.minY + scroll.contentInsetTop
        let bottom = viewport.maxY - scroll.contentInsetBottom
        if frame.minY >= top && frame.maxY <= bottom {
            return true
        }
        view.scroll(scroll, toOffset: max(0, rowOffset - scroll.contentInsetTop - 16), animated: false)
        return true
    }

    private func showTransactions() {
        transferToReveal = nil
        revealsLatestTransactions = true
        if state.selectedTab == .transactions {
            revealLatestTransactions()
        } else {
            update { $0.selectedTab = .transactions }
        }
    }

    // MARK: actions

    private func setResolving(_ value: Bool) {
        update { $0.isResolvingSigningAccess = value }
    }

    private func abandonRestoration() {
        signingAccessDisposable.set(nil)
        restoreAuthorization.end()
        setResolving(false)
    }

    func subscribeShimmer(event: String, call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        let id = nextListener
        nextListener += 1
        shimmerListeners[id] = { wait, length in
            call.send(event, [.double(wait), .double(length)])
        }
        update(.bool(false))
        if let timing = shimmerClock.remaining(at: CACurrentMediaTime()) {
            shimmerListeners[id]?(timing.wait, timing.length)
        }
        return { [weak self] in self?.shimmerListeners[id] = nil }
    }

    private func announceShimmer() {
        guard let timing = shimmerClock.remaining(at: CACurrentMediaTime()) else { return }
        for listener in shimmerListeners.values {
            listener(timing.wait, timing.length)
        }
    }

    func openReceive(_ morphSource: (() -> NSView?)?) {
        guard let address = walletContext.stateValue.walletAddress else { return }
        let walletContext = self.walletContext
        if let controller = WalletReceiveController(context: context, environment: environment, walletContext: walletContext, address: address, appeared: { [weak self] in
            guard walletContext.stateValue.walletAddress == address else { return }
            self?.showTransactions()
        }) {
            showModal(with: controller, for: context.window, morphSource: morphSource)
        }
    }

    private var transferAnimation: WalletSendTransferAnimation {
        return { [weak self] id, source in
            guard let self, !self.invalidated else { return false }
            let transaction = self.staking.source.stateValue().transactions.items.first { $0.presentationId == id }
            guard walletAcceptsTransferAnimation(transaction, sourceWindowMissing: source.map { $0.window == nil } ?? false), let transaction else { return false }
            let animation = self.state.pendingTransferAnimations[id] ?? self.makePendingTransferAnimation(transaction)
            animation.isPending = transaction.status == .pending
            self.revealsSentTransfer = false
            self.transferToReveal = id
            self.revealsLatestTransactions = false
            if let source {
                animation.launch(source, at: CACurrentMediaTime())
            }
            if self.state.pendingTransferAnimations[id] === animation && self.state.selectedTab == .transactions {
                DispatchQueue.main.async { [weak self] in self?.afterTransaction() }
            } else {
                self.update {
                    $0.pendingTransferAnimations[id] = animation
                    $0.selectedTab = .transactions
                }
            }
            return true
        }
    }

    private func presentSend(_ morphSource: (() -> NSView?)?) {
        if let controller = WalletSendController(context: context, environment: environment, walletContext: walletContext, transferAnimation: transferAnimation) {
            showModal(with: controller, for: context.window, morphSource: morphSource)
        }
    }

    func send(_ morphSource: (() -> NSView?)? = nil) {
        guard !state.isResolvingSigningAccess else { return }
        revealsSentTransfer = true
        openSend(morphSource)
    }

    private func openSend(_ morphSource: (() -> NSView?)?) {
        let context = self.context
        let environment = self.environment
        let walletContext = self.walletContext
        switch walletContext.stateValue.phase {
        case let .wallet(info) where info.canSign:
            abandonRestoration()
            presentSend(morphSource)
        case let .wallet(info) where info.canExportPhrase:
            setResolving(true)
            signingAccessDisposable.set(walletRestoreSigningAccess(context: context, environment: environment, window: context.window, walletContext: walletContext, authorization: restoreAuthorization, retry: { [weak self] in
                self?.openSend(morphSource)
            }, next: { [weak self] in
                self?.setResolving(false)
                self?.presentSend(morphSource)
            }, failed: { [weak self] in
                self?.setResolving(false)
            }))
        case .wallet:
            environment.verifyAlert(for: context.window, header: L.wallet.controllerSecretPhraseRequired, information: L.wallet.controllerSecretPhraseRequiredToSend, ok: L.wallet.controllerProceed, cancel: L.wallet.controllerCancel, successHandler: { [weak self] _ in
                if let controller = WalletImportController(context: context, environment: environment, walletContext: walletContext, mode: .enterRecoveryPhrase, onImported: { [weak self] in
                    environment.showModalText(for: context.window, text: L.wallet.controllerWalletImportedInfo, title: L.wallet.controllerWalletImported)
                    self?.presentSend(morphSource)
                }) {
                    showModal(with: controller, for: context.window)
                }
            })
        case .restoring where walletContext.stateValue.walletAddress != nil:
            abandonRestoration()
            presentSend(morphSource)
        default:
            environment.showModalText(for: context.window, text: L.wallet.controllerStillSyncing)
        }
    }

    func openStaking(mode: String, amount: Value, closesAt: Value, morphSource: (() -> NSView?)? = nil) {
        guard !invalidated else { return }
        if mode == "stake" || mode == "unstake" {
            let unstake = mode == "unstake"
            if let form = makeWalletSendPresentation(context: context, environment: environment, walletContext: walletContext, initialAddress: nil, peer: nil,
                                                     transferAnimation: transferAnimation,
                                                     completed: { [weak self] in self?.showTransactions() }, staking: staking, unstake: unstake) as? ModalViewController {
                showModal(with: form, for: context.window, morphSource: morphSource)
            }
            return
        }
        staking.showSheet(context: context, mode: mode, amount: amount, closesAt: closesAt, morphSource: morphSource, onResult: { [weak self] result in
            guard result == "stake" || result == "unstake" else { return }
            Queue.mainQueue().async { [weak self] in
                self?.openStaking(mode: result, amount: .null, closesAt: .null)
            }
        })
    }

    func openTransaction(_ id: String, rowId: String?, morphSource: (() -> NSView?)?) {
        guard let transactions = state.walletState?.transactions.items,
              let transaction = Self.transaction(in: transactions, presentationId: id, rowId: rowId) else { return }
        openTransaction(transaction, morphSource: morphSource)
    }

    private func openTransaction(_ transaction: WalletContext.Transaction, morphSource: (() -> NSView?)?) {
        revealsSentTransfer = true
        let shown = walletTransactionHidingPeer(transaction, visibility: state.hiddenChats)
        if let controller = makeWalletTransactionController(context: context, environment: environment, walletContext: walletContext, subject: .transaction(shown), transferAnimation: transferAnimation, source: staking.source) {
            showModal(with: controller, for: context.window, morphSource: morphSource)
        }
    }

    func openCollectible(_ collectible: WalletContext.Collectible) {
        if let controller = WalletCollectibleDetailsController(context: context, environment: environment, walletContext: walletContext, collectible: collectible, cardStage: collectables, collectibleSent: { [weak self] address in
            self?.update { $0.suppressedCollectibleAddresses.insert(address) }
            self?.showTransactions()
        }) {
            showModal(with: controller, for: context.window)
        }
    }

    func loadMore() {
        let walletState = staking.source.stateValue()
        guard walletState.activeOperation == nil else { return }
        let hasCollectibles = walletState.collectibles.items.contains { !state.suppressedCollectibleAddresses.contains($0.address) }
        if state.selectedTab == .collectibles && (hasCollectibles || walletState.collectibles.canLoadMore) {
            guard walletState.collectibles.canLoadMore, !walletState.collectibles.isRefreshing, !walletState.collectibles.isLoadingMore else { return }
            loadMoreDisposable.set(walletContext.loadMoreCollectibles().start())
        } else {
            guard walletState.transactions.canLoadMore, !walletState.transactions.isLoadingMore,
                  state.continuousTransactionLoading || walletVisibleTransactions(walletState.transactions.items).isEmpty else { return }
            loadMoreDisposable.set(walletContext.loadMoreTransactions().start())
        }
    }

    func loadMoreIfNeeded() {
        let walletState = staking.source.stateValue()
        guard walletState.transactions.error == nil, walletState.collectibles.error == nil else { return }
        loadMore()
    }

    private func retryPaginationAfterScroll(_ scroll: Element) {
        let offset = min(max(0, scroll.scrollOffset.y), scroll.maxScrollOffset)
        defer { paginationScrollOffset = offset }
        guard offset > paginationScrollOffset, scroll.maxScrollOffset - offset < 240 else { return }
        let walletState = staking.source.stateValue()
        guard walletState.transactions.error != nil || walletState.collectibles.error != nil else { return }
        let now = CACurrentMediaTime()
        guard now - lastPaginationScrollRetry >= 0.05 else { return }
        lastPaginationScrollRetry = now
        loadMore()
    }

    func showMoreTransactions() {
        update { $0.continuousTransactionLoading = true }
        loadMore()
    }

    func selectTab(_ tab: WalletMainTab) {
        update { $0.selectedTab = tab }
    }

    func openAccountProtection() {
        isAwaitingAccountProtection = true
        environment.openAccountProtection()
    }

    func openEarnings() {
        AppActions.perform(.walletOpenTonEarnings, context)
    }

    func openSettings() {
        if let settings = WalletSettingsController(context: context, environment: environment, walletContext: walletContext) {
            showModal(with: settings, for: context.window)
        }
    }

    func openWaltBalance() {
        guard case let .wallet(info) = walletContext.stateValue.phase else { return }
        let window = context.window
        let environment = self.environment
        if let url = state.existingWaltBalance?.url {
            if let navigate = environment.prepareOnrampNavigation(url) {
                navigate()
            } else {
                environment.alert(for: window, info: L.unscoped.unknownError)
            }
            return
        }
        isAwaitingWaltBalanceUrl = true
        waltBalanceDisposable.set((showModalProgress(signal: context.engine.payments.createOnrampSession(provider: "wallet", cryptoCurrency: "gram", address: info.address, paymentMethod: "balance"), for: window)
        |> deliverOnMainQueue).start(next: { session in
            guard let navigate = environment.prepareOnrampNavigation(session.url) else {
                environment.alert(for: window, info: L.unscoped.unknownError)
                return
            }
            navigate()
        }, error: { _ in
            environment.alert(for: window, info: L.unscoped.unknownError)
        }))
    }

    private func openPendingWaltBalanceUrl(_ url: String) {
        guard isAwaitingWaltBalanceUrl else { return }
        isAwaitingWaltBalanceUrl = false
        if let navigate = environment.prepareOnrampNavigation(url) {
            navigate()
        }
    }

    func setCurrency(_ code: String) {
        guard let currency = WalletContext.FiatCurrency.allCases.first(where: { $0.code == code }) else { return }
        walletContext.setFiatCurrency(currency)
    }

    func openPasscode() {
        environment.openPasscodeSettings()
    }

    func openConnectedApps() {
        if let controller = WalletConnectedAppsController(context: context, environment: environment, walletContext: walletContext) {
            showModal(with: controller, for: context.window)
        }
    }

    func openInfo() {
        if let controller = WalletInfoController(context: context, environment: environment, walletContext: walletContext, mode: .wallet) {
            showModal(with: controller, for: context.window)
        }
    }

    func menu() -> Value {
        let walletState = walletContext.stateValue
        return .record([
            "hasConnectedApps": .bool(state.hasConnectedApps),
            "phase": Self.phaseName(walletState.phase),
            "selectedCurrency": .string(walletState.fiat.selectedCurrency.code),
            "currencies": .list(WalletContext.FiatCurrency.allCases.map { currency in
                .record(["code": .string(currency.code), "name": .string(walletCurrencyName(currency))])
            }),
        ])
    }

    // MARK: records

    struct Record {
        let value: Value
        let card: WalletHomeLoomMedia.Card
        let collectibles: [WalletContext.Collectible]
    }

    static func transactionElementId(_ presentationId: String, occurrence: Int = 0) -> String {
        let id = "tx_" + presentationId
        return occurrence == 0 ? id : "\(id)#\(occurrence)"
    }

    static func transaction(in transactions: [WalletContext.Transaction], presentationId: String, rowId: String?) -> WalletContext.Transaction? {
        let matches = walletVisibleTransactions(transactions).lazy.filter { $0.presentationId == presentationId }
        guard let rowId else { return matches.first }
        return matches.enumerated().first { transactionElementId(presentationId, occurrence: $0.offset) == rowId }?.element
    }

    static func peers(_ state: WalletHomeState) -> [Peer] {
        guard let walletState = state.walletState else { return [] }
        return walletVisibleTransactions(walletState.transactions.items).compactMap { transaction in
            switch walletTransactionHidingPeer(transaction, visibility: state.hiddenChats).peer {
            case let .user(peer, _, _): return peer._asPeer()
            case let .channel(peer, _, _): return peer._asPeer()
            default: return nil
            }
        }
    }

    private static func phaseName(_ phase: WalletContext.Phase?) -> Value {
        switch phase {
        case .wallet: return "wallet"
        case .empty: return "empty"
        case .creating: return "creating"
        case .restoring: return "restoring"
        case .failed: return "failed"
        case nil: return .null
        }
    }

    static func record(_ state: WalletHomeState, environment: WalletUIEnvironment, accountPeerId: PeerId, cache: WalletHomeTransactionRecordCache? = nil) -> Record {
        let address = state.walletState?.walletAddress ?? ""
        let displayBalance = state.walletState.flatMap(walletDisplayBalance)
        let fiatText = state.walletState.flatMap { walletFiatText($0, balance: displayBalance) }
        let card = WalletHomeLoomMedia.Card(balance: displayBalance ?? 0, fiatText: fiatText, name: state.accountName, address: address)

        let history = state.walletState?.transactions
        let transactions = walletVisibleTransactions(history?.items ?? []).map { walletTransactionHidingPeer($0, visibility: state.hiddenChats) }
        let inventory = state.walletState?.collectibles
        let collectibles = (inventory?.items ?? []).filter { !state.suppressedCollectibleAddresses.contains($0.address) }

        var counts: [String: Int] = [:]
        var hasPendingEffects = false
        var elementIds = Set<String>()
        let transactionRecords: [Value] = transactions.map { transaction in
            let occurrence = counts[transaction.presentationId, default: 0]
            counts[transaction.presentationId] = occurrence + 1
            let elementId = transactionElementId(transaction.presentationId, occurrence: occurrence)
            let animation = occurrence == 0 ? state.pendingTransferAnimations[transaction.presentationId] : nil
            hasPendingEffects = hasPendingEffects || animation != nil
            elementIds.insert(elementId)
            guard let cache else {
                return walletHomeTransactionRecord(transaction, elementId: elementId, walletAddress: address, environment: environment, animation: animation)
            }
            return cache.record(transaction, elementId: elementId, walletAddress: address, environment: environment, animation: animation)
        }
        cache?.prune(keeping: elementIds)

        let valueFields: [String: Value] = [
            "ready": true,
            "phase": phaseName(state.walletState?.phase),
            "balanceText": displayBalance.map { .string(formatTonAmountText($0, maxDecimalPositions: 2)) } ?? .null,
            "fiatText": fiatText.map(Value.string) ?? .null,
            "waltHasBalance": .bool(state.existingWaltBalance?.hasBalance == true),
            "earnings": state.availableEarnings.map { .int(Int($0)) } ?? .null,
            "earningsText": state.availableEarnings.map { .string(formatTonAmountText($0, maxDecimalPositions: nil)) } ?? .null,
            "previousBalance": .int(Int(state.previousWalletsBalance)),
            "previousBalanceText": .string(formatTonAmountText(state.previousWalletsBalance, maxDecimalPositions: 2)),
            "hasAddress": .bool(state.walletState?.walletAddress != nil),
            "walletAddress": address.isEmpty ? .null : .string(WalletContext.transferAddress(from: address, preserveBounce: true) ?? address),
            "resolvingSigningAccess": .bool(state.isResolvingSigningAccess),
            "accentLightness": .double(walletClassicAccent.lightness),
            "hasTwoStepAuth": state.hasTwoStepAuth.map(Value.bool) ?? .null,
            "tab": .string(state.selectedTab.rawValue),
            "collectibles": .list(collectibles.map { .string($0.address) }),
            "hasCollectibles": .bool(!collectibles.isEmpty),
            "hasGifts": .bool(collectibles.contains { $0.kind == .gift }),
            "canLoadMoreCollectibles": .bool(inventory?.canLoadMore == true),
            "refreshingCollectibles": .bool(inventory?.isRefreshing == true),
            "loadingMoreCollectibles": .bool(inventory?.isLoadingMore == true),
            "transactions": .list(transactionRecords),
            "hasPendingEffects": .bool(hasPendingEffects),
            "transferStars": walletHomeTransferStars,
            "transferSheen": walletHomeTransferSheen,
            "canLoadMore": .bool(history?.canLoadMore == true),
            "loadingMore": .bool(history?.isLoadingMore == true),
            "continuousLoading": .bool(state.continuousTransactionLoading),
            "minimumAmount": .string(formatTonAmountText(state.transferMinimumAmount, maxDecimalPositions: 9)),
            "freeTransfers": .int(Int(state.gaslessDailyTransfers)),
        ]
        let value: Value = .record(valueFields)
        return Record(value: value, card: card, collectibles: collectibles)
    }

    private func transactionCollectible(_ address: String) -> WalletContext.Transaction.CollectibleTransfer? {
        return state.walletState?.transactions.items.lazy.compactMap { $0.collectible }.first { $0.address == address }
    }

    private static func collectibleThumbnail(_ collectible: WalletContext.Transaction.CollectibleTransfer, context: any AccountContextProtocol, environment: WalletUIEnvironment, size: CGSize, scale: CGFloat, deliver: @escaping LoomImagePipeline.Deliver) -> (() -> Void)? {
        guard let file = walletCollectibleWebFile(collectible.thumbnail ?? collectible.image) else {
            deliver(nil, true)
            return nil
        }
        let arguments = TransformImageArguments(corners: ImageCorners(radius: 8), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsetsZero, scale: scale)
        let fetch = fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: file.resource)).start()
        let disposable = (environment.webFilePhoto(photo: file, scale: scale, useActualDimensions: true)
        |> deliverOnMainQueue).start(next: { data in
            deliver(data.execute(arguments, data.data)?.generateImage(), data.data.fullSizeComplete)
        })
        return {
            disposable.dispose()
            fetch.dispose()
        }
    }

    private func registerTransactionImages(_ images: LoomImagePipeline) {
        let thumbnailPrefix = "walletHome:collectible:"
        let giftPrefix = "walletHome:giftArt:"
        images.register(thumbnailPrefix) { [weak self] name, size, scale, deliver in
            guard let self, let collectible = self.transactionCollectible(String(name.dropFirst(thumbnailPrefix.count))) else {
                deliver(nil, true)
                return nil
            }
            return WalletHomeLoomSession.collectibleThumbnail(collectible, context: self.context, environment: self.environment, size: size, scale: scale, deliver: deliver)
        }
        images.register(giftPrefix) { [weak self] name, size, scale, deliver in
            guard let self, let collectible = self.transactionCollectible(String(name.dropFirst(giftPrefix.count))) else {
                deliver(nil, true)
                return nil
            }
            var finished = false
            var thumbnail: CGImage?
            let cancelThumbnail = WalletHomeLoomSession.collectibleThumbnail(collectible, context: self.context, environment: self.environment, size: size, scale: scale, deliver: { image, final in
                if image != nil {
                    thumbnail = image
                }
                if !finished {
                    deliver(image, false)
                }
            })
            let artwork = (WalletCollectibleArtworks.shared.artwork(walletTransactionDisplayCollectible(collectible), context: self.context)
            |> deliverOnMainQueue).start(next: { artwork in
                if let image = walletCollectibleCellImage(artwork, side: size.width, silhouette: false) {
                    finished = true
                    deliver(image, true)
                }
            }, completed: {
                if !finished {
                    finished = true
                    deliver(thumbnail, true)
                }
            })
            return {
                cancelThumbnail?()
                artwork.dispose()
            }
        }
    }

    static func registerImages(_ images: LoomImagePipeline) {
        images.register("walletHome:asset:") { name, _, _, deliver in
            let parts = name.dropFirst("walletHome:asset:".count).split(separator: ":").map(String.init)
            guard let asset = parts.first else {
                deliver(nil, true)
                return nil
            }
            let color: NSColor?
            switch parts.count > 1 ? parts[1] : "" {
            case "accent": color = walletClassicAccent
            case "red": color = theme.colors.redUI
            case "green": color = theme.colors.greenUI
            case "gray": color = theme.colors.grayText
            case "white": color = .white
            case "text": color = theme.colors.text
            default: color = nil
            }
            let image = asset == "stakingEarnings" ? walletStakingEarningsGlyph() : NSImage(named: asset)
            deliver(asset == "pendingGram" ? walletTransactionPendingGramIcon() : image?.precomposed(color), true)
            return nil
        }
        images.register("walletHome:pendingMask") { _, _, _, deliver in
            deliver(walletTransactionPendingMaskImage(), true)
            return nil
        }
        images.register("wallet.star.") { name, _, _, deliver in
            deliver(Int(name.dropFirst("wallet.star.".count)).flatMap(walletPendingTransferStarImage), true)
            return nil
        }
        images.register("walletHome:avatar:") { name, _, _, deliver in
            let kind = String(name.dropFirst("walletHome:avatar:".count))
            switch kind {
            case "keyChange": deliver(walletTransactionKeyChangeImage(), true)
            case "incoming": deliver(walletTransactionAvatarImage(direction: .incoming), true)
            case "outgoing": deliver(walletTransactionAvatarImage(direction: .outgoing), true)
            case "incoming:exchange": deliver(walletTransactionAvatarImage(direction: .incoming, showsExchange: true), true)
            case "outgoing:exchange": deliver(walletTransactionAvatarImage(direction: .outgoing, showsExchange: true), true)
            case "unknown": deliver(walletTransactionAvatarImage(direction: .unknown), true)
            default:
                if kind.hasPrefix("onramp:") {
                    deliver(walletTransactionOnrampImage(providerName: String(kind.dropFirst("onramp:".count))), true)
                } else {
                    deliver(nil, true)
                }
            }
            return nil
        }
    }

    private static func morphSource(_ id: String, call: LoomCall) -> (() -> NSView?)? {
        guard let view = call.origin as? LoomView else { return nil }
        return { [weak view] in view?.interactionView(id: id) }
    }

    private static func actionMorphSource(_ id: String, call: LoomCall) -> (() -> NSView?)? {
        guard let view = call.origin as? LoomView else { return nil }
        return { [weak view] in
            guard let source = view?.interactionView(id: id) else { return nil }
            source.layer?.cornerRadius = source.bounds.height / 2
            return source
        }
    }

    static func make(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, opensCollectibles: Bool, stakingSource: WalletStakingSource) -> (session: WalletHomeLoomSession, libraries: LoomLibraries) {
        let session = WalletHomeLoomSession(context: context, environment: environment, walletContext: walletContext, opensCollectibles: opensCollectibles, stakingSource: stakingSource)
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        session.staking.implement(libraries, visibility: session.stakingVisibility.get(), includesHistory: true)
        libraries.implementAction("walletHome.openStaking") { [weak session] args, call in
            guard let mode = args.first?.asString else { return }
            let source = args.count > 3 ? args[3].asString.flatMap { morphSource($0, call: call) } : nil
            session?.openStaking(mode: mode, amount: args.count > 1 ? args[1] : .null, closesAt: args.count > 2 ? args[2] : .null, morphSource: source)
        }
        libraries.implementSource("walletHome.state") { [weak session] _, call, update in
            guard let session else { return {} }
            session.attach(call)
            return session.subscribe(update)
        }
        libraries.implementSource("walletHome.shimmer") { [weak session] args, call, update in
            session?.subscribeShimmer(event: args.first?.text ?? "", call: call, update: update) ?? {}
        }
        libraries.implementSource("walletHome.cardCollapsed") { [weak session] _, _, update in
            session?.subscribeCollapse(update) ?? {}
        }
        libraries.implement("walletHome.menu") { [weak session] _ in
            session?.menu() ?? .null
        }
        libraries.implementAction("walletHome.openTransaction") { [weak session] args, call in
            guard let id = args.first?.asString else { return }
            let row = args.dropFirst().first?.asString
            session?.openTransaction(id, rowId: row, morphSource: morphSource(row ?? transactionElementId(id), call: call))
        }
        libraries.implementAction("walletHome.receive") { [weak session] _, call in
            session?.openReceive(actionMorphSource("actionReceive", call: call))
        }
        libraries.implementAction("walletHome.send") { [weak session] _, call in
            session?.send(actionMorphSource("actionSend", call: call))
        }
        libraries.implementAction("walletHome.loadMore") { [weak session] _, _ in
            session?.loadMore()
        }
        libraries.implementAction("walletHome.loadMoreIfNeeded") { [weak session] _, call in
            session?.attach(call)
            session?.loadMoreIfNeeded()
        }
        libraries.implementAction("walletHome.showMoreTransactions") { [weak session] _, _ in
            session?.showMoreTransactions()
        }
        libraries.implementAction("walletHome.selectTab") { [weak session] args, _ in
            session?.selectTab(args.first?.text == "collectibles" ? .collectibles : .transactions)
        }
        libraries.implementAction("walletHome.openAccountProtection") { [weak session] _, _ in
            session?.openAccountProtection()
        }
        libraries.implementAction("walletHome.openBanner") { [weak session] args, _ in
            switch args.first?.text {
            case "walt": session?.openWaltBalance()
            case "earnings": session?.openEarnings()
            case "previousWallets": session?.openSettings()
            default: break
            }
        }
        libraries.implementAction("walletHome.setCurrency") { [weak session] args, _ in
            session?.setCurrency(args.first?.text ?? "")
        }
        libraries.implementAction("walletHome.openPasscode") { [weak session] _, _ in
            session?.openPasscode()
        }
        libraries.implementAction("walletHome.openSettings") { [weak session] _, _ in
            session?.openSettings()
        }
        libraries.implementAction("walletHome.openConnectedApps") { [weak session] _, _ in
            session?.openConnectedApps()
        }
        libraries.implementAction("walletHome.openInfo") { [weak session] _, _ in
            session?.openInfo()
        }
        libraries.implementAction("wallet.openUrl") { args, _ in
            guard let url = args.first?.text, !url.isEmpty else { return }
            environment.openExternalURL(url)
        }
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

@available(macOS 10.15, *)
private func presentWallet(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext?, for window: Window, morphSource: (() -> NSView?)?, analyticsContext: AnalyticsContext?, opensCollectibles: Bool, opensStaking: Bool) {
    guard let walletContext = walletContext else {
        return
    }

    let presentation = analyticsContext?.beginPresentation()
    let prepare: (ModalViewController) -> ModalViewController = { controller in
        if let analyticsContext {
            controller.analyticsContext = analyticsContext
            (controller as? LoomModalController)?.screen.analyticsContext = analyticsContext
            let onDeinit = controller.onDeinit
            controller.onDeinit = {
                onDeinit?()
                presentation?.end()
            }
        }
        return controller
    }

    let source = WalletStakingSource.make(wallet: walletContext, context: context, environment: environment)
    switch source.stateValue().phase {
    case .restoring, .empty, .creating, .wallet:
        if let wallet = makeWalletController(context: context, environment: environment, walletContext: walletContext, opensCollectibles: opensCollectibles, opensStaking: opensStaking, stakingSource: source) {
            showModal(with: prepare(wallet), for: window, morphSource: morphSource)
        } else {
            presentation?.end()
        }
    case let .failed(error):
        let errorText: String
        switch error {
        case .identityMismatch:
            errorText = L.wallet.controllerErrorDataMismatch
        case .corrupted, .unsupportedVersion:
            errorText = L.wallet.controllerErrorDataUnreadable
        case .keychainStatus:
            errorText = L.wallet.controllerErrorStorageUnavailable
        }
        if let settings = WalletSettingsController(context: context, environment: environment, walletContext: walletContext) {
            showModal(with: prepare(settings), for: window)
        }
        environment.alert(for: window, info: errorText)
    }
}
