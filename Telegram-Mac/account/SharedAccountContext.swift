import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import FoundationUtils; import LoomUI; import PlatformServices
import BuildConfig
import AccountResetSupport
import ApiCredentials

#if SHARE
import TelegramContextShare
import TelegramThemeShare
#else
import LocalAgent
import OnDeviceSpeech
import ChatListUI
import PrivateCallScreen
import TelegramContext
import TelegramMedia
import FeatureScreensUI
import TelegramCallsCore
import GroupCallScreenUI
import TelegramUtils
import WebAppUI
import InputDataUI
import TelegramTheme
#endif


private enum AddedAccountResult {
    case upgrading(Float)
    case ready(AccountRecordId, Account?, Int32)
}

class SharedAccountContext: NSObject {
    let accountManager: AccountManager<TelegramAccountManagerTypes>

    #if !SHARE
    var peerCall: PeerCallScreen?
    let inputSource: InputSources = InputSources()
    private let devicesContextValue = Atomic<DevicesContext?>(value: nil)
    var devicesContext: DevicesContext {
        return devicesContextValue.modify { current in
            current ?? DevicesContext(accountManager)
        }!
    }
    private let _baseSettings: Atomic<BaseApplicationSettings> = Atomic(value: BaseApplicationSettings.defaultSettings)
    
    var baseSettings: BaseApplicationSettings {
        return _baseSettings.with { $0 }
    }
    
    var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> {
        return baseAppSettings(accountManager: self.accountManager)
    }
    
   
    func isLite(_ key: LiteModeKey = .any) -> Bool {
        let mode = baseSettings.liteMode
        let lowBattery = mode.lowBatteryPercent != 100 && batteryLevel <= Double(mode.lowBatteryPercent)
        return mode.enabled || lowBattery || !mode.isEnabled(key: key)
    }

    private var batteryLevel: Double = 100 {
        didSet { syncLiquidGlassWithLite() }
    }

    private var batteryObservation: PlatformObservation?

    private func syncLiquidGlassWithLite() {
        LoomSkinHost.applyWindowEffects(allowGlass: !isLite(.liquidGlass), allowBlur: !isLite(.blur))
    }
    #endif

