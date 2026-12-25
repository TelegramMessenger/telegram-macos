import AppWiring
import AuthUI
import ChatListUI
import FeatureScreensUI
import Foundation
import InputDataUI
import LocalAnimations
import LoomCore
import LoomSignalBridge
import LoomUI
import LottiePlayer
import PlatformServices
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMedia
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils
import ThemeSettings
import WindowChrome

final class StartApp {
    private static let savingTime: TimeInterval = 2
    let window: PortableWindow
    private(set) var unopened: String?
    private var waitingLink: String?
    private let folder: StartFolder
    private let warn: (String) -> Void
    private let language: AppLanguage
    let shared: StartShared
    private let navigation: LoomNavigationHost
    private let libraries: StartLibraries
    private let settings = UserDefaults.settings
    private let subscriptions = DisposableSet()
    private var memory: MemoryPressureMonitor?
    private var presence: AccountPresence?
    private var signIn: SignIn?
    private var isSaved = false
    private(set) var context: StartContext?
    private(set) var main: MainWindow?
    private var pages: LoomNavigationHost { main?.pages ?? navigation }
    private lazy var environment = LoomUIEnvironment(themeKey: { ObjectIdentifier(theme) }, retheme: { $0.theme = AppTheme.loomTheme(theme) }) { [libraries] in libraries.context() }

