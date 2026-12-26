import AppWiring
import BuildConfig
import CallsUI
import InputDataUI
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMediaImages

final class StartShared: AppShared, SharedAccountContextProtocol {
    let folder: StartFolder
    var appEncryptionValue: AppEncryptionParameters { folder.key }
    var showUpgrade: (Float, Bool) -> Void = { _, _ in }
    let systemProxy: SystemProxyFollower?
    var accountReady: () -> Void = {}
    private let deviceName = MetaDisposable(), passcode = MetaDisposable()
    private(set) var newKey: DatabaseKeyRotationFinisher?
    var callStatusBarMenuItems: (() -> [ContextMenuItem])? { didSet { Queue.mainQueue().async { [weak self] in self?.refreshTray() } } }
    private(set) lazy var tray = StartTray(self)

    init(accountManager: AccountManager<TelegramAccountManagerTypes>, folder: StartFolder, systemProxy: SystemProxyFollower) {
        (self.folder, self.systemProxy) = (folder, systemProxy)
        super.init(accountManager: accountManager)
    }

    deinit {
        deviceName.dispose()
        passcode.dispose()
        newKey?.stop()
    }

    func finishNewKey(_ encryption: ValueBoxEncryptionParameters) {
        guard encryption.previous != nil, newKey == nil else { return }
        let isLocked = Atomic(value: true)
        newKey = DatabaseKeyRotationFinisher(rootPath: folder.url.path, encryptionParameters: encryption, accountsMetadata: true, environment: .init(isLocked: { isLocked.with { $0 } }, assistantComplete: { true }, finishRotation: { [folder] in folder.key.finishRotation() }, log: { Logger.shared.log("DatabaseKey", $0) }), finished: { [weak self] in
            DispatchQueue.main.async {
                self?.newKey?.stop()
                self?.passcode.set(nil)
            }
        })
        passcode.set(isPasscodeLocked.start(next: { [weak self] in
            _ = isLocked.swap($0)
            if !$0 { self?.newKey?.check() }
        }))
    }

    func refreshTray() { tray.platform.refresh() }

    func followDeviceName() { deviceName.set(followDeviceModel(activeAccounts) { $0.withUpdatedDeviceModelName($1) }) }

    override var openWindows: [any AppAccountContext] { StartContext.current.map { [$0] } ?? [] }
    func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) { tray.update(image, isTemplate: isTemplate) }
    override func baseSettingsChanged() {
        super.baseSettingsChanged()
        tray.platform.show(baseSettings.statusBar)
    }
}

extension StartShared: PhoneCallScreenHost {}

final class StartContext: AppContext<StartShared>, AppAccountContext, LoomBackendContext {
    private(set) static weak var current: StartContext?
    static func current(for id: AccountRecordId) -> StartContext? { current.flatMap { $0.account.id == id ? $0 : nil } }
    static func panes(in window: PlatformWindow?) -> MainPanes<StartContext>? { current.flatMap { $0.hostWindow === window ? $0.panes : nil } }
    let loomUI: LoomUIEnvironment
    private(set) lazy var loomImages = pageImages()
    let debug = false
    weak var panes: MainPanes<StartContext>?
    private(set) lazy var loomAppData: LoomAppDataAccountBackend = {
        var hooks = LoomAppDataAccountHooks(context: self, visibility: LoomAppDataAccountHooks.visibility(account))
        hooks.connect(self)
        return LoomAppDataAccountBackend(engine: engine, hooks: hooks)
    }()

    init(_ account: Account, shared: StartShared, window: PlatformWindow, environment: LoomUIEnvironment, isExternal: Bool = false, restricted: Bool = false, initialData: AccountContextInitialData? = nil) {
        loomUI = environment
        super.init(engine: TelegramEngine(account: account), sharedContext: shared, window: window, isExternal: isExternal, initialData: initialData)
        observePremiumProducts(.single([]))
        guard !isExternal else { return }
        Self.current = restricted ? nil : self
        follow(in: window, restricted: restricted)
        guard !restricted else { return }
        subscriptions.add(showLimitedAccountNotices(self))
    }

    override func deferredStartup() {
        super.deferredStartup()
        sharedContext.accountReady()
    }
}
