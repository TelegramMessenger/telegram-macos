import Localization
import ApiCredentials
import TelegramCoreBackend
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
import LockdownMode
import IOKit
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
import CallsUI
import EntertainmentUI
import GalleryUI
import GroupCallScreenUI

import TelegramCallsCore
import TelegramTheme
import WebAppUI

func isEmptyChatPane(_ controller: LoomScreenHost) -> Bool {
    return (controller as? LoomScreenController)?.screenId == "widget.emptychat" || PluginMount.emptyPane(controller) != nil
}

final class UnauthorizedApplicationContext {
    let account: UnauthorizedAccount
    let rootController: LoomNavigationHost
    let window:Window
    let modal: LoomNavigationHost
    let sharedContext: SharedAccountContext

    private let updates: SwiftSignalKit.Disposable
    private let authBackend: LoomAppDataAuthBackend

    init?(window:Window, sharedContext: SharedAccountContext, account: UnauthorizedAccount, otherAccountPhoneNumbers: ((String, AccountRecordId, Bool)?, [(String, AccountRecordId, Bool)])) {
        let host = AuthStepsHost(window: window)
        let phone = LoomAppDataAuthPhone(setCountries: host.setCountries, setEntry: { host.fields.model.setEntry(countryCode: $0, number: $1) }, setExternal: host.fields.setExternal, setLocked: { host.fields.locked = $0 }, selectCountry: host.fields.selectCountry(id:), submit: host.fields.submit, refresh: host.fields.refresh, state: host.phoneState, onChange: { host.fields.onChange = $0 }, onSubmit: { host.fields.onSubmit = $0 })
        let hooks = LoomAppDataAuthHooks(apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash, appName: appName, languageCode: appearanceSignal |> map { $0.language.baseLanguageCode }, currentLanguage: { appCurrentLanguage.baseLanguageCode }, formatPhone: formatPhoneNumber, openProxy: { host.openProxy(call: $0, network: $1, accountManager: sharedContext.accountManager) }, pickPhoto: host.pickSignupPhoto, removePhoto: host.removeSignupPhoto, presentationAnchor: { host.presentationAnchor }, bindSecret: { key, call, submit, attach in host.bindSecret(key: key, call: call, onSubmit: submit, onAttach: attach).map { LoomAppDataAuthSecret(text: $0.text, submit: $0.submit, clear: $0.clear, fill: $0.fill, isAttached: $0.isAttached) } }, phone: phone)
        let backend = LoomAppDataAuthBackend(account: account, accountManager: sharedContext.accountManager, activeAccounts: sharedContext.activeAccounts |> map { ($0.primary, $0.accounts.map { ($0.0, $0.1) }) }, otherAccountPhoneNumbers: otherAccountPhoneNumbers, switchToAccount: { sharedContext.switchToAccount(id: $0, action: nil) }, hooks: hooks)
        guard let environment = InputDataUIHooks.shared.loomEnvironment(theme), let screen = host.makeScreen(environment: environment, backend: backend) else { return nil }
        window.maxSize = NSMakeSize(.greatestFiniteMagnitude, .greatestFiniteMagnitude)
        LoomWindowScale.shared.setMinimum(NSMakeSize(screen.meta.dimension("minimumWindowWidth"), screen.meta.dimension("minimumWindowHeight")), for: window)
        updates = managedAppConfigurationUpdates(accountManager: sharedContext.accountManager, network: account.network).start()
        if window.frame.height < window.minSize.height || window.frame.width < window.minSize.width {
            window.setFrame(NSMakeRect(window.frame.minX, window.frame.minY, window.minSize.width, window.minSize.height), display: true)
            window.center()
        }
        self.authBackend = backend
        (self.account, self.window, self.sharedContext) = (account, window, sharedContext)
        self.rootController = LoomNavigationHost(type(of: screen), screen, window)
        rootController._frameRect = window.contentView?.bounds ?? window.contentLayoutRect
        let authModal = rootController.modalOptions
        authModal.fillsWindow = screen.meta["fullScreen"]?.isTruthy == true
        authModal.isClosable = screen.meta["closable"]?.isTruthy != false
        authModal.dynamicBackground = { [weak screen] in (screen?.backdorColor).map { PlatformColor($0) } ?? .clear }
        authModal.onEscape = { [weak screen] in screen?.handle("escape") == true ? .invoked : .rejected }
        self.modal = rootController
        rootController.alwaysAnimate = true
        account.shouldBeServiceTaskMaster.set(.single(.now))
        #if DEBUG
        OfflineAccountSeed.runIfRequested(account: account, accountManager: sharedContext.accountManager)
        #endif
    }

    func applyExternalLoginCode(_ code: String) { authBackend.applyExternalLoginCode(code) }

    deinit {
        account.shouldBeServiceTaskMaster.set(.single(.never))
        updates.dispose()
    }

}

enum ApplicationContextLaunchAction {
    case openChat(PeerId)
    case navigate(LoomScreenHost)
    case preferences
    case story(PeerId)
}

final class AuthorizedApplicationContext: NSObject, LoomSplitDelegate {

