import AppWiring
import AuthUI
import Foundation
import FoundationUtils
import InputDataUI
import Localization
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramTheme
import ThemeSettings
import WindowChrome

public final class TelegramStart {
    public struct LinksHandedOver: Error {}

    public static let size = CGSize(width: 900, height: 640)
    private static let home = "settings.general"

    public let window: PortableWindow
    public private(set) var unopened: String?
    private let openLinks: ([String]) -> Void = { _ in }
    private let folder: URL
    private let warn: (String) -> Void
    private let shared: StartShared
    private let navigation: LoomNavigationHost
    private let libraries: StartLibraries
    private let settings = StartSettings()
    private let screenScale = StartScale(frame: .zero)
    private let subscriptions = DisposableSet()
    private var presence: AccountPresence?
    private var signIn: SignIn?
    private var context: StartContext?
    private lazy var environment = LoomUIEnvironment(themeKey: { ObjectIdentifier(theme) }, retheme: { $0.theme = AppTheme.loomTheme(theme) }) { [libraries] in libraries.context() }

    public static func takeLinks(from arguments: inout [String]) -> [String] {
        guard let first = arguments.first, first.lowercased().hasPrefix("tg:") else { return [] }
        return [arguments.removeFirst()]
    }

    public init(folder: URL, size: CGSize, isDark: Bool? = nil, usesTestServers: Bool = true, links: [String] = [], warn: @escaping (String) -> Void) throws {
        self.folder = folder
        self.warn = warn
        DateUtils.setDateLocalizationFunc { _NSLocalizedString($0) }
        shared = try StartAccounts.open(in: folder, usesTestServers: usesTestServers, links: links, openLinks: openLinks, warn: warn)
        System.updateScaleFactor(Platform.current.screens.main?.backingScaleFactor ?? System.backingScale)
        StartTheme.install { [shared] in shared.baseSettings.liteMode }
        window = PortableWindow(size: size)
        window.backingScaleFactor = System.backingScale
        window.root.addSubview(screenScale)
        navigation = LoomNavigationHost(LoomScreenHost(frame: .zero), window)
        navigation.defaultEmpty.barTitle = ""
        libraries = StartLibraries(shared.accountManager, window: window)
        WindowChrome.install()
        LoomScreenConfiguration.missingLibrary = { [libraries] in
            warn($0)
            libraries.unavailable()
        }
        LoomScreenConfiguration.missingScreen = LoomScreenConfiguration.missingLibrary
        NavigationBarStyle.makeContext = { [unowned self] in environment.refreshTheme() }
        LoomModals.makeContext = NavigationBarStyle.makeContext
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [window] in window }, loomEnvironment: { [unowned self] _ in environment }))
        window.rootController = navigation
        navigation.loadViewIfNeeded(window.root.bounds)
        navigation.viewWillAppear(false)
        window.root.addSubview(navigation.view)
        window.makeKeyAndOrderFront(nil)
        navigation.viewDidAppear(false)
        shared.observeSettings()
        followAppearance(isDark)
        if !links.isEmpty { openLinks(links) }
    }

    private func followAppearance(_ fixed: Bool?) {
        let application = Platform.current.application, changes = ValuePromise(true)
        let observation = application.observeAppearance { changes.set(true) }
        subscriptions.add(ActionDisposable { observation.cancel() })
        subscriptions.add(followNightTheme(accountManager: shared.accountManager, appearanceChanges: changes.get(), systemIsDark: { fixed ?? (application.effectiveAppearance == .dark) }))
        let themes = resolvedThemeInputs(settings: themeSettingsView(accountManager: shared.accountManager), backingScale: screenScale.scale, systemColors: systemThemeColorsSignal())
        subscriptions.add(themes.start(next: { telegramUpdateTheme(updateTheme(with: $0, resolvedSystemPalette: $0.palette, scaleFactor: $1), animated: false) }))
        subscriptions.add((appearanceSignal |> deliverOnMainQueue).start(next: { [navigation, window] in window.root.backgroundColor = $0.presentation.colors.background.cgColor; navigation.applyAppearance($0.presentation) }))
    }

    public func start(first screen: String = "settings.general", sample: String? = nil) {
        let accounts = shared.openAccounts!
        presence = AccountPresence(accounts)
        subscriptions.add(accounts.signIns.start(next: { [weak self] request in
            self?.show(request)
            #if DEBUG
            if let self, let sample, let account = request?.account { OfflineAccountSeed.run(sample, account: account, accountManager: shared.accountManager, folder: folder.path) }
            #endif
        }))
        subscriptions.add((accounts.states |> map { $0.primary } |> distinctUntilChanged(isEqual: { $0 === $1 }) |> deliverOnMainQueue).start(next: { [weak self] in self?.show($0, first: screen) }))
        accounts.start()
    }

    private func show(_ account: Account?, first screen: String) {
        if let context {
            context.cleanup()
            LoomPopovers.closeAll(in: window)
            for modal in LoomModals.controllers(in: window) where modal !== signIn?.modal { modal.modal?.close() }
            LoomMenuPresenter.closeAll()
        }
        context = account.map { StartContext($0, shared: shared, window: window, environment: environment) }
        context?.bindings = AccountContextBindings(rootNavigation: { [navigation] in navigation }, mainController: { [navigation] in navigation }, globalSearch: { _, _, _ in }, switchSplitLayout: { _ in }, needFullsize: {})
        navigation.gotoEmpty(false)
        navigation.empty = navigation.defaultEmpty
        guard context != nil else { return }
        guard open(screen) else {
            unopened = screen
            warn("\(screen) can't be opened")
            return window.close()
        }
        if screen != Self.home, navigation.controller === navigation.defaultEmpty { _ = open(Self.home) }
    }

    private func show(_ request: OpenAccounts.SignInRequest?) {
        signIn?.modal.close(animationType: .common)
        signIn = request.flatMap { SignIn($0, accounts: shared.openAccounts, window: window, frame: window.root.bounds, switchToAccount: { [shared] in shared.switchToAccount(id: $0, action: nil) }) }
        if let signIn { LoomScreens.present(signIn.modal, for: window, style: .sheet.animated(false), replacesSameClass: true, ordersFront: true) }
    }

    public func finish() {
        settings.save()
        MediaBoxPlaintextLeaseStore.shared.purgeAll()
    }

    deinit { subscriptions.dispose() }

    private func show(_ page: LoomScreenHost) {
        guard navigation.controller === navigation.defaultEmpty else { return LoomScreens.open(page, in: navigation, animated: false) }
        navigation.empty = page
    }

    public func open(_ id: String) -> Bool {
        guard LoomScreenRegistry.entry(id) != nil, let screen = LoomScreens.controller(id, environment: environment, account: context) else { return false }
        return LoomScreens.present(screen, presentation: .automatic, push: show, show: { LoomScreens.present($0, for: window) }) != nil
    }
}
