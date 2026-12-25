import AppWiring
import BuildConfig
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramHelpers
import TelegramMediaImages
import TelegramScreenBackend
import TelegramUtils

final class StartShared: SharedAccountCore, SharedAccountContextProtocol {
    let appEncryptionValue: AppEncryptionParameters
    let hasActiveCall = false
    private let lock: PlatformFileLock
    private let listener: AnyObject?
    let systemProxy: SystemProxyFollower
    private let deviceName = MetaDisposable()
    var callStatusBarMenuItems: (() -> [ContextMenuItem])? { didSet { Queue.mainQueue().async { [weak self] in self?.tray.refresh() } } }
    private lazy var tray = StartTray(self)

    init(accountManager: AccountManager<TelegramAccountManagerTypes>, key: AppEncryptionParameters, lock: PlatformFileLock, listener: AnyObject?, systemProxy: SystemProxyFollower) {
        (appEncryptionValue, self.lock, self.listener, self.systemProxy) = (key, lock, listener, systemProxy)
        super.init(accountManager: accountManager)
    }

    deinit { deviceName.dispose() }

    func followDeviceName() { deviceName.set(followDeviceModel(activeAccounts) { $0.withUpdatedDeviceModelName($1) }) }

    func endCurrentCall() -> Signal<Bool, NoError> { .single(true) }
    func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(true) }
    func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) { tray.refreshTooltip() }
    override func baseSettingsChanged() {
        applyEffects()
        tray.show(baseSettings.statusBar)
    }
    override func batteryChanged() { applyEffects() }

    private func applyEffects() { LoomSkinHost.applyWindowEffects(allowGlass: !isLite(.liquidGlass), allowBlur: !isLite(.blur)) }
}

final class StartContext: AppContext<StartShared>, AppAccountContext, LoomBackendContext {
    let loomUI: LoomUIEnvironment
    private(set) lazy var loomImages: LoomImageSource? = LoomMessageImages.pipeline(account: account, emoji: { [weak self] in self?.inlinePacksContext.load(fileId: $0) ?? .single(nil) })
    var loomMedia: LoomNativeControlFactory? { { [weak self] element, _ in self?.premiumScene(element) } }
    let debug = false
    private(set) lazy var loomAppData: LoomAppDataAccountBackend = {
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in true }
        var hooks = LoomAppDataAccountHooks(context: self, visibility: .single(visibility))
        hooks.connect(self)
        return LoomAppDataAccountBackend(engine: engine, hooks: hooks)
    }()

    init(_ account: Account, shared: StartShared, window: PlatformWindow, environment: LoomUIEnvironment) {
        loomUI = environment
        super.init(engine: TelegramEngine(account: account), sharedContext: shared, window: window)
        observePremiumProducts(.single([]))
        subscriptions.add(followServer(showTerms: { [weak self] in if let self { LoomScreens.present("auth.terms", context: self) } }, showNotice: { LoomAppUI.notice($0, logOut: $1, for: window) }))
    }
}
