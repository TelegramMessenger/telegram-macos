import Foundation
import WebKit
import UserNotifications
import TGUIKit
import LoomCore
import LoomUI
import LoomPlugins
import ChatListUI
import AIAssistantUI
import AppAnalytics
import InputDataUI
import SwiftSignalKit
import Postbox
import TelegramCore
import HiddenChats
import Localization
import InAppSettings
import LockdownMode
import TelegramMediaUtils
import IOKit
import StoriesUI
import PrivateCallScreen
import DetectSpeech
import WalletContext
import LocalAnimations
import EmojiData
import AppKit
import PasscodeUI
import WidgetUI
import TelegramContext
import ChatModeTypes
import TelegramUtils
import ChatUI
import AlertsUI
import AudioPlayerUI
import AuthUI
import CallsUI
import EntertainmentUI
import GalleryUI
import GroupCallScreenUI
import QuickSwitcher
import SidebarUI
import TelegramCallsCore
import TelegramTheme
import WalletUI
import WebAppUI

func isEmptyChatPane(_ controller: ViewController) -> Bool {
    return controller is EmptyChatViewController || (controller as? LoomScreenController)?.screenId == "widget.emptychat" || controller is TelegramLoomPluginEmptyChatController
}


func navigateToChat(navigation: NavigationViewController?, context: AccountContext, chatLocation:ChatLocation, mode: ChatMode = .history, focusTarget:ChatFocusTarget? = nil, initialAction: ChatInitialAction? = nil, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>? = nil, additional: Bool = false, animated: Bool = true, navigationStyle: ViewControllerStyle? = nil, instantSelection: Bool = false, newsRecommendationVisit: NewsRecommendationVisit? = nil, canPresent: (() -> Bool)? = nil, callback:@escaping(ChatController)->Void = { _ in }) {
    navigateToChat(navigation: navigation, context: context, chatLocation: chatLocation, mode: mode, focusTarget: focusTarget, initialAction: initialAction, chatLocationContextHolder: chatLocationContextHolder, additional: additional, animated: animated, navigationStyle: navigationStyle, callback: callback, analyticsContext: nil, newsRecommendationVisit: newsRecommendationVisit, instantSelection: instantSelection, canPresent: canPresent)
}

func navigateToChat(navigation: NavigationViewController?, context: AccountContext, chatLocation:ChatLocation, mode: ChatMode = .history, focusTarget:ChatFocusTarget? = nil, initialAction: ChatInitialAction? = nil, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>? = nil, additional: Bool = false, animated: Bool = true, navigationStyle: ViewControllerStyle? = nil, callback:@escaping(ChatController)->Void = { _ in }, analyticsContext inheritedAnalyticsContext: AnalyticsContext?, newsRecommendationVisit: NewsRecommendationVisit? = nil, instantSelection: Bool = false, canPresent: (() -> Bool)? = nil) {
        
    let context = appDelegate?.supportAccountContextValue?.getExternalContext(peerId: chatLocation.peerId, accountId: context.account.id) ?? context
    
    let analyticsContext = inheritedAnalyticsContext.map {
        Analytics.shared.captureContext(engine: context.engine, peerId: chatLocation.peerId, inherited: $0)
    }
    let presentation = analyticsContext?.beginPresentation()
    defer { presentation?.end() }
    let navigation = context.isExternal ? context.bindings.rootNavigation() : navigation
    
    context.window.makeKeyAndOrderFront(nil)
    
    let open:(ChatLocation, ChatInitialAction?, ChatMode)->Void = { [weak navigation] location, initialAction, mode in
        
        let delivery = analyticsContext?.beginPresentation()
        defer { delivery?.end() }
        guard let navigation, canPresent?() != false else { return }
        let current = navigation.controller as? ChatController
        
        if current?.chatLocation == location, additional, current?.mode == .history || current?.mode.threadMode != nil {
            if let analyticsContext { current?.inheritAnalyticsContext(analyticsContext) }
            current?.scrollup(force: true)
            current?.chatInteraction.invokeInitialAction(action: initialAction)
            return
        }
        let controller: ChatController = chatNavigationChild(analyticsContext: analyticsContext) {
            if additional {
                return ChatAdditionController(context: context, chatLocation: location, mode: mode, focusTarget: focusTarget, initialAction: initialAction, chatLocationContextHolder: chatLocationContextHolder)
            } else if mode == .scheduled {
                return ChatScheduleController(context: context, chatLocation: location, mode: mode, focusTarget: focusTarget, initialAction: initialAction, chatLocationContextHolder: chatLocationContextHolder)
            } else {
                return ChatController(context: context, chatLocation: location, mode: mode, focusTarget: focusTarget, initialAction: initialAction, chatLocationContextHolder: chatLocationContextHolder)
            }
        }
        controller.newsRecommendationVisit = newsRecommendationVisit
        if let canPresent, let navigation = navigation as? MajorNavigationController {
            navigation.push(controller, animated, style: navigationStyle, while: canPresent)
        } else {
            navigation.push(controller, animated, style: navigationStyle)
        }
        callback(controller)

    }
    
    var signal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: chatLocation.peerId)) |> take(1) |> deliverOnMainQueue
    if let analyticsContext { signal = analyticsContext.preservingPresentation(signal) }
    
    _ = signal.start(next: { peer in
        guard canPresent?() != false else { return }
        
        let checkNext: (Peer) -> Void = { _ in
            let showChat = { open(chatLocation, initialAction, mode) }
            if (navigation?.controller as? ChatController)?.chatLocation.peerId == chatLocation.peerId {
                showChat()
            } else {
                confirmLockdownChat(context: context, peerId: chatLocation.peerId, open: showChat)
            }
        }
        
        if let peer = peer?._asPeer() {
            if peer.isCommunity {
                if let controller = CommunityListLoomController(context, communityId: peer.id) {
                    let child = chatNavigationChild(analyticsContext: analyticsContext) { controller }
                    context.bindings.mainViewController.chatList.navigationController?.push(child, !instantSelection)
                }
                return
            }
            if peer.hasSensitiveContent(platform: "ios", contentSettings: context.contentSettings) {
                if !context.contentConfig.sensitiveContentEnabled, context.contentConfig.canAdjustSensitiveContent {
                    let need_verification = context.appConfiguration.getBoolValue("need_age_video_verification", orElse: false)
                    
                    if need_verification {
                        guard let modal = LoomScreens.modal("account.verifyage", context: context, state: ["country": .string(context.appConfiguration.getStringValue("verify_age_country", orElse: ""))]) else { return }
                        let controller = chatNavigationChild(analyticsContext: analyticsContext) { modal }
                        showModal(with: controller, for: context.window)
                        return
                    }
                }
                if context.contentConfig.sensitiveContentEnabled {
                    checkNext(peer)
                } else {
                    let consent = ChatNavigationConsent(analyticsContext: analyticsContext)
                    verifyAlert(for: context.window, header: L.chat.sensitiveContent, information: L.chat.sensitiveContentConfirm, ok: L.chat.sensitiveContentConfirmOk, option: context.contentConfig.canAdjustSensitiveContent ? L.chat.sensitiveContentConfirmThird : nil, optionIsSelected: false, successHandler: { result in
                        consent.resolve {
                            if result == .thrid {
                                let _ = updateRemoteContentSettingsConfiguration(postbox: context.account.postbox, network: context.account.network, sensitiveContentEnabled: true).start()
                            }
                            checkNext(peer)
                        }
                    }, cancelHandler: {
                        consent.resolve {}
                    }, onDeinit: {
                        consent.dismissed()
                    })
                }
            } else {
                checkNext(peer)
            }
        }
    })
}

