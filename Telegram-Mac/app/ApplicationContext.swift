import AppWiring
import ApiCredentials
import LoomAppKit; import Colors; import FoundationUtils
import LoomUI
import LoomPlugins
import ChatListUI
import AppAnalytics
import InputDataUI
import SwiftSignalKit
import Postbox
import TelegramCore
import HiddenChats
import StoriesUI
import PrivateCallScreen
import Strings
import LocalAnimations
import TelegramHelpers
import AppKit
import FeatureScreensUI
import TelegramContext
import TelegramUtils
import ChatUI
import AuthUI
import EntertainmentUI
import GalleryUI
import GroupCallScreenUI

import TelegramCallsCore
import WebAppUI

func isEmptyChatPane(_ controller: LoomScreenHost) -> Bool {
    return (controller as? LoomScreenController)?.screenId == "widget.emptychat" || PluginMount.emptyPane(controller) != nil
}

final class UnauthorizedApplicationContext {
    let signIn: SignIn, sharedContext: SharedAccountContext
    var account: UnauthorizedAccount { signIn.account }
    var modal: LoomNavigationHost { signIn.modal }

    init?(window: Window, sharedContext: SharedAccountContext, request: OpenAccounts.SignInRequest) {
        guard let signIn = SignIn(request, accounts: sharedContext.openAccounts, window: window, frame: window.contentView?.bounds ?? window.contentLayoutRect,
                                  switchToAccount: { sharedContext.switchToAccount(id: $0, action: nil) }) else { return nil }
        (self.signIn, self.sharedContext) = (signIn, sharedContext)
        window.maxSize = NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude)
        let meta = signIn.screen.meta
        LoomWindowScale.shared.setMinimum(NSMakeSize(meta.dimension("minimumWindowWidth"), meta.dimension("minimumWindowHeight")), for: window)
        if window.frame.height < window.minSize.height || window.frame.width < window.minSize.width {
            window.setFrame(NSMakeRect(window.frame.minX, window.frame.minY, window.minSize.width, window.minSize.height), display: true)
            window.center()
            signIn.modal._frameRect = window.contentView?.bounds ?? window.contentLayoutRect
        }
        #if DEBUG || SAMPLE_ACCOUNT
        if ApiEnvironment.isolatedTestProfile != nil, let fixtures = ProcessInfo.processInfo.environment["TG_OFFLINE_SEED"] {
            OfflineAccountSeed.run(fixtures, account: account, accounts: sharedContext.openAccounts, accountManager: sharedContext.accountManager, folder: ApiEnvironment.containerURL?.path, pixelSize: { path in
                NSImage(contentsOfFile: path)?.representations.first.map { PixelDimensions(width: Int32($0.pixelsWide), height: Int32($0.pixelsHigh)) }
            })
        }
        #endif
    }
}

final class AuthorizedApplicationContext: NSObject {

    var rootView: LoomView { return split.view }

    let context: AccountContext
    private let window:Window
    private var columns: WindowColumns { panes.columns }
    private var split: LoomSplit { columns.split }
    private lazy var appearance = WindowAppearance(split: split, pages: rightController)
    private let leftController: MainShellSession
    private let rightController:LoomNavigationHost
    private let emptyController: LoomScreenHost
    private var hiddenEmptyController: LoomScreenHost?
    private var pluginEmptyController: LoomScreenController?
    private var pluginEmptyKey, endedPluginEmptyKey: String?
    private var currentEmptyController: LoomScreenHost { hiddenEmptyController ?? pluginEmptyController ?? emptyController }

    func updateHiddenChatsMode(_ isPrivate: Bool) {
        let previous = self.currentEmptyController
        self.hiddenEmptyController = isPrivate ? HiddenChatsCoordinator.emptyPage(context, isPrivate: true) : nil
        HiddenChatsCoordinator.replaceEmptyPage(previous, with: self.currentEmptyController, in: self.rightController, context: context)
    }

    let panes: MainPanes<AccountContext>
    private var sidebarResizeScheduled = false
    private var windowChromeScheduled = false
    private var loomPluginDock: TelegramLoomPluginDockPane?
    private weak var loomPluginDockOwner: LoomScreenHost?

