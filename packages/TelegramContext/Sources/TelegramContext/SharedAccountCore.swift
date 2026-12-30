import SwiftSignalKit
import TelegramCore
#if !SHARE
import InAppSettings
import PlatformServices
#endif

open class SharedAccountCore {
    public let accountManager: AccountManager<TelegramAccountManagerTypes>
    public private(set) var openAccounts: OpenAccounts!
    public var activeAccounts: Signal<OpenAccounts.State, NoError> { openAccounts.states }

    private let accountsWithInfo = Promise<(primary: AccountRecordId?, accounts: [AccountWithInfo])>()
    public var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { accountsWithInfo.get() }

    private var launchActions: [AccountRecordId: LaunchNavigation] = [:]

    #if !SHARE
    private let settings = Atomic(value: BaseApplicationSettings.defaultSettings)
    private let settingsDisposable = MetaDisposable()
    private var batteryLevel: Double?
    private var batteryObservation: PlatformObservation?

    public var baseSettings: BaseApplicationSettings { settings.with { $0 } }
    public var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { baseAppSettings(accountManager: accountManager) }

    public func isLite(_ key: LiteModeKey = .any) -> Bool { baseSettings.liteMode.isLite(key, batteryLevel: batteryLevel) }
    open func baseSettingsChanged() {}
    open func batteryChanged() {}
    #endif

    public init(accountManager: AccountManager<TelegramAccountManagerTypes>) {
        self.accountManager = accountManager
    }

    #if !SHARE
    deinit { settingsDisposable.dispose() }

    public func observeSettings() {
        LiteMode.current = { [weak self] in (self?.baseSettings.liteMode ?? .standart, self?.batteryLevel) }
        settingsDisposable.set((baseApplicationSettings |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self else { return }
            _ = settings.swap(value)
            baseSettingsChanged()
        }))
        batteryObservation = Platform.current.power.observeBattery(on: .main) { [weak self] battery in
            self?.batteryLevel = battery.percent.map(Double.init)
            self?.batteryChanged()
        }
    }
    #endif

    public func openAccounts(with host: OpenAccounts.Host) {
        openAccounts = OpenAccounts(accountManager, host: host) { [weak self] in self?.accountClosed($0) }
        accountsWithInfo.set(activeAccounts |> mapToSignal { primary, accounts, _ -> Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> in
            combineLatest(accounts.map { _, account, _ -> Signal<AccountWithInfo?, NoError> in
                TelegramEngine(account: account).data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId))
                    |> map { peer in peer.map { AccountWithInfo(account: account, peer: $0._asPeer()) } }
                    |> distinctUntilChanged
            }) |> map { (primary?.id, $0.compactMap { $0 }) }
        })
    }

    open func accountClosed(_ id: AccountRecordId) {}

    public func clearDatabaseMemoryCaches() {
        openAccounts.state?.accounts.forEach { TelegramEngine(account: $0.1).resources.clearCaches() }
        openAccounts.releaseMemory()
    }

    public func releaseDatabaseMemory(keepingPrimary: Bool = false) { openAccounts.releaseMemory(keepingPrimary: keepingPrimary) }

    open func beginNewAuth(testingEnvironment: Bool) { openAccounts.beginSignIn(testing: testingEnvironment) }

    public func getLaunchActionOnce(for accountId: AccountRecordId) -> LaunchNavigation? {
        assert(Queue.mainQueue().isCurrent())
        return launchActions.removeValue(forKey: accountId)
    }

    open func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {
        guard openAccounts.state?.primary?.id != id else { return }
        assert(Queue.mainQueue().isCurrent())
        if let action { launchActions[id] = action }
        #if SHARE
        openAccounts.show(id)
        #else
        openAccounts.select(id)
        #endif
    }
}