private func chatNavigationChild<T: ViewController>(analyticsContext: AnalyticsContext?, create: () -> T) -> T {
    let presentation = analyticsContext?.beginPresentation()
    let controller = create()
    guard let analyticsContext else { return controller }
    if let chat = controller as? ChatController {
        chat.inheritAnalyticsContext(analyticsContext)
        presentation?.end()
    } else {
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

private final class ChatNavigationConsent {
    private let context: AnalyticsContext?
    private let presentation: AnalyticsPresentation?
    private var resolved = false
    private var dismissalScheduled = false

    init(analyticsContext: AnalyticsContext?) {
        context = analyticsContext
        presentation = analyticsContext?.beginPresentation()
    }

    func resolve(_ action: () -> Void) {
        guard !resolved else { return }
        resolved = true
        let delivery = context?.beginPresentation()
        defer { delivery?.end() }
        action()
    }

    func dismissed() {
        guard !dismissalScheduled else { return }
        dismissalScheduled = true
        DispatchQueue.main.async {
            self.resolved = true
            self.presentation?.end()
        }
    }
}

private final class AuthModalController : ModalController {
    var onEscape: (() -> KeyHandlerResult)?

    override var background: NSColor {
        return theme.colors.background
    }
    override var dynamicSize: Bool {
        return true
    }
    override var closable: Bool {
        return false
    }
    
    override func measure(size: NSSize) {
        self.modal?.resize(with: NSMakeSize(size.width, size.height), animated: false)
    }

    override func escapeKeyAction() -> KeyHandlerResult {
        return onEscape?() ?? super.escapeKeyAction()
    }
}





final class UnauthorizedApplicationContext {
    let account: UnauthorizedAccount
    let rootController: MajorNavigationController
    let window:Window
    let modal: ModalController
    let sharedContext: SharedAccountContext
    
    private let updatesDisposable: DisposableSet = DisposableSet()
    private let authSession: AuthSession
    
    
    init?(window:Window, sharedContext: SharedAccountContext, account: UnauthorizedAccount, otherAccountPhoneNumbers: ((String, AccountRecordId, Bool)?, [(String, AccountRecordId, Bool)])) {

        
        window.maxSize = NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude)
        window.minSize = NSMakeSize(380, 550)
        
        updatesDisposable.add(managedAppConfigurationUpdates(accountManager: sharedContext.accountManager, network: account.network).start())
                        
        
        if window.frame.height < window.minSize.height || window.frame.width < window.minSize.width {
            window.setFrame(NSMakeRect(window.frame.minX, window.frame.minY, window.minSize.width, window.minSize.height), display: true)
            window.center()
        }


        guard let auth = AuthController(account, sharedContext: sharedContext, otherAccountPhoneNumbers: otherAccountPhoneNumbers) else {
            return nil
        }
        self.authSession = auth.session
        self.account = account
        self.window = window
        self.sharedContext = sharedContext
        self.rootController = MajorNavigationController(type(of: auth.controller), auth.controller, window)
        rootController._frameRect = NSMakeRect(0, 0, window.frame.width, window.frame.height)

        let authModal = AuthModalController(rootController)
        authModal.onEscape = { [weak controller = auth.controller] in
            (controller as? LoomScreenController)?.handle("escape") == true ? .invoked : .rejected
        }
        self.modal = authModal
        rootController.alwaysAnimate = true

        account.shouldBeServiceTaskMaster.set(.single(.now))
        #if DEBUG
        OfflineAccountSeed.runIfRequested(account: account, accountManager: sharedContext.accountManager)
        #endif
    }
    
    func applyExternalLoginCode(_ code: String) {
        authSession.applyExternalLoginCode(code)
    }
    
    deinit {
        account.shouldBeServiceTaskMaster.set(.single(.never))
        updatesDisposable.dispose()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    
    
}


enum ApplicationContextLaunchAction {
    case openChat(PeerId)
    case navigate(ViewController)
    case preferences
    case story(PeerId)
}


extension LoomSplitView {
    fileprivate var layoutState: SplitViewState {
        get { state.legacy }
        set { state = newValue.loom }
    }

    fileprivate func installDelegate(_ delegate: AuthorizedApplicationContext) {
        self.delegate = delegate
    }

    fileprivate func contains(controller: ViewController) -> Bool { contains(pane: controller) }

    fileprivate func insertController(controller: ViewController, proportion: SplitProportion, at index: Int) {
        insert(pane: controller, proportion: LoomSplitProportion(min: proportion.min, max: proportion.max), at: index)
    }

    fileprivate func removeController(controller: ViewController) { remove(pane: controller) }

    fileprivate func updateStartSize(size: NSSize, controller: ViewController) { updateStartSize(size: size, pane: controller) }
}

final class ApplicationContainerView: View {
    fileprivate let splitView: LoomSplitView
    fileprivate let backgroundView: BackgroundView
    fileprivate var splitLayout: MainSplitLoomLayout?

    required init(frame frameRect: NSRect) {
        let bounds = NSRect(origin: .zero, size: frameRect.size)
        let layout = MainSplitLoomLayout.current
        let split = LoomSplitView(frame: bounds)
        split.sidebarSide = layout.sidebarSide
        split.collapseToSingle = true
        split.setProportion(LoomSplitProportion(min: 650, max: 1250), state: .dual)
        splitLayout = layout
        splitView = split
        backgroundView = BackgroundView(frame: bounds)
        backgroundView.useSharedAnimationPhase = false
        super.init(frame: frameRect)
        addSubview(backgroundView)
        addSubview(splitView)
        autoresizingMask = [.width, .height]
        splitView.layer?.cornerRadius = 0
    }

    var backgroundMode: TableBackgroundMode {
        get { return backgroundView.backgroundMode }
        set { backgroundView.backgroundMode = newValue }
    }

    required init?(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = .clear
    }

    func setSplitHidden(_ hidden: Bool) {
        splitView.isHidden = hidden
    }

    fileprivate func setTrailing(pane: LoomSplitPane?, width: CGFloat, minimumLeadingWidth: CGFloat, animated: Bool, overlayWhenNarrow: Bool, replacementIsPop: Bool, owner: ViewController?) {
        splitView.setTrailing(pane: pane, width: width, minimumLeadingWidth: minimumLeadingWidth, animated: animated, overlayWhenNarrow: overlayWhenNarrow, replacementIsPop: replacementIsPop, owner: owner)
    }

    private func matchSuperviewBounds() {
        guard let superview = self.superview else {
            return
        }
        if !NSEqualRects(self.frame, superview.bounds) {
            self.frame = superview.bounds
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        matchSuperviewBounds()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        matchSuperviewBounds()
        let frame = bounds
        if backgroundView.frame != frame { backgroundView.frame = frame }
        if splitView.frame != frame { splitView.frame = frame }
    }
}

struct TrailingSidebarStack {
    enum Pane: Equatable {
        case topics
        case emoji
    }

    private var panes: [Pane] = []

    mutating func show(_ pane: Pane) {
        hide(pane)
        panes.append(pane)
    }

    mutating func hide(_ pane: Pane) {
        panes.removeAll { $0 == pane }
    }

    func selected(topics: Bool, emoji: Bool, compact: Bool) -> Pane? {
        if compact {
            return topics ? .topics : nil
        }
        return panes.last(where: { $0 == .topics ? topics : emoji }) ?? (topics ? .topics : (emoji ? .emoji : nil))
    }
}

final class AuthorizedApplicationContext: NSObject, LoomSplitViewDelegate {
    
        
    var rootView: View {
        return view
    }
    
    let context: AccountContext
    private let window:Window
    private let view:ApplicationContainerView
    private let leftController:MainViewController
    private let rightController:MajorNavigationController
    private let emptyController: ViewController
    private var hiddenEmptyController: ViewController?
    private var pluginEmptyController: TelegramLoomPluginEmptyChatController?
    private var endedPluginEmptyKey: String?
    private var currentEmptyController: ViewController {
        return self.hiddenEmptyController ?? self.pluginEmptyController ?? self.emptyController
    }

    func updateHiddenChatsMode(_ isPrivate: Bool, card: WidgetHiddenSpaceCard?) {
        let previous = self.currentEmptyController
        if isPrivate, let card = card {
            self.hiddenEmptyController = EmptyChatLoomController(context: context, hiddenSpace: card) ?? EmptyChatViewController(context, hiddenSpace: card)
        } else {
            self.hiddenEmptyController = nil
        }
        self.context.cancelGlobalSearch.set(true)
        if self.rightController.defaultEmpty === previous {
            self.rightController.defaultEmpty = self.currentEmptyController
        }
        if self.rightController.empty === previous {
            self.rightController.empty = self.currentEmptyController
        }
        self.rightController.gotoEmpty(false)
    }
    
    private var entertainment: EntertainmentViewController?
    private var entertainmentSidebar: EntertainmentSidebarPane?
    private weak var forumSidebarOwner: ViewController?
    private var forumSidebarController: ViewController?
    private var forumSidebarOpen = false
    private var trailingSidebarStack = TrailingSidebarStack()
    private var sidebarResizeScheduled = false
    private var windowChromeScheduled = false
    private var loomPluginDock: TelegramLoomPluginDockPane?
    private weak var loomPluginDockOwner: ChatController?

    private var foldersSidebarController: LeftSidebarController?
    private var liveSplitLayout: MainSplitLoomLayout.Observation?
    
    private let loggedOutDisposable = MetaDisposable()
    private let altTabPreloadDisposable = MetaDisposable()
    
    private let suggestedLocalizationDisposable = MetaDisposable()
    private let alertsDisposable = MetaDisposable()
    private let termDisposable = MetaDisposable()
    private let someActionsDisposable = DisposableSet()
    private let clearReadNotifiesDisposable = MetaDisposable()
    private let clearRemotelyReadNotifiesDisposable = DisposableSet()
    private let appUpdateDisposable = MetaDisposable()
    private let updateFoldersDisposable = MetaDisposable()
    private let globalPeerDisposable = MetaDisposable()
    private let tonConnectPresentationDisposable = MetaDisposable()
    private let tonConnectOperationDisposable = MetaDisposable()
    private var tonConnectRequestId: String?
    private var tonConnectDismiss: (() -> Void)?
    private var tonConnectDiagnosticId: UUID?
    private var tonConnectDiagnosticClose: (() -> Void)?
    private var tonConnectClosing = false
    private var tonConnectCancelled = false
    private var tonConnectHolderStorage: Any?
    private var isInFullScreenTransition: Bool = false
    private var pendingApplyWindowChrome: Bool = false

    private var appliedChromeMode: Window.ChromeMode?
    private let _ready:Promise<Bool> = Promise()
    var ready: Signal<Bool, NoError> {
        return _ready.get() |> filter { $0 } |> take (1)
    }
    
    func applyNewTheme() {
        rightController.backgroundColor = .clear
        applyEffectiveBackgroundMode()
        view.updateLocalizationAndTheme(theme: theme)
    }

    /// The most recently pushed chat background mode (from the active ChatController).
    private var currentChatBackgroundMode: TableBackgroundMode?
    /// Whether a chat is currently selected (driven by `globalPeerHandler`). When
    /// false, the chat-specific background is ignored and we fall back to the
    /// global theme background — even if a ChatController is still on the
    /// navigation stack underneath some other pushed controller (PeerInfo etc).
    private var hasSelectedChatPeer: Bool = false

    /// Called by ChatController to push its effective background up to the
    /// window-level BackgroundView. The push is REMEMBERED but only takes effect
    /// while a chat is selected (`hasSelectedChatPeer == true`).
    func setGlobalBackgroundMode(_ mode: TableBackgroundMode?) {
        currentChatBackgroundMode = mode
        applyEffectiveBackgroundMode()
    }

    private func applyEffectiveBackgroundMode() {
        if hasSelectedChatPeer, let mode = currentChatBackgroundMode {
            view.backgroundMode = mode
        } else {
            view.backgroundMode = theme.controllerBackgroundMode
        }
    }
    
    @available(macOS 10.15, *)
    private final class TonConnectHolder {
        var completion: ((Result<Void, WalletContext.WalletError>) -> Void)?
        var latestState: WalletContext.TonConnectState?
        var returnTarget: WalletContext.TonConnectReturn?
    }

    @available(macOS 10.15, *)
    private var tonConnectHolder: TonConnectHolder {
        if let existing = self.tonConnectHolderStorage as? TonConnectHolder {
            return existing
        }
        let holder = TonConnectHolder()
        self.tonConnectHolderStorage = holder
        return holder
    }

    private var launchAction: ApplicationContextLaunchAction?
    
    init(window: Window, context: AccountContext, launchSettings: LaunchSettings, callSession: PCallSession?, groupCallContext: GroupCallContext?, inlinePlayerContext: InlineAudioPlayerView.ContextObject?, folders: ChatListFolders?) {
        
        self.context = context
        RemoteAnimations.shared.attach(account: context.account)
        EmojiPanelStore.shared.warm()
        PeerCallChromePrewarm.prepare()
        #if DEBUG
        RemoteAnimationsUploader.runIfRequested(account: context.account)
        #endif
        emptyController = EmptyChatLoomController(context: context) ?? EmptyChatViewController(context)
        
        self.window = window
        
        if !window.initFromSaver {
            window.setFrame(NSMakeRect(0, 0, 800, 650), display: true)
            window.center()
        }
        
        window.maxSize = NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude)
        window.minSize = NSMakeSize(380, 550)

        
        context.account.importableContacts.set(.single([:]))
        
        self.view = ApplicationContainerView(frame: window.contentView!.bounds)
        
      
        rightController = MajorNavigationController(ChatController.self, emptyController, context.window);
        _ = HiddenChatsContext.context(for: context.account)
        HiddenChatsCoordinator.shared.reconcilePins(context: context)
        rightController.set(header: NavigationHeader(52, initializer: { header, contextObject, view -> (NavigationHeaderView, CGFloat) in
            let newView = view ?? InlineAudioPlayerView(header)
            newView.update(with: contextObject)
            return (newView, 52)
        }))
        
        
        rightController.set(callHeader: CallNavigationHeader(47, initializer: { [weak context] header, contextObject, view -> (NavigationHeaderView, CGFloat) in
            let environment = context?.loomUI ?? telegramLoomUI
            guard let view = (view as? CallNavigationLoomView) ?? CallNavigationLoomView(header, environment: environment) else {
                fatalError("calls.navigationbar missing")
            }
            if let group = contextObject as? GroupCallContext {
                view.update(with: group, binding: group.navigationLoomBinding)
                return (view, 47)
            }
            if let session = contextObject as? PCallSession {
                view.update(with: session, binding: CallNavigationLoomView.binding(for: session))
                return (view, 47)
            }
            fatalError("not supported")
        }))
        
        window.rootViewController = rightController
        
        leftController = MainViewController(context);

                
        
        super.init()
        

                
        context.bindings = AccountContextBindings(rootNavigation: { [weak self] () -> MajorNavigationController in
            guard let `self` = self else {
                return MajorNavigationController(ViewController.self, ViewController(), window)
            }
            return self.rightController
        }, mainController: { [weak self] () -> MainViewController in
            guard let `self` = self else {
                fatalError("Cannot use bindings. Application context is not exists")
            }
            return self.leftController
        }, globalSearch: { [weak self] search, peerId, cached in
            guard let `self` = self else {
                fatalError("Cannot use bindings. Application context is not exists")
            }
            self.leftController.tabController.select(index: self.leftController.chatIndex)
            self.leftController.globalSearch(search, peerId: peerId, cached: cached)
        }, entertainment: { [weak self, weak context] () -> EntertainmentViewController in
            guard let context = context else {
                fatalError("Cannot use bindings. Account context is not exists")
            }
            guard let `self` = self else {
                return EntertainmentViewController.init(size: NSZeroSize, context: context)
            }
            if self.entertainment == nil {
                self.entertainment = EntertainmentViewController(size: NSMakeSize(350, 350), context: self.context)
            }
            return self.entertainment!
        }, switchSplitLayout: { [weak self] state in
            guard let `self` = self else {
                fatalError("Cannot use bindings. Application context is not exists")
            }
            self.view.splitView.layoutState = state
            self.view.splitView.needsLayout = true
        }, needFullsize: { [weak self] in
            self?.view.splitView.needFullsize()
        }, displayUpgradeProgress: { progress in

        })

        context.bindings.setGlobalBackgroundMode = { [weak self] mode in
            self?.setGlobalBackgroundMode(mode)
        }
        context.bindings.doGlobalBackgroundAction = { [weak self] in
            self?.view.backgroundView.doAction()
        }

        // Track the currently selected chat peer. The window-level background
        // follows the chat's wallpaper while a chat is selected and reverts to
        // the global theme background when the user leaves the chat (chat list,
        // empty controller, contacts, etc.). Pushing PeerInfo *on top* of a chat
        // does NOT reset globalPeerHandler, so the chat wallpaper persists.
        globalPeerDisposable.set((context.globalPeerHandler.get() |> deliverOnMainQueue).start(next: { [weak self] location in
            guard let self else { return }
            self.hasSelectedChatPeer = location != nil
            if !self.hasSelectedChatPeer {
                self.currentChatBackgroundMode = nil
            }
            self.applyEffectiveBackgroundMode()
            self.updateEntertainmentSidebar()
        }))

        termDisposable.set((context.account.stateManager.termsOfServiceUpdate |> deliverOnMainQueue).start(next: { terms in
            if let terms = terms, let modal = TermsModalController(context, terms: terms) {
                showModal(with: modal, for: context.window)
            }
        }))
        
        closeAllPopovers(for: context.window)
        closeAllModals(window: context.window)
        AppMenu.closeAll()

        if #available(macOS 10.15, *), let walletContext = context.walletContext {
            tonConnectPresentationDisposable.set((walletContext.tonConnectState
            |> deliverOnMainQueue).start(next: { [weak self] state in
                self?.handleTonConnectState(state, walletContext: walletContext)
            }))
        }
      
        self.view.splitView.mustMinimisize = FastSettings.isMinimisize
        self.view.splitView.installDelegate(self)
        liveSplitLayout = MainSplitLoomLayout.observe { [weak self] layout in
            self?.applySplitLayout(layout)
        }
        rightController.controllerDidChange = { [weak self] in
            self?.updatePluginCurrentScreen()
        }
        self.view.splitView.needsLayout = true

        NotificationCenter.default.addObserver(self, selector: #selector(handleFullScreenWillChange(_:)), name: NSWindow.willEnterFullScreenNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(handleFullScreenWillChange(_:)), name: NSWindow.willExitFullScreenNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(handleFullScreenDidChange(_:)), name: NSWindow.didEnterFullScreenNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(handleFullScreenDidChange(_:)), name: NSWindow.didExitFullScreenNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSidebarWindowResize(_:)), name: NSWindow.didResizeNotification, object: window)

        let accountId = context.account.id
        self.loggedOutDisposable.set((context.account.loggedOut |> deliverOnMainQueue).start(next: { value in
            if value {
                let _ = logoutFromAccount(id: accountId, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).start()
                FastSettings.clear_uuid(context.account.id.int64)
                BrowserStateContext.cleanup(context.account.id)
                closePipVideo(accountId: accountId)
                if let groupCall = context.sharedContext.getCrossAccountGroupCall(), groupCall.call.account.id == accountId {
                    _ = context.sharedContext.endGroupCall(terminate: false).start()
                }
                Queue.mainQueue().async {
                    if let session = context.sharedContext.getCrossAccountCallSession(), session.account.id == accountId {
                        session.hangUpCurrentCall()
                    }
                }
            }
        }))
        
        
        alertsDisposable.set((context.account.stateManager.displayAlerts |> deliverOnMainQueue).start(next: { alerts in
            for text in alerts {
                final class ServerNoticeAnalytics {
                    private var isShown = true

                    init() {
                        Analytics.shared.screens.showStandalone(.appServerNotice, owner: self)
                    }

                    func end() {
                        guard isShown else { return }
                        isShown = false
                        Analytics.shared.screens.hideStandalone(owner: self)
                    }

                    deinit {
                        end()
                    }
                }
                let analytics = ServerNoticeAnalytics()
                let hide: () -> Void = {
                    analytics.end()
                }
                if text.isDropAuth {
                    verifyAlert(for: window, header: appName, information: text.text, ok: L.editAccount.logout, cancel: L.modal.cancel, successHandler: { _ in
                        let _ = logoutFromAccount(id: context.account.id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).start()
                    }, onDeinit: hide)
                } else {
                    alert(for: window, header: appName, info: text.text, onDeinit: hide)
                }
            }
        }))
        

        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.rightController.push(ChatController(context: context, chatLocation: .peer(context.peerId)))
            return .invoked
        }, with: self, for: .Zero, priority: .low, modifierFlags: [.command])
        
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(0, false)
            return .invoked
        }, with: self, for: .One, priority: .low, modifierFlags: [.command])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(1, false)
            return .invoked
            }, with: self, for: .Two, priority: .low, modifierFlags: [.command])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(2, false)
            return .invoked
        }, with: self, for: .Three, priority: .low, modifierFlags: [.command])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(3, false)
            return .invoked
        }, with: self, for: .Four, priority: .low, modifierFlags: [.command])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(4, false)
            return .invoked
        }, with: self, for: .Five, priority: .low, modifierFlags: [.command])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(5, false)
            return .invoked
        }, with: self, for: .Six, priority: .low, modifierFlags: [.command])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(6, false)
            return .invoked
        }, with: self, for: .Seven, priority: .low, modifierFlags: [.command])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(7, false)
            return .invoked
        }, with: self, for: .Eight, priority: .low, modifierFlags: [.command])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(8, false)
            return .invoked
        }, with: self, for: .Nine, priority: .low, modifierFlags: [.command])
        
        window.set(handler: { _ -> KeyHandlerResult in
            
            if HiddenChatsContext.context(for: context.account).isPrivate {
                HiddenChatsCoordinator.shared.leaveAll(animated: true)
                return .invoked
            }
            
            Analytics.shared.send(AnalyticsEvents.shortcutUse(shortcut: .lock))
            
            appDelegate?.sharedApplicationContextValue?.notificationManager.updatePasslock(context.sharedContext.accountManager.transaction { transaction -> Bool in
                switch transaction.getAccessChallengeData() {
                case .none:
                    return false
                default:
                    return true
                }
            })
            
            let hasPasscode = context.sharedContext.accountManager.transaction { $0.getAccessChallengeData() != .none } |> deliverOnMainQueue
            
            _ = hasPasscode.startStandalone(next: { value in
                if !value {
                    LoomScreens.open("settings.passcode_settings", context: context, presentation: .push)
                }
            })
                        
            return .invoked
        }, with: self, for: .L, priority: .supreme, modifierFlags: [.command])

    

        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(0, true)
            return .invoked
        }, with: self, for: .One, priority: .low, modifierFlags: [.command, .option])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(1, true)
            return .invoked
        }, with: self, for: .Two, priority: .low, modifierFlags: [.command, .option])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(2, true)
            return .invoked
        }, with: self, for: .Three, priority: .low, modifierFlags: [.command, .option])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(3, true)
            return .invoked
        }, with: self, for: .Four, priority: .low, modifierFlags: [.command, .option])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(4, true)
            return .invoked
        }, with: self, for: .Five, priority: .low, modifierFlags: [.command, .option])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(5, true)
            return .invoked
        }, with: self, for: .Six, priority: .low, modifierFlags: [.command, .option])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(6, true)
            return .invoked
        }, with: self, for: .Seven, priority: .low, modifierFlags: [.command, .option])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(7, true)
            return .invoked
        }, with: self, for: .Eight, priority: .low, modifierFlags: [.command, .option])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(8, true)
            return .invoked
        }, with: self, for: .Nine, priority: .low, modifierFlags: [.command, .option])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.openChat(9, true)
            return .invoked
        }, with: self, for: .Minus, priority: .low, modifierFlags: [.command, .option])
        
    
        
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.switchAccount(1, true)
            return .invoked
        }, with: self, for: .One, priority: .low, modifierFlags: [.control])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.switchAccount(2, true)
            return .invoked
        }, with: self, for: .Two, priority: .low, modifierFlags: [.control])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.switchAccount(3, true)
            return .invoked
        }, with: self, for: .Three, priority: .low, modifierFlags: [.control])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.switchAccount(4, true)
            return .invoked
        }, with: self, for: .Four, priority: .low, modifierFlags: [.control])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.switchAccount(5, true)
            return .invoked
        }, with: self, for: .Five, priority: .low, modifierFlags: [.control])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.switchAccount(6, true)
            return .invoked
        }, with: self, for: .Six, priority: .low, modifierFlags: [.control])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.switchAccount(7, true)
            return .invoked
        }, with: self, for: .Seven, priority: .low, modifierFlags: [.control])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.switchAccount(8, true)
            return .invoked
        }, with: self, for: .Eight, priority: .low, modifierFlags: [.control])
        
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.switchAccount(9, true)
            return .invoked
        }, with: self, for: .Nine, priority: .low, modifierFlags: [.control])
              
        self.context.window.set(handler: { _ -> KeyHandlerResult in
                        
            if let controller = QuickSwitcherModalController(context, source: .accounts) {
                showModal(with: controller, for: window)
            }
            
            return .invoked
        }, with: self, for: .M, priority: .supreme, modifierFlags: [.shift, .command])

        // Alt-Tab style switcher (Ctrl+Tab / Ctrl+Shift+Tab)
        weak var altTabController: AltTabSwitcher? = nil
        var altTabData: AltTabSwitcherData? = nil

        altTabPreloadDisposable.set(
            (preloadAltTabSwitcherData(context: context)
                |> deliverOnMainQueue
            ).start(next: { data in
                altTabData = data
            })
        )

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard self != nil else { return .rejected }

            if let existing = altTabController, existing.isLoaded() {
                existing.selectNext()
                return .invoked
            }

            guard let data = altTabData, !data.isEmpty else {
                return .rejected
            }

            if let shown = AltTabSwitcherController(context: context, data: data) {
                showModal(with: shown.controller, for: window)
                altTabController = shown.switcher
            }
            return .invoked
        }, with: self, for: .Tab, priority: .supreme, modifierFlags: [.control])

        self.context.window.set(handler: { _ -> KeyHandlerResult in
            if let existing = altTabController, existing.isLoaded() {
                existing.selectPrevious()
                return .invoked
            }
            return .rejected
        }, with: self, for: .Tab, priority: .supreme, modifierFlags: [.control, .shift])


        #if DEBUG


        self.context.window.set(handler: { _ -> KeyHandlerResult in
            

            return .invoked
        }, with: self, for: .Y, priority: .supreme, modifierFlags: [.command])


        #endif
        
        