    private let subscriptions = DisposableSet()
    private var isInFullScreenTransition: Bool = false
    private var pendingApplyWindowChrome: Bool = false

    private var appliedChromeMode: Window.ChromeMode?
    var ready: Signal<Bool, NoError> { panes.isReady }

    func applyNewTheme() {
        appearance.applyTheme()
    }

    init(window: Window, context: AccountContext, launchSettings: LaunchSettings, callSession: PCallSession?, groupCallContext: GroupCallContext?, inlinePlayerContext: InlineAudioPlayer?, folders: ChatListFolders?) {
        self.context = context
        RemoteAnimations.shared.attach(account: context.account)
        EmojiPanelStore.shared.warm()
        PeerCallChromePrewarm.prepare()
        #if DEBUG
        RemoteAnimationsUploader.runIfRequested(account: context.account)
        #endif
        emptyController = LoomScreens.controller("widget.emptychat", context: context) as? LoomScreenHost ?? LoomScreenHost()
        self.window = window
        if !window.initFromSaver {
            window.setFrame(NSMakeRect(0, 0, 800, 650), display: true)
            window.center()
        }
        window.maxSize = NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude)
        LoomWindowScale.shared.setMinimum(NSMakeSize(380, 550), for: window)
        rightController = MainPanes<AccountContext>.pages(emptyController, in: window)
        _ = HiddenChatsContext.context(for: context.account)
        HiddenChatsCoordinator.shared.reconcilePins(context: context)
        window.rootViewController = rightController
        let shell = MainShellSession(context)
        leftController = shell
        panes = MainPanes(context, frame: NSRect(origin: .zero, size: window.contentView!.bounds.size), shell: shell, pages: rightController, cursor: { $0.nativeCursor })
        super.init()
        panes.placesBar = window is AppWindow
        panes.isFullScreen = { [weak window] in window?.isFullScreen == true }
        panes.foldersMoved = { [weak self] in self?.foldersMoved(by: $0, onRight: $1) }
        panes.changed = { [weak self] in self?.scheduleWindowChrome() }
        panes.hasDock = { [weak self] in self?.loomPluginDock != nil }
        panes.showsDock = { [weak self] in self?.showLoomPluginDock(animated: $0, replacementIsPop: $1) == true }
        split.view.layer?.cornerRadius = 0
        columns.emptyPage = { [weak self] in self?.currentEmptyController ?? LoomScreenHost() }
        panes.layoutWillChange = { [weak self] in self?.splitViewDidNeedSwapToLayout(state: $0) }
        panes.bind { [weak self] in self?.appearance.turnWallpaper() }
        observeWindow(context, window: window)
        subscriptions.add(showLimitedAccountNotices(context) { [weak context] in
            context != nil && appDelegate?.currentContext === context
        })
        installShortcuts(context, window: window)
        subscriptions.add(applyUpdateTextIfNeeded(context.account.postbox).start())
        if let folders { panes.show(folders, layout: context.layout) }
        split.layout()
        panes.prepare(launchSettings.navigation)
        if let callSession { showNavigationCall(callSession, in: context) }
        if let groupCallContext { showNavigationCall(groupCallContext, in: context) }
        inlinePlayerContext?.show(in: rightController)
        panes.follow()
    }

    private func observeWindow(_ context: AccountContext, window: Window) {
        context.follow(in: window)
        LoomPopovers.closeAll(in: context.window)
        LoomModals.closeAll(in: context.window)
        LoomMenuPresenter.closeAll()
        if #available(macOS 10.15, *), let walletContext = context.walletContext {
            subscriptions.add(AccountTonConnect(context: context, wallet: walletContext))
        }
        columns.start()
        rightController.controllerDidChange = { [weak self] in
            self?.updatePluginCurrentScreen()
            if LoomSkinHost.token("peerSidebarWidth", screen: "chat.screen") != nil { self?.panes.updateTrailing() }
        }
        self.split.needsLayout = true
        NotificationCenter.default.addObserver(self, selector: #selector(handleFullScreenWillChange(_:)), name: NSWindow.willEnterFullScreenNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(handleFullScreenWillChange(_:)), name: NSWindow.willExitFullScreenNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(handleFullScreenDidChange(_:)), name: NSWindow.didEnterFullScreenNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(handleFullScreenDidChange(_:)), name: NSWindow.didExitFullScreenNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(handleScaleLayout), name: LoomWindowScale.didLayout, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSidebarWindowResize(_:)), name: NSWindow.didResizeNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(handleSkinChanged), name: LoomSkinHost.changed, object: nil)
    }

    private func installShortcuts(_ context: AccountContext, window: Window) {
        panes.installKeys(in: window)
        context.sharedContext.lock.installShortcut(in: context, for: self)
        #if DEBUG
        window.set(handler: { _ in .invoked }, with: self, for: .Y, priority: .supreme, modifierFlags: [.command])
        #endif
    }

    func setLoomPluginDock(_ content: LoomView?, peer: LoomPluginPeer?) -> Bool {
        if let content {
            guard let chat = ChatController.binding(context.bindings.rootNavigation().controller), panes.hasSelectedChat,
                  peer == nil || peer == TelegramLoomPlugins.pluginPeer(chat.chatInteraction.peerId) else { return false }
            loomPluginDock = TelegramLoomPluginDockPane(content) { [weak self] in
                if let self { TelegramLoomPlugins.closeDock(self.context) }
            }
            loomPluginDockOwner = chat.page
        } else {
            loomPluginDock = nil
            loomPluginDockOwner = nil
        }
        panes.updateTrailing(animated: true, replacementIsPop: content == nil)
        return true
    }

    private func showLoomPluginDock(animated: Bool, replacementIsPop: Bool) -> Bool {
        guard let loomPluginDock else { return false }
        let root = context.bindings.rootNavigation().controller
        if let owner = loomPluginDockOwner, root === owner, panes.hasSelectedChat {
            split.setTrailing(pane: loomPluginDock, width: 320, minimumLeadingWidth: .greatestFiniteMagnitude, animated: animated, overlayWhenNarrow: true, replacementIsPop: replacementIsPop, owner: owner)
            return true
        }
        if panes.hasSelectedChat, let chat = ChatController.binding(root), TelegramLoomPlugins.retargetDock(context, peer: chat.chatInteraction.peerId) {
            loomPluginDockOwner = chat.page
            split.setTrailing(pane: loomPluginDock, width: 320, minimumLeadingWidth: .greatestFiniteMagnitude, animated: animated, overlayWhenNarrow: true, replacementIsPop: replacementIsPop, owner: root)
            return true
        }
        TelegramLoomPlugins.closeDock(context)
        return self.loomPluginDock == nil
    }

    var loomPluginOverlayColumns: (left: PlatformHost, right: PlatformHost) { (leftController.root.view, rightController.view) }

    func selectLoomPluginTab(_ item: LoomPluginContribution) -> Bool {
        leftController.selectPluginTab(item.pluginID + ":" + item.entryID)
    }

    func refreshLoomPluginSurfaces() {
        updatePluginEmptyChat()
        ChatController.binding(context.bindings.rootNavigation().controller)?.refreshPluginSurfaces()
        leftController.chatList.refreshPluginBadges()
        leftController.refreshPluginTabs()
        TelegramLoomPlugins.setChatListOverlay(context, view: leftController.chatPage.view)
        updatePluginCurrentScreen()
    }

    private func updatePluginEmptyChat() {
        let pane = TelegramLoomPlugins.emptyChatPane(context)
        if pane?.key != endedPluginEmptyKey { endedPluginEmptyKey = nil }
        let wanted = pane.flatMap { $0.key == endedPluginEmptyKey ? nil : $0 }
        guard wanted?.key != pluginEmptyKey else { return }
        let previous = currentEmptyController
        if let wanted, let controller = LoomScreens.controller("plugin.mount", context: context, native: ["mount": PluginMount(context, item: wanted.item)]) as? LoomScreenController {
            controller._frameRect = rightController.view.bounds
            let key = wanted.key
            PluginMount.binding(controller)?.onEnded = { [weak self, weak controller] in
                guard let self, let controller, self.pluginEmptyController === controller else { return }
                self.endedPluginEmptyKey = key
                self.updatePluginEmptyChat()
            }
            pluginEmptyKey = key
            pluginEmptyController = controller
        } else {
            pluginEmptyKey = nil
            pluginEmptyController = nil
        }
        let current = currentEmptyController
        guard current !== previous else { return }
        if rightController.defaultEmpty === previous { rightController.defaultEmpty = current }
        if rightController.empty === previous { rightController.empty = current }
    }

    private func updatePluginCurrentScreen() {
        let controller = rightController.controller
        if let chat = ChatController.binding(controller) {
            TelegramLoomPlugins.setCurrentScreen(context, peer: chat.chatInteraction.peerId, screen: "chat", view: controller.view)
        } else if let info = PeerInfoSession.binding(controller) {
            TelegramLoomPlugins.setCurrentScreen(context, peer: info.peerId, screen: "profile", view: controller.view)
        } else { TelegramLoomPlugins.setCurrentScreen(context, peer: nil, screen: "") }
    }

    private func foldersMoved(by delta: CGFloat, onRight: Bool) {
        if delta != 0, !window.isFullScreen, let screen = window.screen {
            var frame = window.frame
            frame.size.width = min(frame.width + delta, screen.frame.width)
            let origin = frame.minX - (onRight ? 0 : delta)
            frame.origin.x = min(max(screen.frame.minX, origin), screen.frame.maxX - frame.width)
            window.setFrame(frame, display: true, animate: false)
        }
        updateWindowMinimum()
    }

    private func updateWindowMinimum() {
        let width: CGFloat = 380 + panes.foldersWidth
        LoomWindowScale.shared.setMinimum(NSMakeSize(width, 550), for: window)
    }

    func runLaunchAction() {
        panes.open()
        Queue.mainQueue().justDispatch { [weak self] in
            self?.leftController.prepareControllers()
        }
    }

    private func splitViewDidNeedSwapToLayout(state: SplitViewState) {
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
    }

    deinit {
        window.removeAllHandlers(for: self)
        subscriptions.dispose()
        viewer?.close()
        context.cleanup()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleFullScreenWillChange(_ _: Notification) { isInFullScreenTransition = true }

    @objc private func handleScaleLayout() {
        applyWindowChrome(forState: split.state.legacy)
        panes.updateTrailing()
        split.layoutSubtreeIfNeeded()
    }

    @objc private func handleSkinChanged() {
        LoomSkinHost.rebuildPresentation(in: window, navigation: rightController, host: leftController.presentationHost)
    }

    private func scheduleWindowChrome() {
        guard !windowChromeScheduled else { return }
        windowChromeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.windowChromeScheduled = false
            let previous = self.appliedChromeMode
            self.applyWindowChrome(forState: self.split.state.legacy)
            guard self.appliedChromeMode != previous, let contentView = self.window.contentView else { return }
            self.split.view.needsLayout = true
            contentView.needsLayout = true
            contentView.layoutSubtreeIfNeeded()
        }
    }

    @objc private func handleSidebarWindowResize(_ _: Notification) {
        guard !sidebarResizeScheduled else { return }
        sidebarResizeScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sidebarResizeScheduled = false
            self.split.layoutSubtreeIfNeeded()
            self.panes.updateTrailing()
        }
    }

    @objc private func handleFullScreenDidChange(_ _: Notification) {
        isInFullScreenTransition = false
        panes.updateChrome(for: split.state.legacy)
        if pendingApplyWindowChrome {
            pendingApplyWindowChrome = false
            applyWindowChrome(forState: self.split.state.legacy)
        }
    }

    private func applyWindowChrome(forState state: SplitViewState) {
        if isInFullScreenTransition {
            pendingApplyWindowChrome = true
            return
        }
        let mode: Window.ChromeMode = (state == .single && !panes.hasFolders) ? .compact : .standard
        if appliedChromeMode == mode {
            return
        }
        appliedChromeMode = mode
        window.applyChrome(mode)
    }

}

private final class TelegramLoomPluginDockPane: LoomSplitPane {
    let splitPaneSlot: LoomSplitSlot
    private let dismiss: () -> Void

    init(_ view: NSView, dismiss: @escaping () -> Void) {
        let holder = NSView(frame: view.frame)
        view.frame = holder.bounds
        view.autoresizingMask = [.width, .height]
        holder.addSubview(view)
        splitPaneSlot = LoomSplitSlot(holder)
        self.dismiss = dismiss
    }

    func splitPaneDismissOverlay() { dismiss() }
}
