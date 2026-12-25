import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import LoomUI; import PlatformServices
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


final class SharedAccountContext: SharedAccountContextBase {
    #if !SHARE
    override func baseSettingsChanged() {
        menuBarItem.show(baseSettings.statusBar)
        forceUpdateStatusBarIconByDockTile(sharedContext: self)
        super.baseSettingsChanged()
    }

    override var openWindows: [any AppAccountContext] {
        var contexts: [any AppAccountContext] = []
        appDelegate?.enumerateAccountContexts { contexts.append($0) }
        return contexts
    }
    #endif

    let appEncryptionValue: AppEncryptionParameters

    #if !SHARE
    private var activeAccountsInfoValue:(primary: AccountRecordId?, accounts: [AccountWithInfo])?

    private var accountPhotos: [PeerId : CGImage] = [:]

    var callStatusBarMenuItems: (() -> [ContextMenuItem])?
    private lazy var menuBarItem = PlatformStatusItemMenu { [weak self] in self?.statusBarMenu() }

    func updateStatusBarImage(_ image: CGImage?, isTemplate: Bool) {
        let icon = image.map { LoomImage($0, size: $0.backingSize) } ?? TelegramThemeHooks.shared.image(.statusIcon)
        menuBarItem.item?.setImage(icon.identity, isTemplate: isTemplate || image == nil)
    }

    private func statusBarMenu() -> PlatformStatusMenu {
        PlatformStatusMenu(self, primary: activeAccountsInfoValue?.primary, accounts: activeAccountsInfoValue?.accounts ?? [], photos: accountPhotos, isLocked: lock.state.isLocked, isWindowShown: { mainWindow.isKeyWindow }) {
            let window = mainWindow
            Platform.current.application.activate(ignoringOtherApps: true)
            window.deminiaturize(nil)
        }
    }
    #endif

    init(accountManager: AccountManager<TelegramAccountManagerTypes>, networkArguments: NetworkInitializationArguments, rootPath: String, encryptionParameters: ValueBoxEncryptionParameters, appEncryption: AppEncryptionParameters, displayUpgradeProgress: @escaping (Float) -> Void) {
        self.appEncryptionValue = appEncryption
        super.init(accountManager: accountManager)
        #if !SHARE
        LoomSkinHost.chromeChanged = { [weak self] in
            guard let self else { return }
            let wasGlass = System.liquidGlass
            self.applyEffects()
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
            setupMedia(account)
            #endif
        }, closed: { [weak self] id in
            #if !SHARE
            if let self, self.getAudioPlayer()?.account.id == id { self.endInlinePlayer(animated: false) }
            #endif
        }, upgrading: { progress, _ in displayUpgradeProgress(progress) }, cleanup: {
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
    override func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {
        if let value = appDelegate?.supportAccountContextValue?.find(id) { return value.focus() }
        super.switchToAccount(id: id, action: action)
    }

    func openAccount(id: AccountRecordId) {
        _ = (activeAccounts |> take(1) |> deliverOnMainQueue).start(next: { value in
            if let account = value.accounts.first(where: { $0.0 == id })?.1 {
                appDelegate?.supportAccountContextValue?.open(account: account)
            }
        })
    }
    #endif
}

extension SharedAccountContext: SharedAccountContextProtocol {}
