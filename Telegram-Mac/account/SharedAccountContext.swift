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


final class SharedAccountContext: SharedAccountCore {
    #if !SHARE
    var peerCall: PeerCallScreen?
    let inputSource: InputSources = InputSources()
    private let devicesContextValue = Atomic<DevicesContext?>(value: nil)
    var devicesContext: DevicesContext {
        return devicesContextValue.modify { current in
            current ?? DevicesContext(accountManager)
        }!
    }
    override func baseSettingsChanged() {
        if menuBarItem.show(baseSettings.statusBar) { showStatusBarItem() }
        forceUpdateStatusBarIconByDockTile(sharedContext: self)
        syncLiquidGlassWithLite()
    }

    override func batteryChanged() { syncLiquidGlassWithLite() }

    private func syncLiquidGlassWithLite() {
        LoomSkinHost.applyWindowEffects(allowGlass: !isLite(.liquidGlass), allowBlur: !isLite(.blur))
    }
    #endif

    let appEncryptionValue: AppEncryptionParameters

    private var activeAccountsInfoValue:(primary: AccountRecordId?, accounts: [AccountWithInfo])?

    private var accountPhotos: [PeerId : CGImage] = [:]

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
        self.appEncryptionValue = appEncryption
        super.init(accountManager: accountManager)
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
        observeSettings()
        let supplementary = false
        #else
        let supplementary = true
        #endif

        func open(_ entry: AccountEntry, backup: AccountBackupData? = nil) -> Signal<AccountResult, NoError> {
            accountWithId(accountManager: accountManager, networkArguments: networkArguments, id: entry.id, encryptionParameters: encryptionParameters, supplementary: supplementary, isSupportUser: false, rootPath: rootPath, beginWithTestingEnvironment: entry.isTesting, backupData: backup, auxiliaryMethods: telegramAccountAuxiliaryMethods)
        }
        openAccounts(with: OpenAccounts.Host(open: { entry -> Signal<AccountResult, NoError> in
            let resetBackup = DeveloperAppResetBackupStore(accountBasePath: rootPath + "/" + accountRecordIdPathName(entry.id), accountId: entry.id, encryptionParameters: encryptionParameters)
            let kept: Signal<DeveloperAppResetBackup?, DeveloperAppResetBackupError> = loadDeveloperAppResetBackup(store: resetBackup) |> deliverOnMainQueue
            let opened: Signal<AccountResult, DeveloperAppResetBackupError> = kept |> mapToSignal { backup in
                open(entry, backup: backup?.data) |> beforeNext { result in
                    if case .authorized = result { try? resetBackup.completeRestoration(backup) }
                } |> castError(DeveloperAppResetBackupError.self)
            }
            return opened |> `catch` { _ -> Signal<AccountResult, NoError> in
                Logger.shared.log("Account", "Could not open encrypted reset backup")
                return .single(.upgrading(0.0))
            }
        }, openSignIn: { open($0) }, setup: { account in
            #if SHARE
            setupAccount(account)
            #else
            setupAccount(account, fetchCachedResourceRepresentation: fetchCachedResourceRepresentation, transformOutgoingMessageMedia: transformOutgoingMessageMedia)
            #endif
        }, closed: { [weak self] id in
            #if !SHARE
            if let self, self.getAudioPlayer()?.account.id == id { self.endInlinePlayer(animated: false) }
            #endif
        }, upgrading: displayUpgradeProgress, cleanup: {
            managedCleanupAccounts(networkArguments: networkArguments, accountManager: accountManager, rootPath: rootPath, auxiliaryMethods: telegramAccountAuxiliaryMethods, encryptionParameters: encryptionParameters)
        }, signsInToTest: ApiEnvironment.isolatedTestProfile != nil))
        openAccounts.start()

        #if !SHARE
        SpeechModels.shared.bind(accounts: self.activeAccounts |> map { primary, accounts, _ in
            if let primary, !primary.testingEnvironment {
                return primary
            }
            return accounts.lazy.map { $0.1 }.first { !$0.testingEnvironment }
        }, keyboardLanguages: LocalAgentLanguages.keyboardLanguages)
        #endif

        let signal = activeAccountsWithInfo |> mapToSignal { (primary, accounts) -> Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo], [PeerId : CGImage]), NoError> in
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
    
    
    #if !SHARE
    override func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {
        if let value = appDelegate?.supportAccountContextValue?.find(id) { return value.focus() }
        super.switchToAccount(id: id, action: action)
    }
    #endif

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