    var rootView: LoomView { return split.view }

    let context: AccountContext
    private let window:Window
    private let split: LoomSplit
    private var splitLayout: MainSplitLoomLayout?
    private var wallpaperPhase = 0
    private let leftController: MainShellSession
    private let rightController:LoomNavigationHost
    private let emptyController: LoomScreenHost
    private var hiddenEmptyController: LoomScreenHost?
    private var pluginEmptyController: LoomScreenController?
    private var pluginEmptyKey, endedPluginEmptyKey: String?
    private var currentEmptyController: LoomScreenHost { hiddenEmptyController ?? pluginEmptyController ?? emptyController }

    func updateHiddenChatsMode(_ isPrivate: Bool) {
        let previous = self.currentEmptyController
        if isPrivate {
            self.hiddenEmptyController = LoomScreens.controller("widget.emptychat", context: context, state: ["hiddenSpace": true]) as? LoomScreenHost ?? LoomScreenHost()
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

    private lazy var entertainment = EntertainmentPanel.screen(context: context)
    private var entertainmentSidebar: EntertainmentSidebarPane?
    private weak var forumSidebarOwner: LoomScreenHost?
    private var infoPane: LoomNavigationHost?
    private var infoRequested = false
    private var forumSidebarController: LoomScreenHost?
    private var forumSidebarOpen = false
    private var prefersEmojiSidebar = false
    private var sidebarResizeScheduled = false
    private var windowChromeScheduled = false
    private var loomPluginDock: TelegramLoomPluginDockPane?
    private weak var loomPluginDockOwner: LoomScreenHost?

    private var foldersSidebar: LeftSidebar?
    private var liveSplitLayout: MainSplitLoomLayout.Observation?

    private let subscriptions = DisposableSet()
    private var isInFullScreenTransition: Bool = false
    private var pendingApplyWindowChrome: Bool = false

    private var appliedChromeMode: Window.ChromeMode?
    private let _ready:Promise<Bool> = Promise()
    var readiness: Signal<Bool, NoError> { return _ready.get() }

    var ready: Signal<Bool, NoError> { return readiness |> filter { $0 } |> take (1) }

    func applyNewTheme() {
        rightController.backgroundColor = .clear
        for pane in split.panes where pane.splitPaneIsLoaded {
            if let navigation = pane as? LoomNavigationHost {
                navigation.updateLocalizationAndTheme(theme: theme)
            } else {
                (pane.splitPaneView as? AppearanceViewProtocol)?.updateLocalizationAndTheme(theme: theme)
            }
        }
        applyWallpaper()
    }

    private var hasSelectedChatPeer: Bool = false

    private func bumpWallpaperPhase() {
        wallpaperPhase = (wallpaperPhase + 7) % 8
        if split.wallpaper != nil { split.wallpaperPhase = wallpaperPhase }
    }

    private func applyWallpaper() {
        split.wallpaperInverted = theme.colors.isDark
        split.wallpaperPhase = wallpaperPhase
        split.wallpaper = wallpaperMode(theme.controllerBackgroundMode)
    }

    private func wallpaperMode(_ mode: TableBackgroundMode) -> LoomWallpaperMode? {
        func opaque(_ color: CGColor) -> CGColor {
            let rgb = PlatformColor(color).withAlphaComponent(1).sRGB
            func byte(_ channel: CGFloat) -> UInt32 {
                UInt32((max(0, min(1, channel)) * 255).rounded())
            }
            return LoomTheme.rgb(byte(rgb.redComponent) << 16 | byte(rgb.greenComponent) << 8 | byte(rgb.blueComponent))
        }
        switch mode {
        case .plain, .tiled:
            return nil
        case let .color(color):
            return .color(opaque(color))
        case let .gradient(colors, rotation):
            return colors.isEmpty ? nil : .gradient(colors.map(opaque), rotation: CGFloat(rotation ?? 0))
        case let .background(image, intensity, colors, rotation):
            let palette = (colors ?? []).map(opaque)
            let angle = CGFloat(rotation ?? 0)
            guard let pattern = image.cgImage else {
                return palette.isEmpty ? nil : .gradient(palette, rotation: angle)
            }
            return .pattern(pattern, size: image.size, colors: palette, intensity: CGFloat(intensity ?? 50), rotation: angle)
        }
    }

    private var launchAction: ApplicationContextLaunchAction?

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
        context.account.importableContacts.set(.single([:]))
        let layout = MainSplitLoomLayout.current
        let split = LoomSplit(frame: NSRect(origin: .zero, size: window.contentView!.bounds.size))
        self.split = split
        split.layoutTokens = LoomSkinHost.tokens
        split.sidebarSide = layout.sidebarSide
        split.collapseToSingle = true
        split.setProportion(LoomSplitProportion(min: 650, max: 1250), state: .dual)
        split.view.layer?.cornerRadius = 0
        splitLayout = layout
        rightController = LoomNavigationHost(emptyController, context.window) { ChatController.binding($0)?.isPrimaryChat == true }
        rightController.pushInterceptor = { [weak window] controller in
            guard let window else { return false }
            return LoomSkinHost.routePush(controller, in: window)
        }
        _ = HiddenChatsContext.context(for: context.account)
        HiddenChatsCoordinator.shared.reconcilePins(context: context)
        window.rootViewController = rightController
        leftController = MainShellSession(context)
        super.init()
        installBindings(context, window: window)
        observeWindow(context, window: window)
        observeAccount(context, window: window)
        installShortcuts(context, window: window)
        observePreferences(context, window: window)
        if let folders { updateFoldersSidebar(with: folders, layout: context.layout) }
        split.layout()
        prepareLaunch(launchSettings.navigation)
        if let callSession { context.showNavigationCall(callSession) }
        if let groupCallContext { context.showNavigationCall(groupCallContext) }
        inlinePlayerContext?.show(in: rightController)
        subscriptions.add(combineLatest(queue: .mainQueue(), chatListFilterPreferences(engine: context.engine), context.layoutValue).start(next: { [weak self] value, layout in
            self?.updateFoldersSidebar(with: value, layout: layout)
        }))
    }

    private func installBindings(_ context: AccountContext, window: Window) {
        context.bindings = AccountContextBindings(rootNavigation: { [weak self] in
            self?.rightController ?? LoomNavigationHost(LoomScreenHost.self, LoomScreenHost(), window)
        }, mainController: { [weak self] in
            self?.leftController.root ?? LoomScreenHost()
        }, globalSearch: { [weak self] search, peerId, cached in
            guard let shell = self?.leftController else { return }
            shell.showChatList()
            shell.globalSearch(search, peerId: peerId, cached: cached)
        }, entertainment: { [weak self, weak context] in
            guard let context else { fatalError("Account context unavailable") }
            return self?.entertainment ?? EntertainmentPanel.screen(context: context, size: .zero)
        }, switchSplitLayout: { [weak self] state in
            self?.split.state = state.loom
            self?.split.needsLayout = true
        }, needFullsize: { [weak self] in self?.split.needFullsize() })
        context.bindings.doGlobalBackgroundAction = { [weak self] in self?.bumpWallpaperPhase() }
    }

    private func observeWindow(_ context: AccountContext, window: Window) {
        subscriptions.add((context.globalPeerHandler.get() |> deliverOnMainQueue).start(next: { [weak self] location in
            guard let self else { return }
            self.hasSelectedChatPeer = location != nil
            self.updateEntertainmentSidebar()
        }))
        subscriptions.add((context.account.stateManager.termsOfServiceUpdate |> deliverOnMainQueue).start(next: { terms in
            if terms != nil { LoomScreens.present("auth.terms", context: context) }
        }))
        LoomPopovers.closeAll(in: context.window)
        LoomModals.closeAll(in: context.window)
        LoomMenuPresenter.closeAll()
        if #available(macOS 10.15, *), let walletContext = context.walletContext {
            subscriptions.add(AccountTonConnect(context: context, wallet: walletContext))
        }
        self.split.mustMinimisize = FastSettings.isMinimisize
        self.split.delegate = self
        liveSplitLayout = MainSplitLoomLayout.observe { [weak self] layout in
            self?.applySplitLayout(layout)
        }
        rightController.controllerDidChange = { [weak self] in
            self?.updatePluginCurrentScreen()
            if LoomSkinHost.token("peerSidebarWidth", screen: "chat.header.stack") != nil { self?.updateEntertainmentSidebar() }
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

    private func observeAccount(_ context: AccountContext, window: Window) {
        let accountId = context.account.id
        var nextSimNotice: TimeInterval = 0
        subscriptions.add((context.engine.accountData.simBindLimitedEvents() |> deliverOnMainQueue).start(next: { [weak context, weak window] in
            guard let window, let context, appDelegate?.currentContext === context, window.isKeyWindow, appDelegate?.sharedApplicationContextValue?.notificationManager.isLocked == false else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now >= nextSimNotice else { return }
            if LoomAppUI.toast(translate(key: "SimBinding.Toast.LimitedPassive", []), for: window) != nil {
                nextSimNotice = now + 300
            }
        }))
        subscriptions.add((context.account.loggedOut |> deliverOnMainQueue).start(next: { value in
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
        subscriptions.add((context.account.stateManager.displayAlerts |> deliverOnMainQueue).start(next: { alerts in
            for text in alerts {
                final class ServerNoticeAnalytics {
                    private var isShown = true
                    init() { Analytics.shared.screens.showStandalone(.appServerNotice, owner: self) }
                    func end() {
                        guard isShown else { return }
                        isShown = false
                        Analytics.shared.screens.hideStandalone(owner: self)
                    }
                    deinit { end() }
                }
                let analytics = ServerNoticeAnalytics()
                if text.isDropAuth {
                    LoomAppUI.ask(text.text, ok: L.editAccount.logout, cancel: L.modal.cancel, for: window) { answer in
                        if answer.ok {
                            let _ = logoutFromAccount(id: context.account.id, accountManager: context.sharedContext.accountManager, alreadyLoggedOutRemotely: false).start()
                        }
                        analytics.end()
                    }
                } else {
                    LoomAppUI.info(text.text, for: window) { _ in analytics.end() }
                }
            }
        }))
    }

    private func installShortcuts(_ context: AccountContext, window: Window) {
        window.set(shortcut: "open_saved_messages", with: self, priority: .low) { [weak self] _ -> KeyHandlerResult in
            if let navigation = self?.rightController { LoomScreens.open("chat.screen", context: context, state: ["peerId": .int(Int(context.peerId.toInt64()))], presentation: .push, navigation: navigation) }
            return .invoked
        }
        window.set(shortcut: "show_chats", with: self, priority: .low) { [weak self] _ -> KeyHandlerResult in
            self?.leftController.showChatList()
            return .invoked
        }
        window.set(shortcut: "show_calls", with: self, priority: .low) { [weak self] _ -> KeyHandlerResult in
            self?.leftController.showCalls()
            return .invoked
        }
        window.set(shortcut: "show_settings", with: self, priority: .low) { [weak self] _ -> KeyHandlerResult in
            self?.leftController.showPreferences()
            return .invoked
        }
        let digits: [KeyboardKey] = [.One, .Two, .Three, .Four, .Five, .Six, .Seven, .Eight, .Nine]
        func registerChats(_ keys: [KeyboardKey], force: Bool) {
            for (index, key) in keys.enumerated() {
                window.set(handler: { [weak self] _ in
                    self?.leftController.openChat(index, force: force)
                    return .invoked
                }, with: self, for: key, priority: .low, modifierFlags: force ? [.command, .option] : [.command])
            }
        }
        registerChats(digits, force: false)
        window.set(shortcut: "lock_passcode", with: self, priority: .supreme) { _ -> KeyHandlerResult in
            if HiddenChatsContext.context(for: context.account).isPrivate {
                HiddenChatsCoordinator.shared.leaveAll(animated: true)
                return .invoked
            }
            Analytics.shared.send(AnalyticsEvents.shortcutUse(shortcut: .lock))
            appDelegate?.sharedApplicationContextValue?.notificationManager.updatePasslock()
            let hasPasscode = context.sharedContext.accountManager.transaction { $0.getAccessChallengeData() != .none } |> deliverOnMainQueue
            _ = hasPasscode.startStandalone(next: { value in
                if !value {
                    LoomScreens.open("settings.passcode_settings", context: context, presentation: .push)
                }
            })
            return .invoked
        }
        registerChats(digits + [.Minus], force: true)
        for (index, key) in digits.enumerated() {
            window.set(handler: { [weak self] _ in
                self?.switchAccount(index)
                return .invoked
            }, with: self, for: key, priority: .low, modifierFlags: [.control])
        }
        window.set(shortcut: "switch_account", with: self, priority: .supreme) { _ -> KeyHandlerResult in
            LoomScreens.open("quick.switcher", context: context, state: ["mode": .string("accounts")])
            return .invoked
        }
        weak var altTabController: AltTabSwitcher? = nil
        var altTabData: AltTabSwitcherData? = nil
        subscriptions.add(
            (preloadAltTabSwitcherData(context: context)
                |> deliverOnMainQueue
            ).start(next: { data in
                altTabData = data
            })
        )
        window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard self != nil else { return .rejected }
            if let existing = altTabController, existing.isLoaded() {
                existing.selectNext()
                return .invoked
            }
            guard let data = altTabData, !data.isEmpty else {
                return .rejected
            }
            let modal = LoomScreens.open("chat.switcher", context: context, state: ["ids": .list(data.peers.map { .string(String($0.id.toInt64())) })], native: ["avatarPeers": data.peers]) as? LoomScreenModal
            altTabController = modal?.screen.host()
            return .invoked
        }, with: self, for: .Tab, priority: .supreme, modifierFlags: [.control])
        window.set(handler: { _ -> KeyHandlerResult in
            if let existing = altTabController, existing.isLoaded() {
                existing.selectPrevious()
                return .invoked
            }
            return .rejected
        }, with: self, for: .Tab, priority: .supreme, modifierFlags: [.control, .shift])
        #if DEBUG
        window.set(handler: { _ -> KeyHandlerResult in
            return .invoked
        }, with: self, for: .Y, priority: .supreme, modifierFlags: [.command])
        #endif
        window.set(handler: { _ -> KeyHandlerResult in
            LoomScreens.open("settings.shortcuts", context: context, presentation: .push)
            return .invoked
        }, with: self, for: .Slash, priority: .low, modifierFlags: [.command])
    }

    private func observePreferences(_ context: AccountContext, window: Window) {
        subscriptions.add(( context.account.postbox.preferencesView(keys: [PreferencesKeys.suggestedLocalization]) |> mapToSignal { preferences -> Signal<SuggestedLocalizationInfo, NoError> in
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
            if suggestionInfo.availableLocalizations.count >= 2, let controller = LoomScreens.modal("settings.language.suggestion", context: context, state: ["data": .record([
                "code": .string(suggestionInfo.languageCode),
                "languages": .list(suggestionInfo.availableLocalizations.map { .record(["code": .string($0.languageCode), "title": .string($0.title), "localizedTitle": .string($0.localizedTitle)]) }),
                "header": .string(suggestionInfo.localizedKey("Suggest.Localization.Header")), "englishHeader": .string(NativeLocalization("Suggest.Localization.Header")),
                "other": .string(suggestionInfo.localizedKey("Suggest.Localization.Other")), "englishOther": .string(NativeLocalization("Suggest.Localization.Other")),
            ])]) {
                LoomScreens.present(controller, for: window)
            }
        }))
        subscriptions.add(context.engine.peers.managedUpdatedRecentPeers().start())
        subscriptions.add(context.account.stateManager.appliedIncomingReadMessages.start(next: { msgIds in
            UNUserNotifications.current?.clearNotifies(by: msgIds)
        }))
        subscriptions.add(context.account.postbox.combinedView(keys: [.unreadCounts(items: [.total(nil), .totalInGroup(Namespaces.PeerGroup.archive)])]).start(next: { [account = context.account] _ in
            UNUserNotifications.current?.clearReadNotifies(accountId: account.id, postbox: account.postbox)
        }))
        subscriptions.add(applyUpdateTextIfNeeded(context.account.postbox).start())
    }

    private func prepareLaunch(_ navigation: LaunchNavigation?) {
        if case .settings = navigation {
            launchAction = .preferences
            _ready.set(leftController.settings.ready.get())
            leftController.tabController.select(index: leftController.settingsIndex)
            return
        }
        _ready.set(leftController.chatPage.ready.get())
        leftController.showChatList()
        func prepare(_ controller: LoomScreenHost) {
            controller.navigationController = rightController
            controller.loadViewIfNeeded(rightController.bounds)
            launchAction = .navigate(controller)
            _ready.set(combineLatest(leftController.chatPage.ready.get(), controller.ready.get()) |> map { $0 && $1 })
        }
        switch navigation {
        case let .profile(peer, necessary):
            guard necessary || context.layout != .single else { return }
            prepare(PeerInfoSession(context: context, peer: peer._asPeer()).makePage())
        case let .chat(peerId, necessary):
            guard necessary || context.layout != .single else { return }
            let secret = peerId.namespace == Namespaces.Peer.SecretChat
            if LockdownMode.requiresChatAuthorization(scope: secret ? .extended : .baseline),
               peerId.namespace == Namespaces.Peer.CloudUser || secret, peerId != context.peerId {
                launchAction = .openChat(peerId)
            } else {
                prepare(LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as! LoomScreenController)
            }
        case let .story(peerId):
            launchAction = .story(peerId)
        case let .thread(threadId, fromId, threadData, _):
            if let fromId {
                context.navigateToThread(threadId, fromId: fromId)
            } else if threadData != nil {
                _ = (ForumUI.openTopic(Int64(threadId.id), peerId: threadId.peerId, context: context) |> take(1)).start()
            }
        case .settings, nil:
            break
        }
    }

    private var folders: ChatListFolders?
    private let foldersReadyDisposable = MetaDisposable()
    private var hasFoldersSidebar: Bool { folders.map { !$0.isEmpty && $0.sidebar } ?? false }

    private var foldersOnRight: Bool { splitLayout?.foldersSide.isRight(in: split.userInterfaceLayoutDirection) == true }

    private func isChatListOnRight(in state: SplitViewState) -> Bool {
        state != .single && splitLayout?.sidebarSide == .trailing
    }

    private func foldersSidebarWidth(for state: SplitViewState) -> CGFloat {
        guard let layout = splitLayout else { return 90 }
        return state == .minimisize ? layout.foldersCollapsedWidth : layout.foldersWidth
    }

    private func applySplitLayout(_ layout: MainSplitLoomLayout) {
        split.layoutTokens = LoomSkinHost.tokens
        if infoRequested || infoPane != nil { updateEntertainmentSidebar() }
        guard layout != splitLayout else {
            updateSplitChrome(for: split.state.legacy, animated: true)
            return
        }
        let split = self.split
        let previousWidth = foldersSidebarWidth(for: .single)
        split.updateSidebarLayout(animated: true) {
            splitLayout = layout
            split.sidebarSide = layout.sidebarSide
            configureFoldersSidebarPane()
            updateSplitChrome(for: split.state.legacy, animated: true)
        }
        if hasFoldersSidebar, previousWidth != foldersSidebarWidth(for: .single) { updateWindowMinimum() }
    }

    private func configureFoldersSidebarPane() {
        let split = self.split
        guard let sidebar = foldersSidebar?.controller,
              let layout = splitLayout, split.contains(pane: sidebar) else { return }
        split.setSidebarAccessory(pane: sidebar, side: layout.foldersSide, width: layout.foldersWidth, collapsedWidth: layout.foldersCollapsedWidth)
    }

    private func updateSplitChrome(for state: SplitViewState, animated: Bool = false) {
        let hasFolders = hasFoldersSidebar
        let chatListOnRight = isChatListOnRight(in: state)
        leftController.root.insets = NSEdgeInsets()
        let folderAtWindowEdge = hasFolders && !chatListOnRight && !foldersOnRight
        let buttonsOverContent = !window.isFullScreen && LoomSkinHost.titlebar == nil
        foldersSidebar?.setWindowFacts(SidebarWindowFacts(atLeadingEdge: folderAtWindowEdge, underWindowButtons: splitLayout?.foldersUnderWindowButtons ?? true, fullScreen: window.isFullScreen, skinTitlebar: LoomSkinHost.titlebar != nil), animated: animated)
        let leadingFolderWidth = folderAtWindowEdge ? foldersSidebarWidth(for: state) : 0
        let windowButtonsOverContent = buttonsOverContent && !(state == .single && !hasFolders)
        let controlsInset = windowButtonsOverContent ? Window.controlsInset : 0
        let listInset = chatListOnRight ? 0 : max(0, controlsInset - leadingFolderWidth - leftController.root.insets.left)
        leftController.chatList.setFolderSidebarWindowControlsInset(hasFolders ? listInset : nil)
        let pushedPageInset = state == .minimisize ? 0 : listInset
        if leftController.navigation.navigationBarLeftPosition != pushedPageInset {
            leftController.navigation.navigationBarLeftPosition = pushedPageInset
            for page in leftController.navigation.stack.reversed() {
                if let forum = PeerListSession.binding(page), forum.mode.isFullForum {
                    forum.setWindowButtonsInset(pushedPageInset)
                } else if let community = page as? LoomScreenController, community.screenId == "chatlist.community" {
                    community.set("windowControlsInset", .double(Double(pushedPageInset)))
                }
            }
        }
        leftController.chatList.setWindowButtonsInset(pushedPageInset)
        if window is AppWindow {
            let rootUsesWindowEdge = state == .single || chatListOnRight
            let inset = rootUsesWindowEdge ? max(0, controlsInset - leadingFolderWidth) : 0
            if rightController.navigationBarLeftPosition != inset { rightController.navigationBarLeftPosition = inset }
        }
        split.needsLayout = true
    }

    private func updateFoldersSidebar(with folders: ChatListFolders, layout: SplitViewState) {
        let previousSidebar = self.folders.map { !$0.isEmpty && $0.sidebar }
        self.folders = folders
        let currentSidebar = hasFoldersSidebar
        if currentSidebar != previousSidebar {
            let readySignal: Signal<Bool, NoError>
            if !currentSidebar {
                if let existing = foldersSidebar?.controller { split.remove(pane: existing) }
                foldersSidebar = nil
                readySignal = .single(true)
            } else {
                let sidebar = LeftSidebar(context, filterData: leftController.chatList.filterSignal, frame: NSMakeRect(0, 0, foldersSidebarWidth(for: layout), split.view.bounds.height))
                foldersSidebar = sidebar
                readySignal = sidebar?.ready ?? .single(true)
            }
            foldersReadyDisposable.set(readySignal.start(next: { [weak self] _ in
                guard let self else { return }
                let state = self.split.state.legacy
                let width = self.foldersSidebarWidth(for: state)
                self.updateSplitChrome(for: state)
                let split = self.split
                if let sidebar = self.foldersSidebar?.controller, !split.contains(pane: sidebar) {
                    split.insert(pane: sidebar, proportion: LoomSplitProportion(min: width, max: width), at: 0)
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
                self.updateWindowMinimum()
            }))
            scheduleWindowChrome()
        }
    }

    func setForumSidebar(owner: LoomScreenHost, controller: LoomScreenHost?, open: Bool) {
        guard context.bindings.rootNavigation().controller === owner || forumSidebarOwner === owner else { return }
        let opening = forumSidebarOwner !== owner || !forumSidebarOpen
        forumSidebarOwner = controller == nil ? nil : owner
        forumSidebarController = controller
        forumSidebarOpen = controller != nil && open
        if forumSidebarOpen && opening { prefersEmojiSidebar = false; infoRequested = false }
        updateEntertainmentSidebar(animated: true, replacementIsPop: !forumSidebarOpen)
    }

    func focusEntertainmentSidebar(_ visible: Bool, animated: Bool) {
        if animated && visible { infoRequested = false }
        if animated { prefersEmojiSidebar = visible }
        updateEntertainmentSidebar(animated: true, replacementIsPop: !animated || !visible)
    }

    func setLoomPluginDock(_ content: NSView?, peer: LoomPluginPeer?) -> Bool {
        if let content {
            guard let chat = ChatController.binding(context.bindings.rootNavigation().controller), hasSelectedChatPeer,
                  peer == nil || peer == TelegramLoomPlugins.pluginPeer(chat.chatInteraction.peerId) else { return false }
            loomPluginDock = TelegramLoomPluginDockPane(content) { [weak self] in
                if let self { TelegramLoomPlugins.closeDock(self.context) }
            }
            loomPluginDockOwner = chat.page
        } else {
            loomPluginDock = nil
            loomPluginDockOwner = nil
        }
        updateEntertainmentSidebar(animated: true, replacementIsPop: content == nil)
        return true
    }

    var loomPluginOverlayColumns: (left: NSView, right: NSView) { (leftController.root.view, rightController.view) }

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

    func updateEntertainmentSidebar(animated: Bool = false, replacementIsPop: Bool = false) {
        let peerSidebarWidth = LoomSkinHost.token("peerSidebarWidth", screen: "chat.header.stack")
        if let width = peerSidebarWidth, width > 0,
           let chat = ChatController.binding(rightController.controller), chat.mode == .history, chat.isLoaded() {
            let header = chat.genericView.bubblesView
            let available = (chat.chatInteraction.peerId != context.peerId || !header.showsForumSidebarButton) && split.canShowTrailing(width: CGFloat(width), minimumLeadingWidth: 380) && split.state.legacy != .single && loomPluginDock == nil
            header.infoHandler = available ? { [weak self] in self?.togglePeerPane() } : nil
            header.infoVisible = available && infoRequested
            if available && infoRequested, let peer = chat.chatInteraction.presentation.peer, peer.restrictionText(context.contentSettings) == nil {
                if PeerInfoSession.binding(infoPane?.empty)?.peerId != peer.id {
                    infoPane = LoomNavigationHost(PeerInfoSession(context: context, peer: peer, sidebarClose: { [weak self, weak chat] in
                        guard let self, let chat, self.rightController.controller === chat.page, self.infoRequested else { return }
                        self.togglePeerPane()
                    }).makePage(), window)
                    infoPane?.navigationController = rightController
                }
                split.setTrailing(pane: infoPane, width: CGFloat(width), minimumLeadingWidth: 380, animated: animated, replacementIsPop: false, owner: chat.page)
                return
            }
        }
        if peerSidebarWidth == nil { infoRequested = false }
        infoPane = nil
        if let loomPluginDock {
            let root = context.bindings.rootNavigation().controller
            if let owner = loomPluginDockOwner, root === owner, hasSelectedChatPeer {
                split.setTrailing(pane: loomPluginDock, width: 320, minimumLeadingWidth: .greatestFiniteMagnitude, animated: animated, overlayWhenNarrow: true, replacementIsPop: replacementIsPop, owner: owner)
                return
            }
            if hasSelectedChatPeer, let chat = ChatController.binding(root), TelegramLoomPlugins.retargetDock(context, peer: chat.chatInteraction.peerId) {
                loomPluginDockOwner = chat.page
                split.setTrailing(pane: loomPluginDock, width: 320, minimumLeadingWidth: .greatestFiniteMagnitude, animated: animated, overlayWhenNarrow: true, replacementIsPop: replacementIsPop, owner: root)
                return
            }
            TelegramLoomPlugins.closeDock(context)
            if self.loomPluginDock == nil { return }
        }
        if FastSettings.sidebarShown, hasSelectedChatPeer, entertainmentSidebar == nil, let sidebar = EntertainmentSidebarPane(context: context) {
            sidebar.screen.observe("canSendMessages") { [weak self] _ in self?.updateEntertainmentSidebar(animated: true, replacementIsPop: true) }
            entertainmentSidebar = sidebar
            leftController.entertainmentSidebarNavigationChanged = { [weak self] in self?.updateEntertainmentSidebar(animated: true, replacementIsPop: true) }
        }
        let selected = selectedSidebar
        let width = selected === forumSidebarController ? peerSidebarWidth.map { CGFloat($0) } : nil
        split.setTrailing(pane: selected, width: selected == nil ? 0 : (width ?? EntertainmentSidebarPane.paneWidth), minimumLeadingWidth: selected == nil ? 0 : 380, animated: animated, overlayWhenNarrow: selected != nil && selected === forumSidebarController, replacementIsPop: replacementIsPop, owner: ChatController.binding(context.bindings.rootNavigation().controller)?.page)
    }

    private func togglePeerPane() {
        infoRequested.toggle()
        updateEntertainmentSidebar(animated: true, replacementIsPop: !infoRequested)
    }

    private var canShowEntertainmentInCurrentChat: Bool {
        ChatController.binding(context.bindings.rootNavigation().controller)?.canShowEntertainmentSidebar == true
    }

    func isEntertainmentSidebarAvailable(in window: PlatformWindow?) -> Bool {
        window === self.window && canShowEntertainmentInCurrentChat && canFitEntertainment
    }
    private var canFitEntertainment: Bool {
        split.state.legacy != .single && split.state.legacy != .minimisize && split.canShowTrailing(width: EntertainmentSidebarPane.paneWidth, minimumLeadingWidth: 380)
    }

    private var selectedSidebar: LoomSplitPane? {
        let forum = forumSidebarOpen && forumSidebarOwner === context.bindings.rootNavigation().controller && hasSelectedChatPeer ? forumSidebarController : nil
        guard FastSettings.sidebarShown, hasSelectedChatPeer, let entertainmentSidebar,
              entertainmentSidebar.canShow(inChat: canShowEntertainmentInCurrentChat),
              canFitEntertainment,
              forum == nil || prefersEmojiSidebar else { return forum }
        return entertainmentSidebar
    }

    func isEntertainmentSidebarVisible(in window: PlatformWindow?) -> Bool {
        window === self.window && infoPane == nil && selectedSidebar is EntertainmentSidebarPane
    }

    private func updateWindowMinimum() {
        let width: CGFloat = 380 + (hasFoldersSidebar ? foldersSidebarWidth(for: .single) : 0)
        LoomWindowScale.shared.setMinimum(NSMakeSize(width, 550), for: window)
    }

    func runLaunchAction() {
        switch launchAction {
        case .preferences:
            leftController.tabController.select(index: leftController.settingsIndex)
        case let .navigate(controller):
            leftController.showChatList()
            context.bindings.rootNavigation().push(controller, context.layout == .single)
        case let .openChat(peerId):
            leftController.showChatList()
            navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peerId), animated: context.layout == .single)
        case let .story(peerId):
            leftController.showChatList()
            StoryModalController.ShowStories(context: context, isHidden: false, initialId: StoryInitialIndex(peerId: peerId, id: nil, messageId: nil), singlePeer: true)
        case nil:
            leftController.showChatList()
        }
        launchAction = nil
        Queue.mainQueue().justDispatch { [weak self] in
            self?.leftController.prepareControllers()
        }
    }

    private func switchAccount(_ index: Int) {
        let shared = context.sharedContext
        _ = (shared.activeAccounts |> take(1) |> deliverOnMainQueue).start(next: { value in
            guard !value.accounts.isEmpty else { return }
            let account = value.accounts[min(index, value.accounts.count - 1)]
            shared.switchToAccount(id: account.0, action: nil)
        })
    }

    func splitResizeCursor(at point: NSPoint) -> NSCursor? {
        let trailing = split.sidebarSide == .trailing
        if FastSettings.isMinimisize {
            return trailing ? .resizeLeft : .resizeRight
        } else {
            if split.bounds.width - point.x <= 380 { return trailing ? .resizeRight : .resizeLeft }
            return PlatformCursorShape.resizeLeftRight.nativeCursor
        }
    }

    func splitViewShouldResize(at point: NSPoint) {
        if !FastSettings.isMinimisize {
            let fixedLeading = self.split.fixedLeadingWidth
            let maxWidth = self.split.bounds.width - 380 - fixedLeading
            let adjustedX = point.x - fixedLeading
            let result = round(min(max(adjustedX, 300), maxWidth))
            FastSettings.updateLeftColumnWidth(result)
            self.split.updateStartSize(size: NSMakeSize(result, result), pane: leftController.root)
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
        let split = self.split
        let compact = state == .minimisize && !split.isAutoMinimisize
        if FastSettings.isMinimisize != compact { FastSettings.isMinimisize = compact }
        split.mustMinimisize = compact
        updateSplitChrome(for: state)
        switch state {
        case .single:
            if split.contains(pane: leftController.root) { split.remove(pane: leftController.root) }
        case .dual, .minimisize:
            if rightController.empty !== currentEmptyController { rightController.empty = currentEmptyController }
            let width = state == .dual ? FastSettings.leftColumnWidth : 90
            if split.contains(pane: leftController.root) {
                split.updateStartSize(size: NSSize(width: width, height: width), pane: leftController.root)
            } else {
                split.insert(pane: leftController.root, proportion: LoomSplitProportion(min: width, max: width), at: split.fixedPaneCount)
            }
        default:
            return
        }
        if !split.contains(pane: rightController) {
            let index = split.fixedPaneCount + (state == .single ? 0 : 1)
            split.insert(pane: rightController, proportion: LoomSplitProportion(min: 380, max: .greatestFiniteMagnitude), at: index)
        }
        if state == .single, rightController.empty !== leftController.root { rightController.empty = leftController.root }
        context.layout = state
        scheduleWindowChrome()
    }

    func splitViewIsCanMinimisize() -> Bool { return self.leftController.isCanMinimisize() }

    deinit {
        window.removeAllHandlers(for: self)
        subscriptions.dispose()
        viewer?.close()
        foldersReadyDisposable.dispose()
        context.cleanup()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleFullScreenWillChange(_ _: Notification) { isInFullScreenTransition = true }

    @objc private func handleScaleLayout() {
        applyWindowChrome(forState: split.state.legacy)
        updateEntertainmentSidebar()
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
            self.updateEntertainmentSidebar()
        }
    }

    @objc private func handleFullScreenDidChange(_ _: Notification) {
        isInFullScreenTransition = false
        updateSplitChrome(for: split.state.legacy)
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
        let mode: Window.ChromeMode = (state == .single && !hasFoldersSidebar) ? .compact : .standard
        if appliedChromeMode == mode {
            return
        }
        appliedChromeMode = mode
        window.applyChrome(mode)
    }

}

extension AccountContext {
    func showNavigationCall(_ call: Any) {
        let binding: CallNavigationLoomContent.Binding
        if let group = call as? GroupCallContext { binding = group.navigationLoomBinding }
        else if let session = call as? PCallSession { binding = CallNavigationLoomContent.binding(for: session) }
        else { return }
        CallNavigationLoomContent.show(in: bindings.rootNavigation(), environment: loomUI, session: call, binding: binding)
    }
}