//        window.set(handler: { [weak self] _ -> KeyHandlerResult in
//            self?.leftController.focusSearch(animated: true)
//            return .invoked
//        }, with: self, for: .F, priority: .supreme, modifierFlags: [.command, .shift])
        
        window.set(handler: { _ -> KeyHandlerResult in
            if let controller = makeSettingsShortcutListController(context: context) {
                context.bindings.rootNavigation().push(controller)
            }
            return .invoked
        }, with: self, for: .Slash, priority: .low, modifierFlags: [.command])
        
      
        
        appUpdateDisposable.set((context.account.stateManager.appUpdateInfo |> deliverOnMainQueue).start(next: { info in
            
        }))
        
        
        suggestedLocalizationDisposable.set(( context.account.postbox.preferencesView(keys: [PreferencesKeys.suggestedLocalization]) |> mapToSignal { preferences -> Signal<SuggestedLocalizationInfo, NoError> in
            
            let preferences = preferences.values[PreferencesKeys.suggestedLocalization]?.get(SuggestedLocalizationEntry.self)
            if preferences == nil || !preferences!.isSeen, preferences?.languageCode != appCurrentLanguage.languageCode, preferences?.languageCode != "en" {
                let current = Locale.preferredLanguages[0]
                let split = current.split(separator: "-")
                let lan: String = !split.isEmpty ? String(split[0]) : "en"
                if lan != "en" {
                    return context.engine.localization.suggestedLocalizationInfo(languageCode: lan, extractKeys: ["Suggest.Localization.Header", "Suggest.Localization.Other"]) |> take(1)
                }
            }
            return .complete()
        } |> deliverOnMainQueue).start(next: { suggestionInfo in
            if suggestionInfo.availableLocalizations.count >= 2, let controller = LoomScreens.modal("settings.language.suggestion", context: context, native: ["suggestionInfo": suggestionInfo]) {
                showModal(with: controller, for: window)
            }
        }))
        

        someActionsDisposable.add(context.engine.peers.managedUpdatedRecentPeers().start())
        
                
        let notificationAccountId = context.account.id.int64
        clearReadNotifiesDisposable.set(context.account.stateManager.appliedIncomingReadMessages.start(next: { msgIds in
            UNUserNotifications.current?.clearNotifies(accountId: notificationAccountId, by: msgIds)
        }))
        
        let postbox = context.account.postbox
        let unreadCountsKey = PostboxViewKey.unreadCounts(items: [.total(nil), .totalInGroup(Namespaces.PeerGroup.archive)])
        clearRemotelyReadNotifiesDisposable.add(postbox.combinedView(keys: [unreadCountsKey]).start(next: { _ in
            UNUserNotifications.current?.clearReadNotifies(accountId: notificationAccountId, postbox: postbox)
        }))
        clearRemotelyReadNotifiesDisposable.add(context.account.stateManager.threadReadStateUpdates.start(next: { updates in
            if !updates.incoming.isEmpty {
                UNUserNotifications.current?.clearReadNotifies(accountId: notificationAccountId, postbox: postbox, readThreads: updates.incoming)
            }
        }))
        

        
        someActionsDisposable.add(applyUpdateTextIfNeeded(context.account.postbox).start())
        
        if let folders = folders {
            self.updateFoldersSidebar(with: folders, layout: context.layout)
        }
        
        
        self.view.splitView.layout()

        
   
        
        if let navigation = launchSettings.navigation {
            switch navigation {
            case .settings:
                self.launchAction = .preferences
                _ready.set(leftController.settings.ready.get())
                leftController.tabController.select(index: leftController.settingsIndex)
            case let .profile(peer, necessary):
                
                _ready.set(leftController.chatList.ready.get())
                self.leftController.tabController.select(index: self.leftController.chatIndex)

                if (necessary || context.layout != .single) {
                    let controller = PeerInfoController(context: context, peer: peer._asPeer())
                    controller.navigationController = self.rightController
                    controller.loadViewIfNeeded(self.rightController.bounds)

                    self.launchAction = .navigate(controller)

                    self._ready.set(combineLatest(self.leftController.chatList.ready.get(), controller.ready.get()) |> map { $0 && $1 })
                    self.leftController.tabController.select(index: self.leftController.chatIndex)
                } else {
                    _ready.set(leftController.chatList.ready.get())
                    self.leftController.tabController.select(index: self.leftController.chatIndex)
                }
            case let .chat(peerId, necessary):
                
                _ready.set(leftController.chatList.ready.get())
                self.leftController.tabController.select(index: self.leftController.chatIndex)
                
                if (necessary || context.layout != .single) {
                    if LockdownMode.requiresChatAuthorization(scope: peerId.namespace == Namespaces.Peer.SecretChat ? .extended : .baseline), peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.SecretChat, peerId != context.peerId {
                        self.launchAction = .openChat(peerId)
                        break
                    }
                    let controller = ChatController(context: context, chatLocation: .peer(peerId))
                    controller.navigationController = self.rightController
                    controller.loadViewIfNeeded(self.rightController.bounds)

                    self.launchAction = .navigate(controller)

                    self._ready.set(combineLatest(self.leftController.chatList.ready.get(), controller.ready.get()) |> map { $0 && $1 })
                    self.leftController.tabController.select(index: self.leftController.chatIndex)
                } else {
                   // self._ready.set(.single(true))
                    _ready.set(leftController.chatList.ready.get())
                    self.leftController.tabController.select(index: self.leftController.chatIndex)
                }
            case let .story(peerId):
                self.launchAction = .story(peerId)
                _ready.set(leftController.chatList.ready.get())
                self.leftController.tabController.select(index: self.leftController.chatIndex)
            case let .thread(threadId, fromId, threadData, _):
                self.leftController.tabController.select(index: self.leftController.chatIndex)
                self._ready.set(self.leftController.chatList.ready.get())
                
                if let fromId = fromId {
                    context.navigateToThread(threadId, fromId: fromId)
                } else if let _ = threadData {
                    _ = (ForumUI.openTopic(Int64(threadId.id), peerId: threadId.peerId, context: context) |> take(1)).start()
                }
            }
        } else {
           // self._ready.set(.single(true))
            _ready.set(leftController.chatList.ready.get())
            leftController.tabController.select(index: leftController.chatIndex)
          //  _ready.set(leftController.ready.get())
        }
        
        if let session = callSession {
            rightController.callHeader?.show(true, contextObject: session)
        }
        
        if let groupCallContext = groupCallContext {
            rightController.callHeader?.show(true, contextObject: groupCallContext)
        }
        if let inlinePlayerContext = inlinePlayerContext {
            rightController.header?.show(true, contextObject: inlinePlayerContext)
        }
        self.updateFoldersDisposable.set(combineLatest(queue: .mainQueue(), chatListFilterPreferences(engine: context.engine), context.layoutValue).start(next: { [weak self] value, layout in
            self?.updateFoldersSidebar(with: value, layout: layout)
        }))
        
       // _ready.set(.single(true))
    }
    
    private var folders: ChatListFolders?
    private let foldersReadyDisposable = MetaDisposable()
    private var hasFoldersSidebar: Bool { folders.map { !$0.isEmpty && $0.sidebar } ?? false }

    private var foldersOnRight: Bool {
        guard let layout = view.splitLayout else { return false }
        return layout.foldersSide.isRight(in: view.splitView.userInterfaceLayoutDirection)
    }

    private func isChatListOnRight(in state: SplitViewState) -> Bool {
        state != .single && view.splitLayout?.sidebarSide == .trailing
    }

    private func foldersSidebarWidth(for state: SplitViewState) -> CGFloat {
        guard let layout = view.splitLayout else { return 90 }
        return state == .minimisize ? layout.foldersCollapsedWidth : layout.foldersWidth
    }

    private func applySplitLayout(_ layout: MainSplitLoomLayout) {
        guard layout != view.splitLayout else { return }
        let split = view.splitView
        let previousWidth = foldersSidebarWidth(for: split.layoutState)
        split.updateSidebarLayout(animated: true) {
            view.splitLayout = layout
            split.sidebarSide = layout.sidebarSide
            configureFoldersSidebarPane()
            updateSplitChrome(for: split.layoutState, animated: true)
        }
        if hasFoldersSidebar, previousWidth != foldersSidebarWidth(for: split.layoutState) {
            updateMinMaxWindowSize(layout: split.layoutState)
        }
    }

    private func configureFoldersSidebarPane() {
        let split = view.splitView
        guard let sidebar = foldersSidebarController,
              let layout = view.splitLayout, split.contains(pane: sidebar) else { return }
        split.setSidebarAccessory(pane: sidebar, side: layout.foldersSide, width: layout.foldersWidth, collapsedWidth: layout.foldersCollapsedWidth)
    }

    private func updateSplitChrome(for state: SplitViewState, animated: Bool = false) {
        let hasFolders = hasFoldersSidebar
        let chatListOnRight = isChatListOnRight(in: state)
        if state == .single {
            leftController.insets = hasFolders ? NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8) : NSEdgeInsets()
        } else {
            leftController.insets = NSEdgeInsets()
        }

        let folderAtWindowEdge = hasFolders && !chatListOnRight && !foldersOnRight
        let folderUnderButtons = folderAtWindowEdge && !window.isFullScreen && (view.splitLayout?.foldersUnderWindowButtons ?? true)
        let folderBelowButtons = folderAtWindowEdge && !window.isFullScreen && !folderUnderButtons
        if let sidebar = foldersSidebarController {
            let inset = LeftSidebarView.inset
            let insetOnRight = state == .single ? foldersOnRight : chatListOnRight
            sidebar.insets = NSEdgeInsets(top: inset.top + (folderBelowButtons ? LeftSidebarView.windowButtonsSpacing : 0),
                                          left: insetOnRight ? inset.right : inset.left,
                                          bottom: inset.bottom,
                                          right: insetOnRight ? inset.left : inset.right)
            sidebar.genericView.setTopContentInset((folderUnderButtons ? LeftSidebarView.windowButtonsSpacing : 0) + LeftSidebarView.contentTop, animated: animated)
        }

        let leadingFolderWidth = folderAtWindowEdge ? foldersSidebarWidth(for: state) : 0
        let windowButtonsOverContent = !window.isFullScreen && !(state == .single && !hasFolders)
        let controlsInset = windowButtonsOverContent ? Window.controlsInset : 0
        let listInset = chatListOnRight ? 0 : max(0, controlsInset - leadingFolderWidth - leftController.insets.left)
        leftController.chatList.setFolderSidebarWindowControlsInset(hasFolders ? listInset : nil)
        let pushedPageInset = state == .minimisize ? 0 : listInset
        if leftController.navigation.navigationBarLeftPosition != pushedPageInset {
            leftController.navigation.navigationBarLeftPosition = pushedPageInset
            leftController.navigation.enumerateControllers { page, _ in
                if let forum = page as? ChatListController, forum.mode.isFullForum {
                    forum.setWindowButtonsInset(pushedPageInset)
                } else if let community = page as? LoomScreenController, community.screenId == "chatlist.community" {
                    community.set("windowControlsInset", .double(Double(pushedPageInset)))
                }
                return false
            }
        }
        leftController.chatList.setWindowButtonsInset(pushedPageInset)
        if window is AppWindow {
            let rootUsesWindowEdge = state == .single || chatListOnRight
            let inset = rootUsesWindowEdge ? max(0, controlsInset - leadingFolderWidth) : 0
            if rightController.navigationBarLeftPosition != inset {
                rightController.navigationBarLeftPosition = inset
            }
        }
        view.splitView.needsLayout = true
    }

    private func updateFoldersSidebar(with folders: ChatListFolders, layout: SplitViewState) {
        let previousSidebar = self.folders.map { !$0.isEmpty && $0.sidebar }
        self.folders = folders
        let currentSidebar = hasFoldersSidebar
        if currentSidebar != previousSidebar {
            let readySignal: Signal<Bool, NoError>
            if !currentSidebar {
                if let existing = foldersSidebarController {
                    view.splitView.removeController(controller: existing)
                }
                foldersSidebarController = nil
                readySignal = .single(true)
            } else {
                let controller = LeftSidebarController(context, filterData: leftController.chatList.filterSignal, updateFilter: leftController.chatList.updateFilter)
                controller._frameRect = NSMakeRect(0, 0, foldersSidebarWidth(for: layout), window.frame.height)
                controller.loadViewIfNeeded()
                foldersSidebarController = controller
                readySignal = controller.ready.get() |> take(1)
            }
            foldersReadyDisposable.set(readySignal.start(next: { [weak self] _ in
                guard let self else { return }
                let state = self.view.splitView.layoutState
                let width = self.foldersSidebarWidth(for: state)
                self.updateSplitChrome(for: state)
                let split = self.view.splitView
                if let sidebar = self.foldersSidebarController, !split.contains(controller: sidebar) {
                    split.insertController(controller: sidebar, proportion: SplitProportion(min: width, max: width), at: 0)
                    self.configureFoldersSidebarPane()
                }
                if previousSidebar != nil, !self.window.isFullScreen, let screen = self.window.screen {
                    let delta = currentSidebar ? width : -width
                    var frame = self.window.frame
                    frame.size.width = min(frame.width + delta, screen.frame.width)
                    let resizeOnRight = state == .single ? self.foldersOnRight : self.isChatListOnRight(in: state)
                    let origin = frame.minX - (resizeOnRight ? 0 : delta)
                    frame.origin.x = min(max(screen.frame.minX, origin), screen.frame.maxX - frame.width)
                    self.window.setFrame(frame, display: true, animate: false)
                }
                self.updateMinMaxWindowSize(layout: state)
            }))
            scheduleWindowChrome()
        }
    }
    
    
    func setForumSidebar(owner: ViewController, controller: ViewController?, open: Bool) {
        guard context.bindings.rootNavigation().controller === owner || forumSidebarOwner === owner else { return }
        let wasOpen = forumSidebarOpen
        let changedOwner = forumSidebarOwner !== owner
        forumSidebarOwner = controller == nil ? nil : owner
        forumSidebarController = controller
        forumSidebarOpen = controller != nil && open
        if forumSidebarOpen && (changedOwner || !wasOpen) {
            trailingSidebarStack.show(.topics)
        } else if !forumSidebarOpen {
            trailingSidebarStack.hide(.topics)
        }
        updateEntertainmentSidebar(animated: true, replacementIsPop: !forumSidebarOpen)
    }

    func focusEntertainmentSidebar(_ visible: Bool, animated: Bool) {
        if animated {
            if visible {
                trailingSidebarStack.show(.emoji)
            } else {
                trailingSidebarStack.hide(.emoji)
            }
        }
        updateEntertainmentSidebar(animated: true, replacementIsPop: !animated || !visible)
    }

    func setLoomPluginDock(_ content: NSView?, peer: LoomPluginPeer?) -> Bool {
        if let content {
            guard let chat = context.bindings.rootNavigation().controller as? ChatController, hasSelectedChatPeer,
                  peer == nil || peer == TelegramLoomPlugins.pluginPeer(chat.chatInteraction.peerId) else { return false }
            loomPluginDock = TelegramLoomPluginDockPane(content) { [weak self] in
                if let self { TelegramLoomPlugins.closeDock(self.context) }
            }
            loomPluginDockOwner = chat
        } else {
            loomPluginDock = nil
            loomPluginDockOwner = nil
        }
        updateEntertainmentSidebar(animated: true, replacementIsPop: content == nil)
        return true
    }

    var loomPluginOverlayColumns: (left: NSView, right: NSView) {
        (leftController.view, rightController.view)
    }

    func selectLoomPluginTab(_ item: LoomPluginContribution) -> Bool {
        leftController.selectPluginTab(item.pluginID + ":" + item.entryID)
    }

    func refreshLoomPluginSurfaces() {
        updatePluginEmptyChat()
        (context.bindings.rootNavigation().controller as? ChatController)?.refreshPluginSurfaces()
        leftController.chatList.refreshPluginBadges()
        leftController.refreshPluginTabs()
        TelegramLoomPlugins.setChatListOverlay(context, view: leftController.chatList.view)
        updatePluginCurrentScreen()
    }

    private func updatePluginEmptyChat() {
        let pane = TelegramLoomPlugins.emptyChatPane(context)
        if pane?.key != endedPluginEmptyKey {
            endedPluginEmptyKey = nil
        }
        let wanted = pane.flatMap { $0.key == endedPluginEmptyKey ? nil : $0 }
        guard wanted?.key != pluginEmptyController?.key else { return }
        let previous = currentEmptyController
        if let wanted {
            let controller = TelegramLoomPluginEmptyChatController(context: context, item: wanted.item, key: wanted.key, frame: rightController.view.bounds)
            controller.onEnded = { [weak self, weak controller] in
                guard let self, let controller, self.pluginEmptyController === controller else { return }
                self.endedPluginEmptyKey = controller.key
                self.updatePluginEmptyChat()
            }
            pluginEmptyController = controller
        } else {
            pluginEmptyController = nil
        }
        let current = currentEmptyController
        guard current !== previous else { return }
        if rightController.defaultEmpty === previous {
            rightController.defaultEmpty = current
        }
        if rightController.empty === previous {
            rightController.empty = current
        }
    }

    private func updatePluginCurrentScreen() {
        let controller = rightController.controller
        if let chat = controller as? ChatController {
            TelegramLoomPlugins.setCurrentScreen(context, peer: chat.chatInteraction.peerId, screen: "chat", view: chat.view)
        } else if let info = controller as? PeerInfoController {
            TelegramLoomPlugins.setCurrentScreen(context, peer: info.peerId, screen: "profile", view: info.view)
        } else {
            TelegramLoomPlugins.setCurrentScreen(context, peer: nil, screen: "")
        }
    }

    func updateEntertainmentSidebar(animated: Bool = false, replacementIsPop: Bool = false) {
        if let loomPluginDock {
            let root = context.bindings.rootNavigation().controller
            if let owner = loomPluginDockOwner, root === owner, hasSelectedChatPeer {
                view.setTrailing(pane: loomPluginDock, width: 320, minimumLeadingWidth: .greatestFiniteMagnitude, animated: animated, overlayWhenNarrow: true, replacementIsPop: replacementIsPop, owner: owner)
                return
            }
            if hasSelectedChatPeer, let chat = root as? ChatController, TelegramLoomPlugins.retargetDock(context, peer: chat.chatInteraction.peerId) {
                loomPluginDockOwner = chat
                view.setTrailing(pane: loomPluginDock, width: 320, minimumLeadingWidth: .greatestFiniteMagnitude, animated: animated, overlayWhenNarrow: true, replacementIsPop: replacementIsPop, owner: chat)
                return
            }
            TelegramLoomPlugins.closeDock(context)
            if self.loomPluginDock == nil { return }
        }
        let forum = forumSidebarOpen && forumSidebarOwner === context.bindings.rootNavigation().controller && hasSelectedChatPeer ? forumSidebarController : nil
        let canFitSideBySide = view.splitView.canShowTrailing(width: EntertainmentSidebarPane.paneWidth, minimumLeadingWidth: 380)
        let compact = view.splitView.layoutState == .single || view.splitView.layoutState == .minimisize
        var entertainment: EntertainmentSidebarPane?
        if FastSettings.sidebarShown && hasSelectedChatPeer {
            if entertainmentSidebar == nil, let screen = entertainmentSidebarController(
                context: context,
                entertainment: context.bindings.entertainmentViewController,
                onAvailabilityUpdated: { [weak self] in self?.updateEntertainmentSidebar(animated: true, replacementIsPop: true) }
            ) {
                entertainmentSidebar = EntertainmentSidebarPane(screen: screen)
                leftController.entertainmentSidebarNavigationChanged = { [weak self] in
                    self?.updateEntertainmentSidebar(animated: true, replacementIsPop: true)
                }
            }
            if let current = entertainmentSidebar, current.canShow(inChat: canShowEntertainmentInCurrentChat) {
                entertainment = current
            }
        }
        let selected: LoomSplitPane?
        switch trailingSidebarStack.selected(topics: forum != nil, emoji: entertainment != nil && canFitSideBySide, compact: compact) {
        case .topics: selected = forum
        case .emoji: selected = entertainment
        case nil: selected = nil
        }
        let navigationOwner = context.bindings.rootNavigation().controller as? ChatController
        view.setTrailing(pane: selected, width: selected == nil ? 0 : EntertainmentSidebarPane.paneWidth, minimumLeadingWidth: selected == nil ? 0 : 380, animated: animated, overlayWhenNarrow: selected != nil && selected === forum, replacementIsPop: replacementIsPop, owner: navigationOwner)
    }

    private var canShowEntertainmentInCurrentChat: Bool {
        (context.bindings.rootNavigation().controller as? ChatController)?.canShowEntertainmentSidebar == true
    }

    func isEntertainmentSidebarAvailable(in window: NSWindow?) -> Bool {
        guard window === self.window, view.splitView.layoutState != .single, view.splitView.layoutState != .minimisize else {
            return false
        }
        return canShowEntertainmentInCurrentChat && view.splitView.canShowTrailing(width: EntertainmentSidebarPane.paneWidth, minimumLeadingWidth: 380)
    }

    func isEntertainmentSidebarVisible(in window: NSWindow?) -> Bool {
        guard window === self.window, let controller = self.entertainmentSidebar else {
            return false
        }
        let topicsAvailable = forumSidebarOpen && forumSidebarOwner === context.bindings.rootNavigation().controller && hasSelectedChatPeer
        let emojiAvailable = FastSettings.sidebarShown && hasSelectedChatPeer && controller.canShow(inChat: canShowEntertainmentInCurrentChat) && view.splitView.canShowTrailing(width: EntertainmentSidebarPane.paneWidth, minimumLeadingWidth: 380)
        let compact = view.splitView.layoutState == .single || view.splitView.layoutState == .minimisize
        return trailingSidebarStack.selected(topics: topicsAvailable, emoji: emojiAvailable, compact: compact) == .emoji
    }

    private func updateMinMaxWindowSize(layout: SplitViewState) {
        var width: CGFloat = 380
        if foldersSidebarController != nil {
            width += foldersSidebarWidth(for: layout)
        }
        if layout == .minimisize {
            width += 70
        }
        window.minSize = NSMakeSize(width, 550)
        
        if window.frame.width < window.minSize.width {
            window.setFrame(NSMakeRect(max(0, window.frame.minX - (window.minSize.width - window.frame.width)), window.frame.minY, window.minSize.width, window.frame.height), display: true, animate: false)
        }
    }
    

    
    func runLaunchAction() {
        if let launchAction = launchAction {
            switch launchAction {
            case let .navigate(controller):
                leftController.tabController.select(index: leftController.chatIndex)
                context.bindings.rootNavigation().push(controller, context.layout == .single)
            case let .openChat(peerId):
                leftController.tabController.select(index: leftController.chatIndex)
                navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peerId), animated: context.layout == .single)
            case .preferences:
                leftController.tabController.select(index: leftController.settingsIndex)
            case let .story(peerId):
                leftController.tabController.select(index: leftController.chatIndex)
                StoryModalController.ShowStories(context: context, isHidden: false, initialId: StoryInitialIndex(peerId: peerId, id: nil, messageId: nil, takeControl: nil), singlePeer: true)
            }
            self.launchAction = nil
        } else {
            leftController.tabController.select(index: leftController.chatIndex)
        }
        Queue.mainQueue().justDispatch { [weak self] in
            self?.leftController.prepareControllers()
        }
    }
    
    private func openChat(_ index: Int, _ force: Bool = false) {
        leftController.openChat(index, force: force)
    }
    
    private func switchAccount(_ index: Int, _ force: Bool = false) {
        
        let accounts = context.sharedContext.activeAccounts |> take(1) |> deliverOnMainQueue
        let context = self.context
        _ = accounts.start(next: { accounts in
            let account = accounts.accounts[min(index - 1, accounts.accounts.count - 1)]
            context.sharedContext.switchToAccount(id: account.0, action: nil)
        })
    }
    
    func splitResizeCursor(at point: NSPoint) -> NSCursor? {
        let trailing = view.splitView.sidebarSide == .trailing
        if FastSettings.isMinimisize {
            return trailing ? .resizeLeft : .resizeRight
        } else {
            if view.splitView.bounds.width - point.x <= 380 {
                return trailing ? .resizeRight : .resizeLeft
            }
            return NSCursor.resizeLeftRight
        }
    }

    func splitViewShouldResize(at point: NSPoint) {
        if !FastSettings.isMinimisize {
            let fixedLeading = self.view.splitView.fixedLeadingWidth
            let maxWidth = self.view.splitView.bounds.width - 380 - fixedLeading
            let adjustedX = point.x - fixedLeading
            let result = round(min(max(adjustedX, 300), maxWidth))
            FastSettings.updateLeftColumnWidth(result)
            self.view.splitView.updateStartSize(size: NSMakeSize(result, result), controller: leftController)
        }

    }
    

    
    func splitViewDidNeedSwapToLayout(state loomState: LoomSplitState) {
        splitViewDidNeedSwapToLayout(state: loomState.legacy)
    }

    func splitViewDidNeedSwapToLayout(state: SplitViewState) {
        if context.layout != .none, (context.layout == .single) != (state == .single),
           let controller = rightController.controller as? LoomScreenController,
           controller.screenId == "settings.editAccountInfo",
           let editor = window.firstResponder as? NSView, editor is NSText || editor is NSTextField,
           editor.isDescendant(of: controller.view) {
            _ = window.makeFirstResponder(nil)
        }

        switch state {
        case .single:
            Analytics.shared.setLayout(.compact)
        case .triple:
            Analytics.shared.setLayout(.wide)
        default:
            Analytics.shared.setLayout(.regular)
        }
        let split = view.splitView
        let compact = state == .minimisize && !split.isAutoMinimisize
        if FastSettings.isMinimisize != compact {
            FastSettings.isMinimisize = compact
        }
        split.mustMinimisize = compact
        updateSplitChrome(for: state)

        switch state {
        case .single:
            if split.contains(controller: leftController) {
                split.removeController(controller: leftController)
            }
        case .dual, .minimisize:
            if rightController.empty !== currentEmptyController {
                rightController.empty = currentEmptyController
            }
            let width = state == .dual ? FastSettings.leftColumnWidth : 90
            if split.contains(controller: leftController) {
                split.updateStartSize(size: NSSize(width: width, height: width), controller: leftController)
            } else {
                split.insertController(controller: leftController, proportion: SplitProportion(min: width, max: width), at: split.fixedPaneCount)
            }
        default:
            return
        }
        if !split.contains(controller: rightController) {
            let index = split.fixedPaneCount + (state == .single ? 0 : 1)
            split.insertController(controller: rightController, proportion: SplitProportion(min: 380, max: .greatestFiniteMagnitude), at: index)
        }
        if state == .single, rightController.empty !== leftController {
            rightController.empty = leftController
        }

        updateMinMaxWindowSize(layout: state)
        context.layout = state
        scheduleWindowChrome()
    }

    @available(macOS 10.15, *)
    private func tonConnectDiagnosticText(_ failure: TonConnectFailure) -> String {
        switch failure {
        case .unavailable:
            return L.wallet.tonConnectErrorUnavailable
        case .invalidLink:
            return L.wallet.tonConnectErrorInvalidLink
        case .conflictingLink:
            return L.wallet.tonConnectErrorConflictingLink
        case .invalidManifest:
            return L.wallet.tonConnectErrorInvalidManifest
        case .wrongNetwork:
            return L.wallet.tonConnectErrorWrongNetwork
        case .bridgeUnavailable:
            return L.wallet.tonConnectErrorBridgeUnavailable
        case .outcomeUnknown:
            return L.wallet.tonConnectErrorOutcomeUnknown
        case .keyMismatch:
            return L.wallet.tonConnectErrorKeyMismatch
        case .expired:
            return L.wallet.tonConnectErrorExpired
        case .handledElsewhere:
            return L.wallet.tonConnectErrorHandledElsewhere
        case .insufficientBalance:
            return L.wallet.tonConnectErrorInsufficientBalance
        }
    }

    @available(macOS 10.15, *)
    private func handleTonConnectState(_ state: WalletContext.TonConnectState, walletContext: WalletContext) {
        let isWalletAvailable = WalletConfiguration.with(appConfiguration: self.context.appConfiguration).isAvailable
        self.tonConnectHolder.latestState = state
        if !state.presentationEnabled || self.tonConnectDiagnosticId != state.diagnostic?.id {
            let close = self.tonConnectDiagnosticClose
            self.tonConnectDiagnosticClose = nil
            self.tonConnectDiagnosticId = nil
            close?()
        }
        if isWalletAvailable, state.presentationEnabled, let diagnostic = state.diagnostic, self.tonConnectDiagnosticId != diagnostic.id {
            self.tonConnectDiagnosticId = diagnostic.id
            let message = self.tonConnectDiagnosticText(diagnostic.failure)
            if let requestId = diagnostic.requestId {
                let data = ModalAlertData(title: nil, info: message, ok: L.wallet.tonConnectRetry, mode: .confirm(text: L.alert.cancel, isThird: false))
                var handled = false
                let close = showDismissableModalAlert(for: self.window, data: data, completion: { [weak walletContext] _ in
                    handled = true
                    walletContext?.retryTonConnectRequest(id: requestId)
                }, cancel: { [weak walletContext] in
                    handled = true
                    walletContext?.closeTonConnectPresentation(id: requestId)
                }, onDeinit: { [weak walletContext] in
                    if !handled {
                        walletContext?.closeTonConnectPresentation(id: requestId)
                    }
                })
                self.tonConnectDiagnosticClose = {
                    handled = true
                    close()
                }
            } else {
                let diagnosticId = diagnostic.id
                self.tonConnectDiagnosticClose = showDismissableModalAlert(for: self.window, data: ModalAlertData(title: nil, info: message), onDeinit: { [weak walletContext] in
                    walletContext?.dismissTonConnectDiagnostic(id: diagnosticId)
                })
            }
        }
        guard state.presentationEnabled, let active = state.active else {
            self.dismissTonConnectController(walletContext: walletContext)
            return
        }
        if self.tonConnectClosing {
            return
        }
        if let previousId = self.tonConnectRequestId, previousId != active.id {
            self.dismissTonConnectController(walletContext: walletContext)
            return
        }
        guard isWalletAvailable || self.tonConnectRequestId == active.id else {
            return
        }
        switch active.status {
        case .ready:
            guard self.tonConnectRequestId == nil else {
                return
            }
            let subject: WalletTonConnectSubject
            switch active.content {
            case let .connect(request):
                subject = .connection(request)
            case let .operation(request): subject = .operation(request)
            case let .signData(request):
                subject = .operation(WalletContext.TonConnectOperationRequest(
                    id: request.id,
                    applicationName: request.applicationName,
                    domain: request.domain,
                    icon: request.icon,
                    method: .signData,
                    messages: [],
                    feeNanograms: nil,
                    validUntil: nil,
                    relayerWillSubmit: false,
                    needsWalletStateInit: false,
                    warnings: [],
                    actions: [],
                    signData: request
                ))
            }
            self.tonConnectRequestId = active.id
            self.tonConnectCancelled = false
            guard let result = WalletTonConnectController(context: self.context, walletContext: walletContext, subject: subject, showConnectionSuccess: BrowserStateContext.focusedWindow(for: self.context) == nil, approve: { [weak self, weak walletContext] completion in
                guard let self, let walletContext, self.tonConnectRequestId == active.id else {
                    completion(.failure(.unavailable))
                    return
                }
                self.tonConnectHolder.completion = completion
                let signal = walletContext.decideTonConnectRequest(id: active.id, approve: true)
                self.tonConnectOperationDisposable.set((signal |> deliverOnMainQueue).start(error: { [weak self] error in
                    guard let self, self.tonConnectRequestId == active.id else {
                        return
                    }
                    let completion = self.tonConnectHolder.completion
                    self.tonConnectHolder.completion = nil
                    completion?(.failure(error))
                }))
            }, cancelled: { [weak self] in
                guard let self, self.tonConnectRequestId == active.id else {
                    return
                }
                self.tonConnectCancelled = true
            }, closed: { [weak self, weak walletContext] in
                guard let self, let walletContext else {
                    return
                }
                self.tonConnectControllerClosed(id: active.id, walletContext: walletContext)
            }) else {
                self.tonConnectCancelled = true
                self.tonConnectControllerClosed(id: active.id, walletContext: walletContext)
                return
            }
            self.tonConnectDismiss = result.1
            showModal(with: result.0, for: self.window)
        case .processing:
            break
        case let .completed(decision):
            guard self.tonConnectRequestId == active.id else {
                walletContext.closeTonConnectPresentation(id: active.id)
                return
            }
            if decision.approved, let completion = self.tonConnectHolder.completion {
                self.tonConnectHolder.completion = nil
                self.tonConnectClosing = true
                self.tonConnectHolder.returnTarget = decision.returnTarget
                completion(.success(Void()))
            } else {
                self.dismissTonConnectController(walletContext: walletContext)
            }
        case .invalidated:
            if self.tonConnectRequestId == active.id {
                self.dismissTonConnectController(walletContext: walletContext)
            } else {
                walletContext.closeTonConnectPresentation(id: active.id)
            }
        }
    }

    @available(macOS 10.15, *)
    private func dismissTonConnectController(walletContext: WalletContext) {
        guard !self.tonConnectClosing, let id = self.tonConnectRequestId else {
            return
        }
        self.tonConnectClosing = true
        self.tonConnectHolder.completion = nil
        self.tonConnectOperationDisposable.set(nil)
        if let dismiss = self.tonConnectDismiss {
            dismiss()
        } else {
            self.tonConnectControllerClosed(id: id, walletContext: walletContext)
        }
    }

    @available(macOS 10.15, *)
    private func tonConnectControllerClosed(id: String, walletContext: WalletContext) {
        guard self.tonConnectRequestId == id else {
            return
        }
        let rejected = self.tonConnectCancelled
        let target = self.tonConnectHolder.returnTarget
        self.tonConnectRequestId = nil
        self.tonConnectDismiss = nil
        self.tonConnectHolder.completion = nil
        self.tonConnectClosing = false
        self.tonConnectCancelled = false
        self.tonConnectHolder.returnTarget = nil
        self.tonConnectOperationDisposable.set(nil)
        if rejected {
            walletContext.rejectTonConnectRequest(id: id)
        }
        walletContext.closeTonConnectPresentation(id: id)
        if let latest = self.tonConnectHolder.latestState, let active = latest.active, active.id != id {
            self.handleTonConnectState(latest, walletContext: walletContext)
        }
        guard self.tonConnectRequestId == nil else {
            return
        }
        guard let target else { return }
        switch target {
        case .back, .none, .url("tg://resolve"):
            break
        case let .url(url):
            execute(inapp: .external(link: url, false), window: self.window)
        }
    }

    func splitViewIsCanMinimisize() -> Bool {
        return self.leftController.isCanMinimisize();
    }
    
    deinit {
        self.loggedOutDisposable.dispose()
        window.removeAllHandlers(for: self)
        altTabPreloadDisposable.dispose()
        suggestedLocalizationDisposable.dispose()
        alertsDisposable.dispose()
        termDisposable.dispose()
        viewer?.close()
        someActionsDisposable.dispose()
        clearReadNotifiesDisposable.dispose()
        clearRemotelyReadNotifiesDisposable.dispose()
        appUpdateDisposable.dispose()
        updateFoldersDisposable.dispose()
        foldersReadyDisposable.dispose()
        globalPeerDisposable.dispose()
        tonConnectPresentationDisposable.dispose()
        tonConnectDismiss?()
        context.cleanup()
        NotificationCenter.default.removeObserver(self)
    }
    
    @objc private func handleFullScreenWillChange(_ notification: Notification) {
        isInFullScreenTransition = true
    }

    private func scheduleWindowChrome() {
        guard !windowChromeScheduled else { return }
        windowChromeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.windowChromeScheduled = false
            let previous = self.appliedChromeMode
            self.applyWindowChrome(forState: self.view.splitView.layoutState)
            guard self.appliedChromeMode != previous, let contentView = self.window.contentView else { return }
            self.view.needsLayout = true
            contentView.needsLayout = true
            contentView.layoutSubtreeIfNeeded()
        }
    }

    @objc private func handleSidebarWindowResize(_ notification: Notification) {
        guard !sidebarResizeScheduled else { return }
        sidebarResizeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sidebarResizeScheduled = false
            self.view.layoutSubtreeIfNeeded()
            self.updateEntertainmentSidebar()
        }
    }

    @objc private func handleFullScreenDidChange(_ notification: Notification) {
        isInFullScreenTransition = false
        updateSplitChrome(for: view.splitView.layoutState)
        if pendingApplyWindowChrome {
            pendingApplyWindowChrome = false
            applyWindowChrome(forState: self.view.splitView.layoutState)
        }
    }

    private func applyWindowChrome(forState state: SplitViewState) {
        if isInFullScreenTransition {
            pendingApplyWindowChrome = true
            return
        }
        let mode: Window.ChromeMode = (state == .single && !hasFoldersSidebar) ? .compact : .standard
        if appliedChromeMode == mode {
            return
        }
        appliedChromeMode = mode
        window.applyChrome(mode)
        window.clampToScreen()
    }

}
