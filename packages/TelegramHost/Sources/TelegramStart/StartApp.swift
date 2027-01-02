import AppWiring
import AuthUI
import ChatHistoryModel
import ChatListUI
import ChatUI
import ContentDigest
import FeatureNavigation
import FeatureScreensUI
import Foundation
import InputDataUI
import Localization
import LoomCompilerXPC
import LoomApp
import LoomUI
import LottiePlayer
import MediaRecorder
import PlatformServices
import SceneEffects
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMedia
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils
import WindowChrome

final class StartApp {
    private static let savingTime: TimeInterval = 2
    let window: PortableWindow
    private(set) var unopened: String?
    private var waitingLink: (link: String, receivedWhileLocked: Bool)?, waitingFiles: [URL] = []
    private let folder: StartFolder
    let warn: (String) -> Void
    private let language: AppLanguage
    let shared: StartShared
    private let incomingCalls: IncomingCalls
    private let navigation: LoomNavigationHost
    let libraries: StartLibraries
    let chats = ChatWindows<StartShared, StartContext>(open: { parent, size, minimum in
        guard PortableWindow.presenter != nil else { return nil }
        let window = PortableWindow(size: size)
        window.orderOut(nil)
        window.minSize = TelegramStart.minimumSize(for: size, minimum: minimum)
        window.backingScaleFactor = System.backingScale
        return StartContext(parent.account, shared: parent.sharedContext, window: window, environment: parent.loomUI, isExternal: true,
                            initialData: AccountContextInitialData(isPremium: parent.isPremium, appConfiguration: .init(value: parent.appConfiguration)))
    }, show: { chat in
        guard let window = chat.context.hostWindow as? PortableWindow else { return }
        window.rootController = chat.navigation
        window.root.addSubview(chat.split.view)
        chat.subscriptions.add(StartTheme.colorTitleBar(of: window))
        chat.subscriptions.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak navigation = chat.navigation] in
            navigation?.applyAppearance($0.presentation)
        }))
    }, account: StartContext.current(for:))
    private let settings = UserDefaults.settings
    private let subscriptions = DisposableSet()
    private let stamp = AppStamp()
    private let signInDissolve = SignInDissolve()
    private let screenSigner: LoomOverrideSigner
    private var memory: MemoryPressureMonitor?, presence: AccountPresence?, renderingVisibility: RenderingVisibility?
    private lazy var spotlights = SpotlightAccounts(isLocked: { [shared] in shared.lock.refusesChanges })
    private lazy var searchRequests = SpotlightRequests(context: { [weak self] in self?.context })
    private var signIn: SignIn?, session: StartContext?
    private var isSaved = false
    private(set) var context: StartContext?
    private var restricted: RestrictedAccountPage?, notifications: StartNotifications?
    private(set) var main: MainWindow?
    #if DEBUG
    private var everyPage: StartPages?
    #endif
    private var storyToOpen: EnginePeer.Id?
    private var pages: LoomNavigationHost { main?.pages ?? navigation }
    private lazy var environment = LoomUIEnvironment(overrides: stamp.customizations(in: folder.url), signer: screenSigner, requireSignatures: true, themeKey: { ObjectIdentifier(theme) }, retheme: { $0.theme = AppTheme.loomTheme(theme) }) { [libraries] in libraries.context() }

    private lazy var screenUpdates = AppScreenUpdates(resolver: environment.resolver, stamp: stamp, source: .init(stamp, folder: folder.url), verify: { Ed25519.isValidSignature($1, for: $0, publicKey: $2) }) { StartContext.current }

    init(_ folder: StartFolder, encryption: EngineValueBoxEncryptionParameters, window: PortableWindow, scale: Signal<CGFloat, NoError>, isDark: Bool?, usesTestServers: Bool, language: AppLanguage, updates: StartUpdates, warn: @escaping (String) -> Void) {
        (self.folder, self.window, self.language, self.warn) = (folder, window, language, warn)
        screenSigner = DatabaseKey.screenSigner(encryption)
        shared = StartAccounts.open(folder, encryption: encryption, usesTestServers: usesTestServers)
        incomingCalls = IncomingCalls(shared)
        PasscodeCredentialHooks.install(.database(rootPath: { folder.url.path }, encryption: { folder.key }))
        StartTheme.install(isDark: isDark)
        LottieRemoteHooks.install(log: warn)
        StartStore.install()
        navigation = LoomNavigationHost(LoomScreenHost(frame: .zero), window)
        navigation.defaultEmpty.barTitle = ""
        libraries = StartLibraries(shared, window: window, updates: updates)
        WindowChrome.install()
        #if DEBUG
        LiveLoom.install(resolver: { [unowned self] in environment.resolver }, strings: { reloadEnglishCatalog(from: $0.appendingPathComponent("en.lproj/Localizable.strings")).map { ["en": $0] } })
        #endif
        AppScenes.install()
        LoomScreenConfiguration.missingLibrary = { [unowned self] in
            warn($0)
            if main != nil || session == nil { libraries.unavailable() }
        }
        LoomScreenConfiguration.missingScreen = LoomScreenConfiguration.missingLibrary
        NavigationBarStyle.makeContext = { [unowned self] in environment.refreshTheme() }
        LoomModals.makeContext = NavigationBarStyle.makeContext
        InputDataUIHooks.install(mainWindow: { [window] in window }, loomEnvironment: { [unowned self] in StartTheme.environment(for: $0, app: environment) }, globalLinkExecutor: { globalLinkExecutor })
        AppHooks.installAvatars()
        LoomCompilerClient.install()
        screenUpdates.installWithSkins()
        screenUpdates.launch()
        shared.accountReady = { [weak self] in self?.screenUpdates.accountReady() }
        installChatListActions()
        var openings = AppLinks(window: { [window] in window }, handlesPluginLinks: true)
        openings.accounts = { [weak self] in self?.context.map { [$0] } ?? [] }
        openings.loginCode = { [weak self] in self?.signIn?.applyExternalLoginCode($0) }
        openings.isClosed = { [chats] in $0.isExternal && !chats.isOpen($0) }
        installLinks(openings)
        chats.register()
        Self.installChat()
        StartMapPictures.install()
        installCalls()
        HiddenChatsCoordinator.shared.install(rootPath: folder.url.path, accountManager: shared.accountManager, isPasscodeLocked: shared.isPasscodeLocked, context: { [weak self] in self?.context },
                                              showEmptyPage: { [weak self] in self?.main?.showEmptyPage(isPrivate: $0) }, closeWindows: { [chats] in chats.close(peerIds: $0, accountId: $1) })
        KeyboardShortcutsCatalog.install()
        window.rootController = navigation
        navigation.loadViewIfNeeded(window.root.bounds)
        navigation.viewWillAppear(false)
        window.root.addSubview(navigation.view)
        followAppearance(isDark, scale)
        window.makeKeyAndOrderFront(nil)
        navigation.viewDidAppear(false)
        shared.showUpgrade = { [window] progress, running in
            DatabaseUpgradeOverlay.update(progress, upgrading: running, in: window)
        }
        let termination = NotificationCenter.default.observe([Platform.current.application.notification(.willTerminate)]) { [weak self] in
            self?.saveBeforeExit()
            TelegramLoomPlugins.shutdown()
        }
        AppQuit.asking = { [weak self] quit in self.map { $0.leave($0.openWindows, then: quit) } ?? quit() }
        subscriptions.add(ActionDisposable { termination.cancel(); AppQuit.asking = { $0() } })
        shared.observeSettings(); shared.followSkin()
        subscriptions.add(language.follow(shared.accountManager))
    }

    static func installChat() {
        installEntertainment()
        AppHooks.installMediaRecorder()
        AppHooks.installChat()
        AppHooks.installProfile()
        ChatLoomScreens.register()
    }

    func open(_ arrival: StartArrival, receivedWhileLocked: Bool) {
        switch arrival {
        case let .link(link):
            guard AppLinks.accepts(link) else { return }
            waitingLink = (link, receivedWhileLocked || shared.lock.state.isPasscodeLocked)
        case let .files(files): for file in files where !waitingFiles.contains(file) { waitingFiles.append(file) }
        }
        window.makeKeyAndOrderFront(nil)
        openArrivals()
    }

    private func openArrivals() {
        if let quit = waitingQuit, !shared.lock.state.isLocked { waitingQuit = nil; leave(openWindows, then: quit) }
        guard !shared.lock.state.isPasscodeLocked, context != nil || signIn != nil && shared.openAccounts.state?.primary == nil else { return }
        if let (link, startsInteractively) = waitingLink {
            if let context {
                waitingLink = nil
                NotificationNavigation.uncoverChats()
                window.makeKeyAndOrderFront(nil)
                AppLinks.open(link, startsInteractively: startsInteractively, in: context)
            } else if AppLinks.openSignedOut(link, accountManager: shared.accountManager) {
                waitingLink = nil
            }
        }
        let files = waitingFiles
        guard !files.isEmpty else { return }
        waitingFiles = []
        guard let context else {
            warn("Not shared: Telegram is not signed in")
            LoomAppUI.info("Sign in to Telegram first, then share the files again.", for: window)
            return
        }
        NotificationNavigation.uncoverChats()
        if !ShareFilesObject.present(files, in: context, window: window) { warn("Not shared: the share window can't be loaded") }
    }

    private func followAppearance(_ fixed: Bool?, _ scale: Signal<CGFloat, NoError>) {
        let application = Platform.current.application, changes = ValuePromise(true), systemIsDark = { fixed ?? (application.effectiveAppearance == .unknown ? nil : application.effectiveAppearance == .dark) }
        let observation = application.observeAppearance { changes.set(true) }
        subscriptions.add(ActionDisposable { observation.cancel() })
        subscriptions.add(followNightTheme(accountManager: shared.accountManager, appearanceChanges: changes.get(), systemIsDark: systemIsDark))
        subscriptions.add(AppTheme.follow(shared.accountManager, launch: .read(shared.accountManager, systemIsDark: systemIsDark()), scale: scale) { [window] in $0(window) })
        subscriptions.add(StartTheme.colorTitleBar(of: window))
        subscriptions.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self, navigation] in
            navigation.applyAppearance($0.presentation)
            self?.main?.appearance.applyTheme()
        }))
    }

    func start(first screen: String? = nil, peer: Int? = nil, sample: String? = nil, story: Int64? = nil) {
        storyToOpen = story.map { EnginePeer.Id($0) }
        let accounts = shared.openAccounts!
        presence = AccountPresence(accounts, isLocked: { [shared] in shared.lock.state.isLocked })
        subscriptions.add((accounts.states |> deliverOnMainQueue).start(next: { [window] _ in DatabaseUpgradeOverlay.existing(in: window)?.dismiss() }))
        subscriptions.add(accounts.signIns.start(next: { [weak self] request in
            self?.show(request)
            #if DEBUG || SAMPLE_ACCOUNT
            if let self, let sample, let account = request?.account { OfflineAccountSeed.run(sample, account: account, accounts: accounts, accountManager: shared.accountManager, folder: folder.url.path) }
            #endif
        }))
        subscriptions.add((accounts.states |> map { $0.primary } |> distinctUntilChanged(isEqual: { $0 === $1 }) |> mapToSignal { account in
            RestrictedAccountPage.isNeeded(for: account) |> map { (account, $0) }
        } |> deliverOnMainQueue).start(next: { [weak self] in self?.show($0, restricted: $1, first: screen, peer: peer) }))
        subscriptions.add((accounts.states |> deliverOnMainQueue).start(next: { [spotlights] in spotlights.show($0.accounts.map { $0.1 }, thumbnail: PlatformImage(theme.icons[.appUpdate])) }))
        Platform.current.searchIndex.onRequest = { [searchRequests, window] in
            Platform.current.application.activate(ignoringOtherApps: true)
            NotificationNavigation.uncoverChats()
            window.makeKeyAndOrderFront(nil)
            searchRequests.open($0)
        }
        memory = MemoryPressureMonitor(accounts: { [weak shared] in shared })
        renderingVisibility = RenderingVisibility()
        accounts.start()
        Queue.concurrentBackgroundQueue().async { [path = folder.url.path, warn] in
            if !recordProfileDataFormat(rootPath: path) { warn("The format of the data in \(path) can't be recorded") }
        }
        var lock = AppLock.Host(windows: { [weak self, chats] in chats.contexts + (self?.session.map { [$0] } ?? []) }, hideContent: { [weak self] in self?.hideContent($0) }, erase: folder.erase)
        lock.didChange = { [weak self] in
            self?.presence?.update()
            self?.spotlights.update()
            self?.shared.refreshTray()
            DispatchQueue.main.async { [weak self] in self?.openArrivals() }
        }
        shared.lock.start(lock)
        notifications = StartNotifications(shared, window: window)
    }

    private func hideContent(_ hidden: Bool) { main?.hide(hidden); restricted?.hide(hidden) }

    private func show(_ account: Account?, restricted isRestricted: Bool, first screen: String?, peer: Int?) {
        main?.saveChat(until: .now() + Self.savingTime)
        main?.close()
        (main, restricted) = (nil, nil)
        if let session {
            session.cleanup()
            Platform.current.application.dockBadgeLabel = nil
            shared.updateStatusBarImage(nil, isTemplate: true)
            LoomPopovers.closeAll(in: window)
            for modal in LoomModals.controllers(in: window) where modal !== signIn?.modal && !shared.lock.isLockScreen(modal) { modal.modal?.close() }
            LoomMenuPresenter.closeAll()
        }
        session = account.map { StartContext($0, shared: shared, window: window, environment: environment, restricted: isRestricted) }
        context = isRestricted ? nil : session
        restricted = isRestricted ? session.flatMap(RestrictedAccountPage.init) : nil
        main = context.map { MainWindow($0, window: window, first: shared.getLaunchActionOnce(for: $0.account.id)) }
        StartPlugins.activate(context, shared)
        hideContent(shared.lock.state.isPasscodeLocked)
        TelegramLoomApps.activate(context, passcode: shared.isPasscodeLocked) { [weak shared] in shared?.refreshTray() }
        if context != nil { AppHooks.prepareMenuIcons() }
        if session != nil { signInDissolve.accountShown() }
        if let peerId = storyToOpen, let context {
            storyToOpen = nil
            context.showStories(StoryInitialIndex(peerId: peerId, id: nil, messageId: nil))
        }
        HiddenChatsCoordinator.shared.leaveAll()
        if let context { HiddenChatsCoordinator.shared.reconcilePins(context: context) }
        navigation.view.isHidden = session != nil
        if main == nil { window.rootController = navigation }
        openArrivals()
        searchRequests.openWaiting()
        guard context != nil, let screen else { return }
        if open(screen, state: peer.map { ["peerId": .int($0)] } ?? [:]) {
            #if DEBUG || SAMPLE_ACCOUNT
            if screen == "chat.screen", let peer,
               ProcessInfo.processInfo.environment["TG_OFFLINE_SEED_STRESS_PEER"] == String(peer) {
                try? Data(String(peer).utf8).write(to: folder.url.appendingPathComponent("stress-peer"), options: .atomic)
            }
            #endif
            return
        }
        unopened = screen
        warn("\(screen) can't be opened")
        window.close()
    }

    private func show(_ request: OpenAccounts.SignInRequest?) {
        if request == nil, signIn != nil { signInDissolve.begin(in: window, showsAccount: session != nil) }
        signIn?.modal.close(animationType: .common)
        signIn = request.flatMap { SignIn($0, accounts: shared.openAccounts, window: window, frame: window.root.bounds, switchToAccount: { [shared] in shared.switchToAccount(id: $0, action: nil) }) }
        if let signIn { LoomScreens.present(signIn.modal, for: window, style: .sheet.animated(false), replacesSameClass: true, ordersFront: true) }
        openArrivals()
    }

    private var openWindows: ArraySlice<(HandlerWindow, LoomNavigationHost)> {
        [(window, pages)] + chats.contexts.map { ($0.window, $0.bindings.rootNavigation()) }
    }

    private var waitingQuit: (() -> Void)?
    private func leave(_ windows: ArraySlice<(HandlerWindow, LoomNavigationHost)>, then quit: @escaping () -> Void) {
        if shared.lock.state.isLocked {
            if MediaExport.hasUnfinishedSaves || windows.contains(where: { window, pages in pages.asksWhenReplaced || LoomModals.controllers(in: window).contains { $0.holdsInput && !shared.lock.isLockScreen($0) } }) { waitingQuit = quit }
            else { quit() }
            return
        }
        let window = windows.first?.0 ?? window, next = { [weak self] in
            guard let self, !windows.isEmpty else {
                let finish = {
                    AppQuit.isAgreed = self?.shared.lock.state.isLocked == false
                    quit()
                }
                if let self, MediaExport.asksBeforeLosingSaves(in: self.window, then: finish) { return self.window.makeKeyAndOrderFront(nil) }
                return finish()
            }
            leave(windows.dropFirst(), then: quit)
        }
        guard windows.first?.1.asksBeforeClosing(window, then: next) ?? shared.asksBeforeStoppingExport(in: window, then: next) else { return next() }
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
    }

    private func saveBeforeExit() {
        isSaved = true
        let deadline = DispatchTime.now() + Self.savingTime
        let finishUnsent = UnsentRecording.keepAll()
        main?.saveChat(until: deadline)
        chats.contexts.forEach { ChatController<StartContext>.binding($0.bindings.rootNavigation().controller)?.saveBeforeLeaving(until: deadline) }
        ChatUnfinishedEdits.store()
        PendingChatRemovals.commitAll()
        TelegramEngine.waitForPendingWrites(until: deadline)
        finishUnsent(deadline)
    }

    func finish() {
        if !isSaved { saveBeforeExit() }
        notifications = nil
        TelegramLoomPlugins.shutdown()
        settings.synchronize()
        TelegramEngine.purgePlaintextMediaCopies()
    }

    deinit { subscriptions.dispose() }

    private func show(_ page: LoomScreenHost) {
        guard main == nil, navigation.controller === navigation.defaultEmpty else { return LoomScreens.open(page, in: pages, animated: false) }
        navigation.empty = page
    }

    func open(_ id: String, state: [String: Value] = [:]) -> Bool { show(id, state: state) != nil }

    func show(_ id: String, state: [String: Value], native: [String: Any] = [:]) -> LoomPresentable? {
        guard session == nil || context != nil, LoomScreenRegistry.entry(id) != nil, let screen = LoomScreens.controller(id, environment: environment, account: context, state: state, native: native) else { return nil }
        return LoomScreens.present(screen, presentation: .automatic, push: show, show: { LoomScreens.present($0, for: window) })
    }

    #if DEBUG
    var currentPage: LoomScreenHost? { pages.controller as? LoomScreenHost }

    func openEveryPage(of list: String) { everyPage = StartPages(list, start: self) }

    func close() {
        LoomPopovers.closeAll(in: window)
        LoomMenuPresenter.closeAll()
        for modal in LoomModals.controllers(in: window) where !shared.lock.isLockScreen(modal) { modal.modal?.close(animationType: .none) }
        pages.close(animated: false)
    }
    #endif
}
