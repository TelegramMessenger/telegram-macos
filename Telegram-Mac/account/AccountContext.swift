import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import ColorPalette
import Colors; import FoundationUtils; import LoomUI; import PlatformServices
import ThemeSettings
#if !SHARE
import AppWiring
import FeatureScreensUI
import InputDataUI
import TelegramMedia
import TelegramContext
import TelegramTheme
import InlineStickerLayer
import ChatHistoryModel
import TelegramCallsCore
import ChatHeaderPanels
import ChatMessageContent
import ChatModeTypes
import TelegramUtils
import WalletContext
import WalletUI
import HTMLBubbles
import LoomStore
import TelegramCoreBackend
#else
import TelegramContextShare
#endif
#if !SHARE
import DataUsageUI
import ChatListUI
#endif

final class AccountContext: AccountContextBase {
    #if !SHARE
    private let skinTitlebar: SkinWindowTitlebar?
    private let walletContextStorage: Any?
    private let walletAvailabilityRefresh = MetaDisposable()
    private var isRefreshingWalletAvailability = false
    @available(macOS 10.15, *)
    var walletContext: WalletContext? {
        return walletContextStorage as? WalletContext
    }
    @available(macOS 10.15, *)
    func withWalletAvailability(_ completion: @escaping (Bool) -> Void) {
        guard !self.isRefreshingWalletAvailability else {
            return
        }
        if self.appConfiguration.isWalletAvailable {
            completion(true)
            return
        }
        self.isRefreshingWalletAvailability = true
        let refresh = self.engine.accountData.refreshedAppConfiguration()
        |> map(Optional.init)
        |> timeout(5.0, queue: .mainQueue(), alternate: .single(nil))
        |> deliverOnMainQueue
        self.walletAvailabilityRefresh.set(refresh.start(next: { [weak self] configuration in
            guard let self else { return }
            self.isRefreshingWalletAvailability = false
            completion((configuration ?? self.appConfiguration).isWalletAvailable)
        }))
    }

    lazy var loomStore: LoomStore = LoomStorePostbox.makeStore(postbox: self.account.postbox)
    lazy var loomAppData: LoomAppDataAccountBackend = self.makeLoomAppData()
    let dockControl: DockControl
    #endif

    private let actualizeCloudTheme = MetaDisposable()
    private let applyThemeDisposable = MetaDisposable()

    static func applicationIsVisible() -> Signal<Bool, NoError> {
        return Signal { subscriber in
            let center = NotificationCenter.default
            let update: () -> Void = {
                let visible = !Platform.current.application.isHidden && Platform.current.application.openWindows.contains {
                    let state = Platform.current.application.windowState($0)
                    return state.isOrderedIn && !state.isMinimized
                }
                subscriber.putNext(visible)
            }
            let events: [PlatformApplicationEvent] = [.didHide, .didUnhide, .didBecomeActive, .windowDidMiniaturize, .windowDidDeminiaturize]
            let tokens = events.map { event in
                center.addObserver(forName: Platform.current.application.notification(event), object: nil, queue: .main) { _ in update() }
            }
            Queue.mainQueue().async(update)
            return ActionDisposable {
                for token in tokens {
                    center.removeObserver(token)
                }
            }
        } |> distinctUntilChanged
    }

    init(sharedContext: SharedAccountContext, window: PlatformWindow, account: Account, isSupport: Bool = false, isExternal: Bool = false, initialData: AccountContextInitialData? = nil) {
        let engine = TelegramEngine(account: account)
        var walletAvailability: ValuePromise<Bool>?
        #if !SHARE
        self.skinTitlebar = isExternal ? nil : SkinWindowTitlebar(window: window, unreadCount: accountBadgeCount(account, sharedContext: sharedContext))
        self.dockControl = DockControl(engine, accountManager: sharedContext.accountManager)

        if #available(macOS 10.15, *), !isSupport && !isExternal {
            let accountIsCurrent = sharedContext.activeAccounts
            |> map { primary, _, _ in
                return primary?.id == account.id
            }
            |> distinctUntilChanged
            let availability = ValuePromise<Bool>(ignoreRepeated: true)
            walletAvailability = availability
            let networkAvailable = combineLatest(account.networkState, availability.get())
            |> map { state, walletAvailable -> Bool in
                guard walletAvailable else {
                    return false
                }
                if case .waitingForNetwork = state {
                    return false
                } else {
                    return true
                }
            }
            |> distinctUntilChanged
            let environment = account.testingEnvironment ? "test" : "production"
            self.walletContextStorage = WalletContext(
                engine: engine,
                storageNamespace: "telegram.\(environment).\(UInt64(bitPattern: account.peerId.toInt64()))",
                applicationInForeground: AccountContext.applicationIsVisible(),
                accountIsCurrent: accountIsCurrent,
                networkAvailable: networkAvailable,
                applicationIsPasscodeLocked: sharedContext.isPasscodeLocked,
                log: { message in
                    Logger.shared.log("WalletContext", message)
                    #if DEBUG
                    print("[Wallet] \(message)")
                    #endif
                }
            )
        } else {
            self.walletContextStorage = nil
        }
        #else
        repliesPeerId = account.testingEnvironment ? test_repliesPeerId : prod_repliesPeerId
        #endif