    private let managedAccountDisposables = DisposableDict<AccountRecordId>()
    let appEncryptionValue: AppEncryptionParameters
    private var activeAccountsValue: (primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?)?
    private let activeAccountsPromise = Promise<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?)>()
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> {
        return self.activeAccountsPromise.get()
    }

    func clearDatabaseMemoryCaches() {
        assert(Thread.isMainThread)
        for (_, account, _) in self.activeAccountsValue?.accounts ?? [] {
            account.postbox.clearCaches()
        }
        self.releaseDatabaseMemory()
    }

    func releaseDatabaseMemory(keepingPrimary: Bool = false) {
        assert(Thread.isMainThread)
        if keepingPrimary && activeAccountsValue == nil { return }
        for (_, account, _) in activeAccountsValue?.accounts ?? [] {
            if keepingPrimary && account === activeAccountsValue?.primary {
                account.postbox.mediaBox.storageBox.releaseMemory()
                account.postbox.mediaBox.cacheStorageBox.releaseMemory()
            } else {
                account.postbox.releaseMemory()
            }
        }
        accountManager.releaseMemory()
    }

    private var activeAccountsInfoValue:(primary: AccountRecordId?, accounts: [AccountWithInfo])?
    private let activeAccountsWithInfoPromise = Promise<(primary: AccountRecordId?, accounts: [AccountWithInfo])>()
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> {
        return self.activeAccountsWithInfoPromise.get()
    }

    private var accountPhotos: [PeerId : CGImage] = [:]
    private var cleaningUpAccounts = false

    var callStatusBarMenuItems: (() -> [ContextMenuItem])?
    private let menuBarItem = PlatformStatusItemSlot()
    private var menuBarActions: [String: () -> Void] = [:]
    private var isLocked = false

    func updateStatusBarImage(_ image: CGImage?, isTemplate: Bool) {
        let icon = image.map { LoomImage($0, size: $0.backingSize) } ?? TelegramThemeHooks.shared.image(.statusIcon)
        menuBarItem.item?.setImage(icon.identity, isTemplate: isTemplate || image == nil)
    }

    func updateStatusBarLock(_ isLocked: Bool) { self.isLocked = isLocked }

    private func showStatusBarItem() {
        menuBarItem.item?.onMenuOpen = { [weak self] in self?.statusBarMenu() ?? [] }
        menuBarItem.item?.onMenuAction = { [weak self] in self?.menuBarActions[$0]?() }
    }

    private func statusBarMenu() -> [PlatformStatusMenuItem] {
        menuBarActions = [:]
        var menu: [PlatformStatusMenuItem] = []
        func add(_ title: String, image: LoomImage? = nil, isChecked: Bool = false, _ action: @escaping () -> Void) {
            let id = String(menu.count)
            menuBarActions[id] = action
            menu.append(PlatformStatusMenuItem(id: id, title: title, isChecked: isChecked, nativeImage: image?.identity))
        }
        if let items = callStatusBarMenuItems?() {
            items.forEach { item in add(item.title, image: item.image, isChecked: item.state == .on) { item.handler?() } }
            return menu
        }
        if !isLocked, var info = activeAccountsInfoValue, info.accounts.count > 1 {
            if let primary = info.accounts.firstIndex(where: { $0.account.id == info.primary }) { info.accounts.swapAt(primary, 0) }
            for account in info.accounts {
                let id = account.account.id, isPrimary = id == info.primary
                let photo = accountPhotos[account.account.peerId].map { LoomImage($0, size: CGSize(width: 16, height: 16)) }
                add(account.peer.displayTitle, image: photo, isChecked: isPrimary) { [weak self] in self?.switchToAccount(id: id, action: nil) }
                if isPrimary { menu.append(.separator) }
            }
            menu.append(.separator)
        }
        #if !SHARE
        add(mainWindow.isKeyWindow ? L.statusBar.hide : L.statusBar.activate) {
            let window = mainWindow
            guard !window.isKeyWindow else { return Platform.current.application.hide() }
            Platform.current.application.activate(ignoringOtherApps: true)
            window.deminiaturize(nil)
        }
        #endif
        add(L.statusBar.quit) { Platform.current.application.terminate() }
        return menu
    }

    init(accountManager: AccountManager<TelegramAccountManagerTypes>, networkArguments: NetworkInitializationArguments, rootPath: String, encryptionParameters: ValueBoxEncryptionParameters, appEncryption: AppEncryptionParameters, displayUpgradeProgress: @escaping (Float) -> Void) {
        self.accountManager = accountManager
        self.appEncryptionValue = appEncryption
        super.init()
        #if !SHARE
        self.accountManager.mediaBox.fetchCachedResourceRepresentation = { (resource, representation) -> Signal<CachedMediaResourceRepresentationResult, NoError> in
            return fetchCachedSharedResourceRepresentation(accountManager: accountManager, resource: resource, representation: representation)
        }
        LoomSkinHost.chromeChanged = { [weak self] in
            guard let self else { return }
            let wasGlass = System.liquidGlass
            self.syncLiquidGlassWithLite()
            if System.liquidGlass != wasGlass {
                telegramUpdateTheme(theme.new(), animated: false)
            }
        }
        _ = (baseAppSettings(accountManager: accountManager) |> deliverOnMainQueue).start(next: { settings in
            _ = self._baseSettings.swap(settings)
            if self.menuBarItem.show(settings.statusBar) { self.showStatusBarItem() }
            forceUpdateStatusBarIconByDockTile(sharedContext: self)
            self.syncLiquidGlassWithLite()
        })
        batteryObservation = Platform.current.power.observeBattery(on: .main) { [weak self] battery in
            self?.batteryLevel = Double(battery.percent ?? 100)
        }
        let supplementary = false
        #else
        let supplementary = true
        #endif

        let differenceDisposable = MetaDisposable()
        _ = (accountManager.accountRecords() |> map(AccountEntries.init) |> distinctUntilChanged |> deliverOnMainQueue).start(next: { entries in
                var addedSignals: [Signal<AddedAccountResult, NoError>] = []
                var addedAuthSignal: Signal<UnauthorizedAccount?, NoError> = .single(nil)
                for entry in entries.accounts {
                    let id = entry.id
                    if self.activeAccountsValue?.accounts.firstIndex(where: { $0.0 == id}) == nil {
                        let resetBackup = DeveloperAppResetBackupStore(accountBasePath: rootPath + "/" + accountRecordIdPathName(id), accountId: id, encryptionParameters: encryptionParameters)
                        let backupOnMain: Signal<DeveloperAppResetBackup?, DeveloperAppResetBackupError> = loadDeveloperAppResetBackup(store: resetBackup) |> deliverOnMainQueue
                        let openedAccount: Signal<AccountResult, DeveloperAppResetBackupError> = backupOnMain |> mapToSignal { backupData -> Signal<AccountResult, DeveloperAppResetBackupError> in
                            let rawAccount: Signal<AccountResult, NoError> = accountWithId(accountManager: accountManager, networkArguments: networkArguments, id: id, encryptionParameters: encryptionParameters, supplementary: supplementary, isSupportUser: false, rootPath: rootPath, beginWithTestingEnvironment: entry.isTesting, backupData: backupData?.data, auxiliaryMethods: telegramAccountAuxiliaryMethods)
                            return rawAccount |> beforeNext { result in
                                if case .authorized = result {
                                    try? resetBackup.completeRestoration(backupData)
                                }
                            } |> castError(DeveloperAppResetBackupError.self)
                        }
                        let safeAccount: Signal<AccountResult, NoError> = openedAccount |> `catch` { _ -> Signal<AccountResult, NoError> in
                            Logger.shared.log("Account", "Could not open encrypted reset backup")
                            return .single(.upgrading(0.0))
                        }
                        let addedAccount: Signal<AddedAccountResult, NoError> = safeAccount |> map { result -> AddedAccountResult in
                            switch result {
                            case let .authorized(account):
                                #if SHARE
                                setupAccount(account)
                                #else
                                setupAccount(account, fetchCachedResourceRepresentation: fetchCachedResourceRepresentation, transformOutgoingMessageMedia: transformOutgoingMessageMedia)
                                #endif

                                return .ready(id, account, entry.order)
                            case let .upgrading(progress):
                                return .upgrading(progress)
                            default:
                                return .ready(id, nil, entry.order)
                            }
                        }
                        addedSignals.append(addedAccount)

                    }
                }
                if let auth = entries.auth, auth.id != self.activeAccountsValue?.currentAuth?.id {
                    addedAuthSignal = accountWithId(accountManager: accountManager, networkArguments: networkArguments, id: auth.id, encryptionParameters: encryptionParameters, supplementary: supplementary, isSupportUser: false, rootPath: rootPath, beginWithTestingEnvironment: auth.isTesting, backupData: nil, auxiliaryMethods: telegramAccountAuxiliaryMethods)
                        |> map { result -> UnauthorizedAccount? in
                            if case let .unauthorized(account) = result { return account }
                            return nil
                        }
                }

                let results = combineLatest(queue: .mainQueue(), addedSignals)
                differenceDisposable.set(combineLatest(queue: .mainQueue(), results, addedAuthSignal).start(next: { results, authAccount in
                    var addedAccounts: [(AccountRecordId, Account?, Int32)] = []
                    var totalProgress: Float = 0
                    for result in results {
                        switch result {
                        case let .ready(id, account, sortIndex):
                            addedAccounts.append((id, account, sortIndex))
                            totalProgress += 1
                        case let .upgrading(progress):
                            totalProgress += progress
                        }
                    }
                    guard addedAccounts.count == results.count else {
                        displayUpgradeProgress(totalProgress / Float(results.count))
                        return
                    }

                    var hadUpdates = false
                    if self.activeAccountsValue == nil {
                        self.activeAccountsValue = (nil, [], nil)
                        hadUpdates = true
                    }
                    
                    struct AccountPeerKey: Hashable {
                        let peerId: PeerId
                        let isTestingEnvironment: Bool
                    }

                    
                    var existingAccountPeerKeys = Set<AccountPeerKey>()
                    for (id, candidate, sortIndex) in addedAccounts {
                        guard let account = candidate, existingAccountPeerKeys.insert(AccountPeerKey(peerId: account.peerId, isTestingEnvironment: account.testingEnvironment)).inserted else {
                            _ = accountManager.transaction { transaction in
                                transaction.updateRecord(id) { _ in nil }
                            }.start()
                            continue
                        }
                        if let index = self.activeAccountsValue?.accounts.firstIndex(where: { $0.0 == account.id }) {
                            self.activeAccountsValue?.accounts.remove(at: index)
                            assertionFailure()
                        }
                        self.activeAccountsValue!.accounts.append((account.id, account, sortIndex))
                        self.managedAccountDisposables.set(self.updateAccountBackupData(account: account).start(), forKey: account.id)
                        account.resetStateManagement()
                        hadUpdates = true
                    }
                    for (id, _, _) in self.activeAccountsValue!.accounts where !entries.accounts.contains(where: { $0.id == id }) {
                        hadUpdates = true
                        self.activeAccountsValue!.accounts.removeAll { $0.0 == id }
                        self.managedAccountDisposables.set(nil, forKey: id)
                        #if !SHARE
                        if self.getAudioPlayer()?.account.id == id {
                            self.endInlinePlayer(animated: false)
                        }
                        #endif
                    }
                    let accounts = self.activeAccountsValue!.accounts
                    let primary = accounts.first(where: { $0.0 == entries.primary })?.1 ?? accounts.first?.1
                    if primary !== self.activeAccountsValue!.primary {
                        hadUpdates = true
                        self.activeAccountsValue!.primary?.postbox.clearCaches()
                        self.activeAccountsValue!.primary = primary
                    }
                    if self.activeAccountsValue!.currentAuth?.id != entries.auth?.id {
                        hadUpdates = true
                        self.activeAccountsValue!.currentAuth?.postbox.clearCaches()
                        self.activeAccountsValue!.currentAuth = nil
                    }
                    if let authAccount = authAccount {
                        hadUpdates = true
                        self.activeAccountsValue!.currentAuth = authAccount
                    }
                    if hadUpdates {
                        self.activeAccountsValue!.accounts.sort(by: { $0.2 < $1.2 })
                        self.activeAccountsPromise.set(.single(self.activeAccountsValue!))
                    }
                    
                    if self.activeAccountsValue!.primary == nil && self.activeAccountsValue!.currentAuth == nil {
                        self.beginNewAuth(testingEnvironment: ApiEnvironment.isolatedTestProfile != nil)
                    }
                    
                    if (authAccount != nil || self.activeAccountsValue!.primary != nil) && !self.cleaningUpAccounts {
                        self.cleaningUpAccounts = true
                        let _ = managedCleanupAccounts(networkArguments: networkArguments, accountManager: self.accountManager, rootPath: rootPath, auxiliaryMethods: telegramAccountAuxiliaryMethods, encryptionParameters: encryptionParameters).start()
                    }
                }))
            })
        

        
        
        #if !SHARE
        SpeechModels.shared.bind(accounts: self.activeAccounts |> map { primary, accounts, _ in
            if let primary, !primary.testingEnvironment {
                return primary
            }
            return accounts.lazy.map { $0.1 }.first { !$0.testingEnvironment }
        }, keyboardLanguages: LocalAgentLanguages.keyboardLanguages)
        #endif

        self.activeAccountsWithInfoPromise.set(self.activeAccounts
            |> mapToSignal { primary, accounts, _ -> Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> in
                return combineLatest(accounts.map { _, account, _ -> Signal<AccountWithInfo?, NoError> in
                    TelegramEngine(account: account).data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId))
                        |> map { peer in peer.map { AccountWithInfo(account: account, peer: $0._asPeer()) } }
                        |> distinctUntilChanged
                })
                    |> map { accountsWithInfo -> (primary: AccountRecordId?, accounts: [AccountWithInfo]) in
                        (primary?.id, accountsWithInfo.compactMap { $0 })
                }
            })
        
        let signal = self.activeAccountsWithInfoPromise.get() |> mapToSignal { (primary, accounts) -> Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo], [PeerId : CGImage]), NoError> in
            let photos:[Signal<(PeerId, CGImage?), NoError>] = accounts.map { info in
                return peerAvatarImage(account: info.account, photo: .peer(info.peer, info.peer.smallProfileImage, info.peer.namePeerColor, peerDisplayLetters(info.peer), nil, nil), displayDimensions: CGSize(width: 32, height: 32)) |> map {
                    (info.account.peerId, $0.0)
                }
            }
            return combineLatest(photos) |> map { photos in
                var images: [PeerId: CGImage] = [:]
                for (peerId, image) in photos {
                    if let image { images[peerId] = image }
                }
                return (primary, accounts, images)
            }
            
        } |> deliverOnMainQueue
        
        #if !SHARE
        var spotlights:[AccountRecordId : SpotlightContext] = [:]
        
        _ = signal.start(next: { (primary, accounts, photos) in
            self.activeAccountsInfoValue = (primary, accounts)
            self.accountPhotos = photos
            BrowserStateContext.checkActive(accounts.map { $0.account.id })
            
            let activeAccountIds = Set(accounts.map { $0.account.id })
            for accountId in Array(spotlights.keys) where !activeAccountIds.contains(accountId) {
                spotlights.removeValue(forKey: accountId)
            }
            for info in accounts where spotlights[info.account.id]?.engine.account !== info.account {
                spotlights[info.account.id] = SpotlightContext(engine: TelegramEngine(account: info.account), thumbnail: PlatformImage(theme.icons[.appUpdate]))
            }
        })
        #endif
    }
    
    func beginNewAuth(testingEnvironment: Bool) {
        let _ = self.accountManager.transaction({ transaction -> Void in
            let _ = transaction.createAuth([.environment(AccountEnvironmentAttribute(environment: testingEnvironment ? .test : .production))])
        }).start()
    }
    
    private var launchActions: [AccountRecordId: LaunchNavigation] = [:]

    func getLaunchActionOnce(for accountId: AccountRecordId) -> LaunchNavigation? {
        assert(Queue.mainQueue().isCurrent())
        return launchActions.removeValue(forKey: accountId)
    }
    
    #if !SHARE
    private let crossCallSession: Atomic<PCallSession?> = Atomic<PCallSession?>(value: nil)
    
    func getCrossAccountCallSession() -> PCallSession? {
        return crossCallSession.with { $0 }
    }
    
    private let crossGroupCall: Atomic<GroupCallContext?> = Atomic<GroupCallContext?>(value: nil)
    
    func getCrossAccountGroupCall() -> GroupCallContext? {
        return crossGroupCall.with { $0 }
    }

    func closeCallWindowModals() {
        if let window = peerCall?.window {
            LoomModals.closeAll(in: window)
        }
        if let window = getCrossAccountGroupCall()?.window.window {
            LoomModals.closeAll(in: window)
        }
    }
   
    #endif
    
    
    private func updateAccountBackupData(account: Account) -> Signal<Never, NoError> {
        accountBackupData(postbox: account.postbox)
        |> mapToSignal { [accountManager = self.accountManager, id = account.id] _ in
            accountManager.transaction { transaction -> Void in
                transaction.updateRecord(id) { record in
                    guard let record else { return nil }
                    let attributes = record.attributes.filter {
                        if case .backupData = $0 { return false }
                        return true
                    }
                    return AccountRecord(id: record.id, attributes: attributes, temporarySessionId: record.temporarySessionId)
                }
            }
            |> ignoreValues
        }
    }

    func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {
        #if !SHARE
        if let value = appDelegate?.supportAccountContextValue?.find(id) {
            value.focus()
            return
        }
        #endif
        guard activeAccountsValue?.primary?.id != id else { return }
        assert(Queue.mainQueue().isCurrent())
        if let action { launchActions[id] = action }

        #if SHARE
        guard var value = activeAccountsValue, let account = value.accounts.first(where: { $0.0 == id }) else { return }
        value.primary = account.1
        activeAccountsPromise.set(.single(value))
        activeAccountsValue = value
        #else
        _ = accountManager.transaction { $0.switchCurrent(to: id) }.start()
        #endif
    }

    #if !SHARE
    func openAccount(id: AccountRecordId) {
        _ = (activeAccounts |> take(1) |> deliverOnMainQueue).start(next: { value in
            if let account = value.accounts.first(where: { $0.0 == id })?.1 {
                appDelegate?.supportAccountContextValue?.open(account: account)
            }
        })
    }

    var hasActiveCall: Bool {
        getCrossAccountCallSession() != nil || getCrossAccountGroupCall() != nil
    }

    func dropCrossCall() {
        _ = crossGroupCall.swap(nil)
        _ = crossCallSession.swap(nil)
    }

    func removeCall(_ session: PCallSession) {
        _ = crossCallSession.modify { callSlot($0, removing: session) }
    }
    
    func endCurrentCall() -> Signal<Bool, NoError> {
        if let groupCall = getCrossAccountGroupCall() {
            return groupCall.leaveSignal() |> filter { $0 }
        } else if let callSession = crossCallSession.swap(nil) {
            return callSession.hangUpCurrentCall() |> filter { $0 } |> take(1)
        }
        return .single(true)
    }
    
    private func showCallHeader(_ call: Any) {
        appDelegate?.enumerateAccountContexts { $0.showNavigationCall(call) }
    }

    func showCall(with session: PCallSession) {
        _ = crossCallSession.swap(session)
        showCallHeader(session)
    }
    private let groupCallContextValue:Promise<GroupCallContext?> = Promise(nil)
    var groupCallContext:Signal<GroupCallContext?, NoError> {
        return groupCallContextValue.get()
    }
    func showGroupCall(with context: GroupCallContext) {
        showCallHeader(context)
        _ = crossGroupCall.swap(context)
    }
    
    func updateCurrentGroupCallValue(_ value: GroupCallContext?) -> Void {
        groupCallContextValue.set(.single(crossGroupCall.modify( { _ in return value } )))
    }
    
    func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> {
        if let groupCall = crossGroupCall.swap(nil) {
            return groupCall.call.leave(terminateIfPossible: terminate) |> filter { $0 } |> take(1)
        } else {
            return .single(true)
        }
    }
    
    private let inlineAudioControllerValue = ValuePromise<APController?>(nil)
    var inlineAudioController: Signal<APController?, NoError> {
        inlineAudioControllerValue.get()
    }

    private let crossInlinePlayer: Atomic<InlineAudioPlayer?> = Atomic<InlineAudioPlayer?>(value: nil)

    func getCrossInlinePlayer() -> InlineAudioPlayer? {
        return crossInlinePlayer.with { $0 }
    }
    func endInlinePlayer(animated: Bool) -> Void {
        let value = crossInlinePlayer.swap(nil)
        inlineAudioControllerValue.set(nil)
        value?.controller.stop()
        appDelegate?.enumerateAccountContexts { accountContext in
            accountContext.bindings.rootNavigation().hideHeader(.audio, animated: animated)
        }
    }
    
    func showInlinePlayer(_ object: InlineAudioPlayer) {
        appDelegate?.enumerateAccountContexts { accountContext in
            object.show(in: accountContext.bindings.rootNavigation())
        }
        let previous = crossInlinePlayer.swap(object)
        inlineAudioControllerValue.set(object.controller)
        previous?.controller.stop()
    }
    
    func getAudioPlayer() -> APController? {
        return getCrossInlinePlayer()?.controller
    }
    #endif
}

extension SharedAccountContext: SharedAccountContextProtocol {}