    init(_ folder: StartFolder, encryption: ValueBoxEncryptionParameters, window: PortableWindow, scale: Signal<CGFloat, NoError>, isDark: Bool?, usesTestServers: Bool, language: AppLanguage, warn: @escaping (String) -> Void) {
        (self.folder, self.window, self.language, self.warn) = (folder, window, language, warn)
        shared = StartAccounts.open(folder, encryption: encryption, usesTestServers: usesTestServers)
        PasscodeCredentialHooks.install(.database(rootPath: { folder.url.path }, encryption: { folder.key }))
        StartTheme.install { [shared] in shared.baseSettings.liteMode }
        LottieRemoteHooks.install(log: warn)
        LoomScreenController.defaultLayers = .init(claims: LocalAnimationLayers.claims, make: { element, _ in LocalAnimationLayers.make(element) })
        navigation = LoomNavigationHost(LoomScreenHost(frame: .zero), window)
        navigation.defaultEmpty.barTitle = ""
        libraries = StartLibraries(shared, window: window)
        WindowChrome.install()
        LoomScreenConfiguration.missingLibrary = { [unowned self] in
            warn($0)
            if main != nil || context == nil { libraries.unavailable() }
        }
        LoomScreenConfiguration.missingScreen = LoomScreenConfiguration.missingLibrary
        NavigationBarStyle.makeContext = { [unowned self] in environment.refreshTheme() }
        LoomModals.makeContext = NavigationBarStyle.makeContext
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [window] in window }, loomEnvironment: { [unowned self] _ in environment }, globalLinkExecutor: { globalLinkExecutor }))
        TelegramPeerAvatars.install()
        installChatListActions()
        var openings = AppLinks(window: { [window] in window })
        openings.accounts = { [weak self] in self?.context.map { [$0] } ?? [] }
        openings.loginCode = { [weak self] in self?.signIn?.applyExternalLoginCode($0) }
        installLinks(openings)
        StartChat.install()
        installCalls(shared: { [shared] in shared }, accountContext: { id in StartContext.current.flatMap { $0.account.id == id ? $0 : nil } }, activeWindow: { [window] in window })
        HiddenChatsCoordinator.shared.install(rootPath: folder.url.path, accountManager: shared.accountManager, isPasscodeLocked: shared.isPasscodeLocked, context: { [weak self] in self?.context },
                                              showEmptyPage: { [weak self] in self?.main?.showEmptyPage(isPrivate: $0) })
        TelegramUtilsHooks.install(TelegramUtilsHooks(isLite: { [shared] in shared.isLite($0) }, topicFile: ForumUI.makeIconFile, topicImage: makeTopicIcon, generalTopicImage: makeGeneralTopicIcon))
        KeyboardShortcutsCatalog.install()
        window.rootController = navigation
        navigation.loadViewIfNeeded(window.root.bounds)
        navigation.viewWillAppear(false)
        window.root.addSubview(navigation.view)
        window.makeKeyAndOrderFront(nil)
        navigation.viewDidAppear(false)
        let termination = NotificationCenter.default.observe([Platform.current.application.notification(.willTerminate)]) { [weak self] in self?.saveBeforeExit() }
        subscriptions.add(ActionDisposable { termination.cancel() })
        shared.observeSettings()
        subscriptions.add(language.follow(shared.accountManager))
        followAppearance(isDark, scale)
        folder.openLink = { [weak self] in self?.open(link: $0) }
    }

    private func open(link: String) {
        guard TelegramStart.isLink(link) else { return }
        window.makeKeyAndOrderFront(nil)
        guard !shared.lock.deferUntilUnlock({ [weak self] in self?.open(link: link) }) else { return }
        if let context { return AppLinks.open(link, in: context) }
        waitingLink = signIn != nil && AppLinks.openSignedOut(link, accountManager: shared.accountManager) ? nil : link
    }

    private func openWaitingLink() {
        guard let link = waitingLink else { return }
        waitingLink = nil
        open(link: link)
    }

    private func followAppearance(_ fixed: Bool?, _ scale: Signal<CGFloat, NoError>) {
        let application = Platform.current.application, changes = ValuePromise(true)
        let observation = application.observeAppearance { changes.set(true) }
        subscriptions.add(ActionDisposable { observation.cancel() })
        subscriptions.add(followNightTheme(accountManager: shared.accountManager, appearanceChanges: changes.get(), systemIsDark: { fixed ?? (application.effectiveAppearance == .dark) }))
        let themes = resolvedThemeInputs(settings: themeSettingsView(accountManager: shared.accountManager), backingScale: scale, systemColors: systemThemeColorsSignal())
        subscriptions.add(themes.start(next: { telegramUpdateTheme(updateTheme(with: $0, resolvedSystemPalette: $0.palette, scaleFactor: $1), animated: false) }))
        subscriptions.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self, navigation, window] in
            window.root.backgroundColor = $0.presentation.colors.background.cgColor
            navigation.applyAppearance($0.presentation)
            self?.main?.appearance.applyTheme()
        }))
    }

    func start(first screen: String? = nil, state: [String: Value] = [:], sample: String? = nil) {
        let accounts = shared.openAccounts!
        presence = AccountPresence(accounts, isLocked: { [shared] in shared.lock.state.isLocked })
        subscriptions.add(accounts.signIns.start(next: { [weak self] request in
            self?.show(request)
            #if DEBUG || SAMPLE_ACCOUNT
            if let self, let sample, let account = request?.account { OfflineAccountSeed.run(sample, account: account, accounts: accounts, accountManager: shared.accountManager, folder: folder.url.path) }
            #endif
        }))
        subscriptions.add((accounts.states |> map { $0.primary } |> distinctUntilChanged(isEqual: { $0 === $1 }) |> deliverOnMainQueue).start(next: { [weak self] in self?.show($0, first: screen, state: state) }))
        memory = MemoryPressureMonitor(accounts: { [weak shared] in shared })
        accounts.start()
        var lock = AppLock.Host(windows: { [shared] in shared.openWindows }, hideContent: { [weak self] in self?.main?.hide($0) }, erase: folder.erase)
        lock.relaunches = folder.relaunches
        lock.didChange = { [weak self] in
            self?.presence?.update()
            self?.shared.refreshTray()
        }
        shared.lock.start(lock)
    }

    private func show(_ account: Account?, first screen: String?, state: [String: Value]) {
        main?.saveChat(until: .now() + Self.savingTime)
        main?.close()
        main = nil
        if let context {
            context.cleanup()
            LoomPopovers.closeAll(in: window)
            for modal in LoomModals.controllers(in: window) where modal !== signIn?.modal && !shared.lock.isLockScreen(modal) { modal.modal?.close() }
            LoomMenuPresenter.closeAll()
        }
        context = account.map { StartContext($0, shared: shared, window: window, environment: environment) }
        main = context.map { MainWindow($0, window: window, first: shared.getLaunchActionOnce(for: $0.account.id)) }
        main?.hide(shared.lock.state.isPasscodeLocked)
        HiddenChatsCoordinator.shared.leaveAll()
        if let context { HiddenChatsCoordinator.shared.reconcilePins(context: context) }
        navigation.view.isHidden = main != nil
        if main == nil { window.rootController = navigation }
        openWaitingLink()
        guard context != nil, let screen, !open(screen, state: state) else { return }
        unopened = screen
        warn("\(screen) can't be opened")
        window.close()
    }

    private func show(_ request: OpenAccounts.SignInRequest?) {
        signIn?.modal.close(animationType: .common)
        signIn = request.flatMap { SignIn($0, accounts: shared.openAccounts, window: window, frame: window.root.bounds, switchToAccount: { [shared] in shared.switchToAccount(id: $0, action: nil) }) }
        if let signIn { LoomScreens.present(signIn.modal, for: window, style: .sheet.animated(false), replacesSameClass: true, ordersFront: true) }
        openWaitingLink()
    }

    private func saveBeforeExit() {
        isSaved = true
        let deadline = DispatchTime.now() + Self.savingTime, written = DispatchGroup()
        main?.saveChat(until: deadline)
        for queue in [Postbox.sharedQueue, AccountManager<TelegramAccountManagerTypes>.sharedQueue] {
            written.enter()
            queue.async { queue.justDispatch { written.leave() } }
        }
        _ = written.wait(timeout: deadline)
    }

    func finish() {
        if !isSaved { saveBeforeExit() }
        settings.synchronize()
        MediaBoxPlaintextLeaseStore.shared.purgeAll()
    }

    deinit { subscriptions.dispose() }

    private func show(_ page: LoomScreenHost) {
        guard main == nil, navigation.controller === navigation.defaultEmpty else { return LoomScreens.open(page, in: pages, animated: false) }
        navigation.empty = page
    }

    func open(_ id: String, state: [String: Value] = [:]) -> Bool {
        guard LoomScreenRegistry.entry(id) != nil, let screen = LoomScreens.controller(id, environment: environment, account: context, state: state) else { return false }
        return LoomScreens.present(screen, presentation: .automatic, push: show, show: { LoomScreens.present($0, for: window) }) != nil
    }
}