        super.init(engine: engine, sharedContext: sharedContext, window: window, isSupport: isSupport, isExternal: isExternal, initialData: initialData, walletAvailability: walletAvailability, configurationChanged: { configuration in
            #if !SHARE
            let flag = configuration.data?["macos_accessibility_disabled"]
            let disabled = (flag as? Bool) ?? ((flag as? Double).map { $0 != 0 } ?? false)
            DispatchQueue.main.async {
                if FastSettings.accessibilityServerDisabled != disabled {
                    FastSettings.accessibilityServerDisabled = disabled
                }
                Platform.accessibilityTreeEnabled = FastSettings.accessibilityTreeEffective
            }
            #endif
        })

        #if !SHARE
        if #available(macOS 10.15, *), let walletContext = self.walletContext {
            walletContext.setAuthorizationPresenter { [weak self] request in
                return try await requestWalletPasscodeAuthorization(context: self, request: request)
            }
        }

        #if APP_STORE
        observePremiumProducts(inAppPurchaseManager.availableProducts)
        #else
        observePremiumProducts(.single([]))
        #endif
        #endif

        let passthrough: Atomic<Bool> = Atomic(value: false)
        let cloudSignal = appearanceSignal |> distinctUntilChanged(isEqual: { lhs, rhs -> Bool in
            return lhs.presentation.cloudTheme == rhs.presentation.cloudTheme
        }) |> take(until: { _ in
            return .init(passthrough: passthrough.swap(true), complete: false)
        })
        |> deliverOnMainQueue
        subscriptions.add(cloudSignal.start(next: { [weak self] value in
            self?.updateTheme(value.presentation.cloudTheme, palette: value.presentation.colors)
        }))

        #if !SHARE
        #endif
    }

    #if !SHARE
    override func deferredStartup() {
        super.deferredStartup()
        subscriptions.add(requestApplicationIcons(engine: engine).start())
        loomUpdatesAccountReady()
        subscriptions.add(HTMLWidgetStorage.shared.pruneDeletedMessages(postbox: account.postbox, basePath: account.basePath))
    }
    #endif

    func focus() {
        #if !SHARE
        window.makeKeyAndOrderFront(nil)
        #endif
    }
    
    private func updateTheme(_ cloudTheme: TelegramTheme?, palette: ColorPalette) {
        if let cloudTheme {
            _ = applyTheme(accountManager: self.sharedContext.accountManager, account: self.account, theme: cloudTheme).start()
            let signal = actualizedTheme(account: self.account, accountManager: self.sharedContext.accountManager, theme: cloudTheme) |> deliverOnMainQueue
            self.actualizeCloudTheme.set(signal.start(next: { [weak self] cloudTheme in
                if let `self` = self {
                    self.applyThemeDisposable.set(downloadAndApplyCloudTheme(context: self, theme: cloudTheme, install: theme.cloudTheme?.id != cloudTheme.id).start())
                }
            }))
        } else {
            actualizeCloudTheme.set(applyTheme(accountManager: self.sharedContext.accountManager, account: self.account, theme: nil).start())
            applyThemeDisposable.set(updateThemeInteractivetly(accountManager: self.sharedContext.accountManager, f: {
                return $0.withUpdatedPalette(palette).withUpdatedCloudTheme(nil)
            }).start())
        }
    }
    
    var debug: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    deinit { cleanupMac() }

    override func cleanup() {
        cleanupMac()
        super.cleanup()
    }

    private func cleanupMac() {
        actualizeCloudTheme.dispose()
        applyThemeDisposable.dispose()
        #if !SHARE
        walletAvailabilityRefresh.dispose()
        skinTitlebar?.cleanup()
        dockControl.clear()
        #endif
    }
}

func downloadAndApplyCloudTheme(context: AccountContext, theme cloudTheme: TelegramTheme, palette: ColorPalette? = nil, install: Bool = false) -> Signal<Never, Void> {
    #if !SHARE
    return AppTheme.downloadAndApplyCloudTheme(context: context, theme: cloudTheme, palette: palette, install: install)
    #else
    guard let file = cloudTheme.file else { return .complete() }
    return Signal { subscriber in
        let mediaBox = context.account.postbox.mediaBox
        let disposables = DisposableSet()
        disposables.add(fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .file, reference: .standalone(resource: file.resource)).start())
        disposables.add((mediaBox.resourceData(file.resource) |> filter { $0.complete } |> take(1)).start(next: { data in
            guard let palette = data.read().flatMap({ String(data: $0, encoding: .utf8) }).flatMap({ importPalette(contents: $0) }) else { return }
            _ = updateThemeInteractivetly(accountManager: context.sharedContext.accountManager, f: { settings in
                var settings = settings.withUpdatedPalette(palette).withUpdatedCloudTheme(cloudTheme)
                let updated = (palette.isDark ? settings.defaultDark : settings.defaultDay).updateCloud { current in
                    DefaultCloudTheme(cloud: cloudTheme, palette: palette, wallpaper: current?.wallpaper ?? AssociatedWallpaper(cloud: nil, wallpaper: palette.wallpaper.wallpaper))
                }
                return palette.isDark ? settings.withUpdatedDefaultDark(updated) : settings.withUpdatedDefaultDay(updated)
            }).start()
            subscriber.putCompletion()
        }))
        return disposables
    }
    |> runOn(.mainQueue())
    |> deliverOnMainQueue
    #endif
}
