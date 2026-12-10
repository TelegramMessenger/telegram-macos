import ImageDecodeXPC
import Cocoa
import LoomUI
import FFMpegBinding
import SwiftSignalKit
import Postbox
import HiddenChats
import TelegramCore
import DateUtils
import TGUIKit
import TelegramIconsTheme
import AppAnalytics
import Quartz
import MtProtoKit
import MTProtoRustEngine
import MTProtoRustEngineMapping
import CoreServices
import LocalAuthentication
import OpenSSLEncryption
import CoreSpotlight
import BuildConfig
import Localization
import ApiCredentials
import EDSunriseSet
import ObjcUtils
import TGModernGrowingTextView
import FoundationUtils
import GZIP
import InAppSettings
import ThemeSettings
import ColorPalette
import WebKit
import Metal
import MetalEngine
import TelegramMedia
import KeyboardKey
import PasscodeCore
import PasscodeUI
import EntertainmentUI
#if DEBUG
import NetworkLab
#endif
import CallsUI
import GroupCallScreenUI
import GalleryUI
import ChatUI
import TelegramMediaUtils
import MessageTextUtils
import PeerInfoUI
import StoriesUI
import ChatListUI
import WalletContext
import CrashRecoveryUI
import StarsUI
#if DEBUG
import PerfLab
import AppLabs
#endif
import SettingsUI
import FocusFilterCore
import FocusFilterInfrastructure
import OSLog
import InputDataUI
import HTMLBubbles
import LocalAgent
import DiceCache
import AlertsUI
import AudioPlayerCore
import LockdownDialogs
import ChatHistoryModel
import LocalAnimations
import QuickSwitcher
import TelegramCallsCore
import TelegramLinks
import TelegramTheme
import TelegramUtils
import WebAppUI
import ProxyUI
import ProxyUtils
import ChatModeTypes
import TelegramContext

//#if BETA || DEBUG
//import Firebase
//import FirebaseCrashlytics
//#endif



let enableBetaFeatures = true

private(set) var appDelegate: AppDelegate?

#if !SHARE
extension Account {
    var diceCache: DiceCache? {
        return currentDiceCache
    }
}

var currentDiceCache: DiceCache? {
    return appDelegate?.contextValue?.context.diceCache
}
#endif



private struct AutologinToken : Equatable {


    private let token: String
    private let domains:[String]

    fileprivate init(token: String, domains: [String]) {
        self.token = token
        self.domains = domains
    }

    static func with(appConfiguration: AppConfiguration, autologinToken: String?) -> AutologinToken? {
        if let data = appConfiguration.data, let value = autologinToken {
            let dict:[String] = data["autologin_domains"] as? [String] ?? []
            return AutologinToken(token: value, domains: dict)
        } else {
            return nil
        }
    }

    func applyTo(_ link: String, isTestServer: Bool) -> String? {
        guard var urlComps = URLComponents(string: link), let scheme = urlComps.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = urlComps.host?.lowercased(), domains.contains(where: { $0.lowercased() == host }),
              urlComps.user == nil, urlComps.password == nil else {
            return nil
        }
        urlComps.scheme = "https"
        var queryItems = [URLQueryItem(name: "autologin_token", value: self.token)]
        if isTestServer {
            queryItems.append(URLQueryItem(name: "_test", value: "1"))
        }
        urlComps.queryItems = (urlComps.queryItems ?? []) + queryItems
        guard let result = urlComps.url, result.scheme == "https" else {
            return nil
        }
        return result.absoluteString
    }
}


final class SharedApplicationContext {
    let sharedContext: SharedAccountContext
    let notificationManager: SharedNotificationManager
    let sharedWakeupManager: SharedWakeupManager
    init(sharedContext: SharedAccountContext, notificationManager: SharedNotificationManager, sharedWakeupManager: SharedWakeupManager) {
        self.sharedContext = sharedContext
        self.notificationManager = notificationManager
        self.sharedWakeupManager = sharedWakeupManager
    }
}

private struct LocalizationEntryFingerprint: Equatable {
    let count: Int
    let hash: Int

    init(_ entry: PreferencesEntry) {
        var hasher = Hasher()
        entry.data.withUnsafeBytes { bytes in
            hasher.combine(bytes: bytes)
        }
        self.count = entry.data.count
        self.hash = hasher.finalize()
    }
}

private enum AppliedLocalization {
    case launch(LocalizationSettings?)
    case stored(LocalizationEntryFingerprint)

    func differs(from settings: LocalizationSettings) -> Bool {
        switch self {
        case let .launch(current):
            return current != settings
        case .stored:
            return true
        }
    }

    func isStored(_ fingerprint: LocalizationEntryFingerprint) -> Bool {
        if case let .stored(current) = self {
            return current == fingerprint
        }
        return false
    }
}



class AppDelegate: NSResponder, NSApplicationDelegate, NSUserNotificationCenterDelegate, NSWindowDelegate {
   

    @IBOutlet weak var window: Window! {
        didSet {
            window.delegate = self
            window.isOpaque = true

            let notInitial = window.initSaver()

            if !notInitial {
                let size = NSMakeSize(700, 550)
                if let screen = NSScreen.main {
                    window.setFrame(NSMakeRect((screen.frame.width - size.width) / 2, (screen.frame.height - size.height) / 2, size.width, size.height), display: true)
                }
            }
        }
    }
    
    override init() {
        super.init()
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURLEvent(_: with:)), forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
    let presentAccountStatus = Promise(false)
    var containerUrl:String!
    
    private let sharedContextPromise = Promise<SharedApplicationContext>()
    private var sharedContextOnce: Signal<SharedApplicationContext, NoError> {
        return sharedContextPromise.get() |> take(1) |> deliverOnMainQueue
    }
    private(set) var sharedApplicationContextValue: SharedApplicationContext?
    private(set) var supportAccountContextValue: SupportAccountContext? {
        didSet {
            supportAccountContextValue?.didUpdate = { _ in
                self.updateActiveContexts()
            }
        }
    }
    
    var passlock: Signal<Bool, NoError> {
        return sharedContextPromise.get() |> mapToSignal {
            return $0.notificationManager.passlocked
        }
    }

    var isPasscodeLocked: Signal<Bool, NoError> {
        return sharedContextPromise.get() |> mapToSignal {
            return $0.notificationManager.isPasscodeLocked
        }
    }
    
    fileprivate var contextValue: AuthorizedApplicationContext? {
        didSet {
            if oldValue !== contextValue {
                HiddenChatsCoordinator.shared.leaveAll()
                TelegramLoomPlugins.activate(contextValue, passcode: isPasscodeLocked)
            }
            updateActiveContexts()
            Analytics.shared.setEngine(contextValue?.context.engine)
            if contextValue == nil {
                Analytics.shared.screens.reset()
            } else if !analyticsLaunchReported {
                analyticsLaunchReported = true
                Analytics.shared.send(AnalyticsEvents.appLaunch(start: .cold, durationMs: Int(((Analytics.shared.now - analyticsLaunchStart) * 1000).rounded())))
            }
        }
    }
    private var analyticsLaunchReported = false
    private var analyticsLaunchStart: TimeInterval = 0
    private var analyticsForegroundStart: TimeInterval?
    private let context = Promise<AuthorizedApplicationContext?>()
    
    private var authContextValue: UnauthorizedApplicationContext?
    private let authContext = Promise<UnauthorizedApplicationContext?>()
    
    private var activeValue: ValuePromise<Bool> = ValuePromise(true, ignoreRepeated: true)
    private var executeUrlAfterLogin: String? = nil
    private var timer: SwiftSignalKit.Timer?
    
    private(set) var appEncryption: AppEncryptionParameters!
    private var memoryPressureMonitor: MemoryPressureMonitor?
    private var rustEngineCrash: CrashedRun?
    private var focusFilterCoordinator: FocusFilterCoordinator?
    private var focusCatalogAccessSession: FocusCatalogAccessSession?
    private var focusCatalogUnlocked = false
    private var focusCatalogAccessRetry: DispatchWorkItem?
    private let focusFilterWarningDisposable = MetaDisposable()
    private var didShowFocusFilterWarning = false
    private var focusFilterWarningIsVisible = false
    private let focusFilterLogger = OSLog(subsystem: "org.telegram.macos", category: "FocusFilters")

    func applicationWillFinishLaunching(_ notification: Notification) {
        #if DEBUG || LOOM_BENCH
        LaunchTimeline.mark("app.willFinishLaunching")
        #endif
        TGUIKitAccessibility.isEnabled = FastSettings.accessibilityTreeEffective
        Analytics.shared.isEnabled = false
        analyticsLaunchStart = Analytics.shared.now
        AnalyticsLifecycle.install()
        #if DEBUG
        Analytics.shared.log = { text in
            Logger.shared.log("Analytics", text)
        }
        ContentsColorSpaceAudit.install()
        #endif
        
        
        
        
       // UserDefaults.standard.set(true, forKey: "NSTableViewCanEstimateRowHeights")
     //   UserDefaults.standard.removeObject(forKey: "NSTableViewCanEstimateRowHeights")
    }
    
    var allowedDomains: [String] {
        if let context = contextValue?.context {
            let value = context.appConfiguration.data?["whitelisted_domains"] as? [String]
            return value ?? []
        }
        return []
    }

    var currentContext:AccountContext? {
        var context: AccountContext?
        self.enumerateAccountContexts({ ctx in
            if ctx.isCurrent {
                context = ctx
            }
        })
        return context
    }
    
    func updateGraphicContext() {
    }
    
    

    
    func applicationDidFinishLaunching(_ aNotification: Notification) {
        #if DEBUG || LOOM_BENCH
        LaunchTimeline.mark("app.didFinishLaunching")
        LaunchTimeline.observe(window: window)
        #endif
        installInvalidFrameDetector()
        memoryPressureMonitor = MemoryPressureMonitor()
        ImageDecodeClient.synchronousQueue.async {
            migrateWallpapersToEightBitChannels()
        }

        _ = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            return BrowserStateContext.checkKey(event)
        })

        UserDefaults.standard.set(true, forKey: "NSApplicationCrashOnExceptions")
        
        
       // NSApplication.shared.applicationIconImage = NSImage(resource: .premiumBlack)
      
        let singleColumnThreshold: CGFloat = 650
        let chromeMode: Window.ChromeMode = window.frame.width < singleColumnThreshold ? .compact : .standard
        window.applyChrome(chromeMode)

//        window.styleMask.insert(.unifiedTitleAndToolbar)
        //window.styleMask.insert(.borderless)
//        let customToolbar = NSToolbar(identifier: "main")
//        customToolbar.showsBaselineSeparator = false
////        window.titlebarAppearsTransparent = true
////        window.titleVisibility = .hidden
//        window.toolbar = customToolbar
        
        
        
//        titleBarAccessoryViewController.view = View()
//        titleBarAccessoryViewController.view.background = .random
//
//        titleBarAccessoryViewController.view.frame = NSMakeRect(0, 0, 0, 100) // Width not used.
//        window.addTitlebarAccessoryViewController(titleBarAccessoryViewController)
        
        appDelegate = self
        ApiEnvironment.migrate(preserving: [FocusFilterStorageLocation.runtimeDirectoryName])
        
        if let containerUrl = ApiEnvironment.containerURL {
            self.containerUrl = containerUrl.path
            setupLogger(containerPath: containerUrl.path)
            applyColdStartStrings(rootPath: containerUrl.path)
            if case let .newerFormat(recorded) = profileDataAccess(rootPath: containerUrl.path) {
                Logger.shared.log("ProfileFormat", "data format \(recorded) is newer than \(ProfileDataFormat.current); not opening it")
                refuseNewerProfile()
                return
            }
            recoverFromCrashOnLaunchIfNeeded(containerPath: containerUrl.path)
        }
        #if DEBUG || LOOM_BENCH
        LaunchTimeline.mark("app.crashRecoveryChecked")
        #endif
        
        initializeSelectManager()
        startLottieCacheCleaner()
        updateDisplayColorSpace()
        NotificationCenter.default.addObserver(forName: NSScreen.colorSpaceDidChangeNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.updateDisplayColorSpace()
        })
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeScreenNotification, object: self.window, queue: .main, using: { [weak self] _ in
            self?.updateDisplayColorSpace()
        })
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeScreenProfileNotification, object: self.window, queue: .main, using: { [weak self] _ in
            self?.updateDisplayColorSpace()
        })
        
        makeLottieRenderer = { data, color, fitzModifier in
            return makeAppLottieRenderer(data, color: color, fitzModifier: fitzModifier)
        }

        guard let containerUrl = ApiEnvironment.containerURL else {
            return
        }
        
        
        self.containerUrl = containerUrl.path
        DispatchQueue.global(qos: .utility).async {
            mirrorEnglishCatalog(into: containerUrl)
        }

        try! PasscodeEnvironment.shared.configure(PasscodeConfiguration(appGroupIdentifier: ApiEnvironment.group, processRole: .mainApp, biometricKeychainService: walletBiometricKeychainService, keychainScope: ApiEnvironment.keychainScope), privateAccessGroup: { ApiEnvironment.group })
        
        TempBox.initializeShared(basePath: self.containerUrl, processType: "app", launchSpecificId: arc4random64())
        

        let v = FlippableView()
        v.flip = false
        window.contentView = v
        window.contentView?.autoresizingMask = [.width, .height]
        window.contentView?.autoresizesSubviews = true
        

        if MTLCreateSystemDefaultDevice() != nil {
            v.layer?.addSublayer(MetalEngine.shared.rootLayer)
        }

        uiLocalizationFunc = { key in
            return _NSLocalizedString(key)
        }
        
        DateUtils.setDateLocalizationFunc ({ key -> String in
            return _NSLocalizedString(key!)
        })
        
        setInputLocalizationFunc { (key) -> String in
            return _NSLocalizedString(key)
        }
        
        FFMpegGlobals.initializeGlobals()
        
        
        TextView.context_copy_animation = MenuAnimation.menu_copy.value
        
        
        mw = window
        

//        #if BETA || DEBUG
//        FirebaseApp.configure()
//        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)
//        Crashlytics.crashlytics().sendUnsentReports()
//        #endif
        
        
        

        telegramUIDeclareEncodables()
        
//        #if APP_STORE || STABLE
//            logger.logToConsole = false
//            MTLogSetEnabled(false)
//        #endif
        
        let bundleId = Bundle.main.bundleIdentifier
        if let bundleId = bundleId {
            LSSetDefaultHandlerForURLScheme("tg" as CFString, bundleId as CFString)
        }
        
        
        #if DEBUG || LOOM_BENCH
        LaunchTimeline.mark("app.launchInterface")
        #endif
        hideWindowUntilLaunchContent()
        launchInterface()
        #if DEBUG || LOOM_BENCH
        LaunchTimeline.mark("app.didFinishLaunching.end")
        #endif
        
    }
    
    
    private func updateFocusCatalogAccess(isUnlocked: Bool) {
        focusCatalogUnlocked = isUnlocked
        refreshFocusCatalogAccess()
    }

    private func refreshFocusCatalogAccess() {
        guard #available(macOS 13.0, *), !terminated else { return }
        do {
            if focusCatalogAccessSession == nil {
                let location = try FocusFilterStorageLocation.resolve(appGroupIdentifier: ApiEnvironment.group, buildSource: Configuration.value(for: .source))
                focusCatalogAccessSession = try FocusCatalogAccessSession(storageDirectory: location.catalogAccessDirectory, applicationBundleURL: Bundle.main.bundleURL)
            }
            guard try focusCatalogAccessSession?.update(isUnlocked: focusCatalogUnlocked) == true else {
                scheduleFocusCatalogAccessRetry()
                return
            }
            focusCatalogAccessRetry?.cancel()
            focusCatalogAccessRetry = nil
        } catch {
            guard focusCatalogAccessRetry == nil else { return }
            os_log("Unable to update Focus catalog access: %{private}@", log: focusFilterLogger, type: .error, error.localizedDescription)
            scheduleFocusCatalogAccessRetry()
        }
    }

    private func scheduleFocusCatalogAccessRetry() {
        guard focusCatalogAccessRetry == nil else { return }
        let retry = DispatchWorkItem { [weak self] in
            self?.focusCatalogAccessRetry = nil
            self?.refreshFocusCatalogAccess()
        }
        focusCatalogAccessRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: retry)
    }

    private var refusedProfile = false

    private func refuseNewerProfile() {
        refusedProfile = true
        runStartupAlert(title: L.appDelegate.newerData, info: L.appDelegate.newerDataInfo, buttons: [L.appDelegate.quit])
        NSApp.terminate(nil)
    }

    private static let offeredOlderCopiesKey = "telegram.olderCopies.offered"

    private func offerToRemoveOlderCopies() {
        #if !DEBUG && !APP_STORE
        guard let bundleId = Bundle.main.bundleIdentifier else {
            return
        }
        let running = Bundle.main.bundleURL
        let runningSource = Bundle.main.infoDictionary?["SOURCE"] as? String
        Queue.concurrentBackgroundQueue().async {
            let candidates = (LSCopyApplicationURLsForBundleIdentifier(bundleId as CFString, nil)?.takeRetainedValue() as? [URL]) ?? []
            let offered = Set(UserDefaults.standard.stringArray(forKey: AppDelegate.offeredOlderCopiesKey) ?? [])
            let older = olderApplicationCopies(candidates, running: running, runningSource: runningSource, below: legacyGuardFirstBuild, info: { url in
                guard let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any] else {
                    return nil
                }
                return ApplicationCopyInfo(build: bundleBuildNumber(info), source: info["SOURCE"] as? String, fromAppStore: FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt").path))
            }).filter { url in
                let values = try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey])
                return values?.volumeIsReadOnly != true && !offered.contains(url.standardizedFileURL.path)
            }
            guard !older.isEmpty else {
                return
            }
            DispatchQueue.main.async {
                let paths = older.map { $0.standardizedFileURL.path }
                Logger.shared.log("OlderCopies", "found \(paths.count) copies below build \(legacyGuardFirstBuild)")
                UserDefaults.standard.set(Array(offered) + paths, forKey: AppDelegate.offeredOlderCopiesKey)
                guard runStartupAlert(title: L.appDelegate.olderCopies, info: L.appDelegate.olderCopiesInfo(paths.joined(separator: "\n")), buttons: [L.appDelegate.olderCopiesMove, L.appDelegate.olderCopiesKeep], usesAppTheme: true, activates: false) == 0 else {
                    Logger.shared.log("OlderCopies", "kept")
                    return
                }
                NSWorkspace.shared.recycle(older, completionHandler: { moved, error in
                    Logger.shared.log("OlderCopies", "moved \(moved.count) of \(older.count) to the Trash\(error == nil ? "" : ", error \((error as NSError?)?.code ?? 0)")")
                })
            }
        }
        #endif
    }

    private var launchRevealWork: DispatchWorkItem?

    private func hideWindowUntilLaunchContent() {
        window.alphaValue = 0
        let work = DispatchWorkItem { [weak self] in
            self?.revealLaunchWindow()
        }
        launchRevealWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func revealLaunchWindow() {
        guard let work = launchRevealWork else {
            return
        }
        work.cancel()
        launchRevealWork = nil
        window.layoutIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        window.alphaValue = 1
        #if DEBUG || LOOM_BENCH
        LaunchTimeline.mark("window.revealed")
        #endif
    }

    private func launchInterface() {
        updateFocusCatalogAccess(isUnlocked: false)
        initializeAccountManagement()
        

        let rootPath = containerUrl!
        let window = self.window!
        
        System.updateScaleFactor(window.backingScaleFactor)
        window.minSize = NSMakeSize(400, 550)

        var localWipe: LocalWipeResult = .failed
        while localWipe == .failed {
            guard let lock = waitForLocalWipeLock(rootPath: rootPath) else {
                NSApp.terminate(nil)
                return
            }
            localWipe = performPendingLocalWipe(rootPath: rootPath, holdingLock: true)
            releaseLocalWipeLock(lock)
            if localWipe == .failed {
                Logger.shared.log("LocalWipe", "pending wipe at launch failed")
                guard confirmLocalWipeRetry(rootPath: rootPath) else {
                    NSApp.terminate(nil)
                    return
                }
            }
        }
        if case .wiped = localWipe {
            setupLogger(containerPath: rootPath)
        }
        if localWipe != .notPending {
            Logger.shared.log("LocalWipe", "pending wipe at launch: \(localWipe)")
        }
        Queue.concurrentBackgroundQueue().async {
            let remaining = removeLocalWipeLeftovers(rootPath: rootPath)
            if remaining > 0 {
                Logger.shared.log("LocalWipe", "\(remaining) wipe leftovers could not be removed yet")
            }
        }

        configureDatabasePasscodeTransactions()
        configureDatabaseDeviceKey()
        MediaBox.encryptsNewMediaByDefault = true
        #if DEBUG
        if ApiEnvironment.isolatedTestProfile != nil, ProcessInfo.processInfo.environment["TG_MEDIA_ENCRYPTION_OFF"] == "1" {
            MediaBox.encryptsNewMediaByDefault = false
        }
        if ApiEnvironment.isolatedTestProfile != nil, let delay = ProcessInfo.processInfo.environment["TG_MEDIA_MIGRATION_DELAY"].flatMap(Double.init) {
            MediaBox.migrationDelay = delay
        }
        #endif
        Queue.concurrentBackgroundQueue().async {
            MediaBoxPlaintextLeaseStore.shared.removeAbandonedProcessDirectories()
        }
        let prepareColdStart = Signal<(ColdStartLaunchFlow, AppEncryptionStatus, AppPasscodeState, AccountManager<TelegramAccountManagerTypes>?), NoError> { subscriber in
            #if DEBUG || LOOM_BENCH
            LaunchTimeline.mark("coldStart.begin")
            #endif
            let appEncryption = AppEncryptionParameters(path: rootPath)

            let accountsMetadataPath = rootPath + "/accounts-metadata"
            var openedAccountManager: AccountManager<TelegramAccountManagerTypes>?
            let openAccountManager: () -> AppEncryptionStatus = {
                if openedAccountManager != nil {
                    return .ok
                }
                DatabaseKeyMigrationExitGuard.shared.enter()
                let probe = probeAccountsMetadata(rootPath: rootPath, basePath: accountsMetadataPath, owner: true)
                DatabaseKeyMigrationExitGuard.shared.leave()
                let access = accountsMetadataAccess(deviceKey: probe.deviceKey, database: probe.database, guardDatabase: probe.guardDatabase, owner: true, deviceKeyVerified: {
                    return databaseEnvelopeVerifiesDeviceKey(rootPath: rootPath, status: appEncryption.status())
                }, plaintextEnvelopeStatus: {
                    return appEncryption.status()
                })
                Logger.shared.log("DatabaseKey", "accounts metadata: device key \(probe.deviceKey.rawValue), db \(probe.database), guard_db \(probe.guardDatabase), \(access)")
                let encryptionParameters: ValueBoxEncryptionParameters?
                switch access {
                case .encrypted:
                    guard let parameters = probe.encryptionParameters else {
                        return .deviceKeyUnavailable
                    }
                    encryptionParameters = parameters
                case .plaintext:
                    encryptionParameters = nil
                case let .blocked(status):
                    return status
                }
                let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: accountsMetadataPath, isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, accessChallenge: makeAccountManagerAccessChallenge(basePath: accountsMetadataPath, isTemporary: false, isReadOnly: false), encryptionParameters: encryptionParameters)
                openedAccountManager = accountManager
                self.applyLeanSyncCoreDefault(accountManager: accountManager)
                #if DEBUG || LOOM_BENCH
                LaunchTimeline.mark("coldStart.accountManagerOpened")
                #endif
                let wallpapersPath = rootPath + "/Wallpapers"
                let lottieCachePath = rootPath + "/lottie-animations"
                let movedLegacyLottieCache = prepareLottieFrameCacheDirectory()
                accountManager.mediaBox.protect(directory: wallpapersPath)
                accountManager.mediaBox.protect(directory: lottieCachePath)
                if accountManager.mediaBox.isEncryptionConfigured {
                    let marker = lottieCachePath + "/.plain-caches-removed"
                    if movedLegacyLottieCache || !FileManager.default.fileExists(atPath: marker) {
                        let quarantine = quarantinePlainCacheDirectory(lottieCachePath, rootPath: rootPath)
                        let _ = FileManager.default.createFile(atPath: marker, contents: Data())
                        if quarantine == nil {
                            let removed = removePlainCacheFiles(inDirectory: lottieCachePath)
                            Logger.shared.log("MediaEncryption", "removed \(removed) plain animation cache files")
                        }
                    }
                }
                Queue.concurrentBackgroundQueue().async {
                    let (restored, removed) = drainPlainCacheQuarantines(rootPath: rootPath, into: lottieCachePath)
                    if restored > 0 || removed > 0 {
                        Logger.shared.log("MediaEncryption", "removed \(removed) plain animation cache files, kept \(restored) protected ones")
                    }
                }
                Queue.concurrentBackgroundQueue().after(30.0, {
                    let unreadable = MediaBoxContent.removeUnreadableFiles(inDirectory: wallpapersPath) + MediaBoxContent.removeUnreadableFiles(inDirectory: lottieCachePath)
                    let encrypted = MediaBoxContent.encryptPlainFiles(inDirectory: wallpapersPath)
                    if encrypted > 0 || unreadable > 0 {
                        Logger.shared.log("MediaEncryption", "encrypted \(encrypted) cached wallpapers, removed \(unreadable) cached files sealed with a previous key")
                    }
                })
                DispatchQueue.main.async {
                    if let crash = self.rustEngineCrash {
                        self.rustEngineCrash = nil
                        let _ = recordRustEngineCrash(accountManager: accountManager, appVersion: ApiEnvironment.version, crashedBundleVersion: crash.bundleVersion, timestamp: crash.timestamp).startStandalone()
                    }
                }
                return .ok
            }
            let coldStart = ColdStartLaunchFlow(encryption: appEncryption, openAccountsMetadata: openAccountManager, launch: { unlocked in
                guard let accountManager = openedAccountManager else {
                    return .databaseUnavailable
                }
                return self.launchAfterUnlock(accountManager: accountManager, databaseKey: unlocked, appEncryption: appEncryption)
            }, passcodeAccepted: { passcode in
                _ = self.coldStartUnlockedWithPasscode.swap(true)
                if #available(macOS 10.15, *) {
                    Queue.concurrentDefaultQueue().async {
                        syncPasscodeCredential(code: passcode, verified: appEncryption)
                    }
                }
            })
            if !coldStart.launchWithoutPasscode() {
                let status = coldStart.initialStatus()
                let passcode = coldStart.passcodeState()
                Logger.shared.log("ColdStartLock", "launch needs the lock screen: status \(status.rawValue), passcode \(passcode.rawValue)")
                subscriber.putNext((coldStart, status, passcode, openedAccountManager))
            }
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue(name: "AppDelegate.coldStart", qos: .userInitiated)) |> deliverOnMainQueue

        _ = prepareColdStart.startStandalone(next: { coldStart, status, passcode, openedAccountManager in
            
            
            let data: Signal<(ThemePaletteSettings, LocalizationSettings?), NoError>
            if let accountManager = openedAccountManager {
                data = combineLatest(themeSettingsView(accountManager: accountManager) |> take(1), accountManager.transaction { transaction in
                     transaction.getSharedData(SharedDataKeys.localizationSettings)?.get(LocalizationSettings.self)
                }) |> deliverOnMainQueue
            } else {
                data = .single((ThemePaletteSettings.defaultTheme, nil))
            }
            
            _ = data.startStandalone(next: { themeSettings, localization in
                if openedAccountManager != nil {
                    self.applyLaunchLocalization(localization, rootPath: rootPath)
                }
                
                telegramUpdateTheme(updateTheme(with: themeSettings), window: window, animated: false)

                self.window.makeKeyAndOrderFront(self)
                NSApp.activate(ignoringOtherApps: true)

                let retryWithoutPasscode: () -> AppEncryptionStatus = {
                    return coldStart.retry()
                }

                let coldStartLock = ColdStartPasslockController(status: status, passcode: passcode, checkNextValue: { passcode in
                    return coldStart.check(passcode)
                }, retry: retryWithoutPasscode, passcodeState: {
                    return coldStart.passcodeState()
                }, logoutImpl: {
                    return Signal<Bool, NoError> { subscriber in
                        let lock = acquireLocalWipeLock(rootPath: rootPath)
                        guard writeLocalWipeMarker(rootPath: rootPath) else {
                            releaseLocalWipeLock(lock)
                            Logger.shared.log("LocalWipe", "cold start logout: marker could not be written, logout aborted")
                            subscriber.putNext(false)
                            subscriber.putCompletion()
                            return EmptyDisposable
                        }
                        let shredded = shredLocalDatabaseKey(rootPath: rootPath)
                        Logger.shared.log("LocalWipe", "cold start logout: marker written, key shredded: \(shredded)")
                        DispatchQueue.main.async {
                            SharedNotificationManager.relaunchAfterLocalWipe()
                        }
                        return EmptyDisposable
                    } |> runOn(prepareQueue)
                })
                if let coldStartLock {
                    self.coldStartLock = coldStartLock
                    showModal(with: coldStartLock, for: window)
                } else {
                    Logger.shared.log("ColdStartLock", "the lock screen could not be loaded")
                }
                self.revealLaunchWindow()
            })
        })
    }
    
    private func waitForLocalWipeLock(rootPath: String) -> Int32? {
        let lock = openLocalWipeLock(rootPath: rootPath)
        let deadline = Date().addingTimeInterval(1.0)
        while !tryLocalWipeLock(lock) {
            if Date() < deadline {
                usleep(50_000)
                continue
            }
            var acquired = false
            let timer = Foundation.Timer(timeInterval: 0.1, repeats: true, block: { _ in
                if tryLocalWipeLock(lock) {
                    acquired = true
                    NSApp.abortModal()
                }
            })
            RunLoop.main.add(timer, forMode: .common)
            runStartupAlert(title: L.appDelegate.waitingForLocalErasure, info: L.appDelegate.waitingForLocalErasureInfo, buttons: [L.appDelegate.quit])
            timer.invalidate()
            if acquired {
                return lock
            }
            releaseLocalWipeLock(lock)
            return nil
        }
        return lock
    }
    
    private func confirmLocalWipeRetry(rootPath: String) -> Bool {
        while true {
            switch runStartupAlert(title: L.appDelegate.localErasureFailed, info: L.appDelegate.localErasureFailedInfo(rootPath), buttons: [L.appDelegate.tryAgain, L.appDelegate.quit, L.appDelegate.showFolder]) {
            case 0:
                return true
            case 2:
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rootPath)])
            default:
                return false
            }
        }
    }
    
    func accountContext(for id: AccountRecordId) -> AccountContext? {
        if let value = supportAccountContextValue?.find(id) {
            return value
        }
        if let context = contextValue?.context, context.account.id == id {
            return context
        }
        return nil
    }
    
    func activeContext(for id: AccountRecordId?) -> AccountContext? {
        if let id = id, let value = accountContext(for: id) {
            return value
        }
        return contextValue?.context
    }
    
    func enumerateAccountContexts(_ f: (AccountContext)->Void) {
        if let contextValue = contextValue {
            f(contextValue.context)
        }
        self.supportAccountContextValue?.enumerateAccountContext(f)
    }
    
    func enumerateExternalChatContexts(_ f: (AccountContext)->Void) {
        self.supportAccountContextValue?.enumerateExternalChatContext(f)
    }
    
    func enumerateApplicationContexts(_ f: (AuthorizedApplicationContext)->Void) {
        if let contextValue = contextValue {
            f(contextValue)
        }
        self.supportAccountContextValue?.enumerateApplicationContext(f)
    }
    
    private var databaseKeyRotation: DatabaseKeyRotationFinisher?
    private let databaseKeyRotationPasscodeLocked = Atomic<Bool>(value: true)
    private let coldStartUnlockedWithPasscode = Atomic<Bool>(value: false)
    private let databaseKeyRotationLockDisposable = MetaDisposable()

    private func launchAfterUnlock(accountManager: AccountManager<TelegramAccountManagerTypes>, databaseKey unlocked: DeviceSpecificEncryptionParameters, appEncryption: AppEncryptionParameters) -> AppEncryptionStatus {
        let rootPath = containerUrl!
        let parameters: ValueBoxEncryptionParameters
        switch prepareDatabaseKeyLaunch(rootPath: rootPath, unlocked: unlocked, rotate: { databaseKeyAfterUnlock(appEncryption, unlocked: $0) }) {
        case let .blocked(status):
            Logger.shared.log("DatabaseKey", "launch blocked: no account database opens with the unlocked key, \(status.rawValue)")
            return status
        case let .launch(launchParameters):
            #if DEBUG || LOOM_BENCH
            LaunchTimeline.mark("coldStart.databaseKeyReady")
            #endif
            DispatchQueue.main.async {
                self.launchApp(accountManager: accountManager, encryptionParameters: launchParameters, appEncryption: appEncryption)
            }
            return .ok
        case let .migrate(migrateParameters):
            parameters = migrateParameters
        }
        let localization = accountManager.transaction { transaction in
            return transaction.getSharedData(SharedDataKeys.localizationSettings)?.get(LocalizationSettings.self)
        } |> timeout(1.0, queue: .mainQueue(), alternate: .single(nil)) |> take(1) |> deliverOnMainQueue
        _ = localization.startStandalone(next: { localization in
            self.applyLaunchLocalization(localization, rootPath: rootPath)
            self.coldStartLock?.close()
            let progressView = DatabaseUpgradeView(frame: self.window.bounds)
            progressView.setProgress(0)
            self.window.contentView?.addSubview(progressView)
            self.window.makeKeyAndOrderFront(self)
            self.revealLaunchWindow()
            Queue.concurrentDefaultQueue().async {
                let report = migrateDatabaseKeyDatabases(rootPath: rootPath, encryptionParameters: parameters, progress: { value in
                    DispatchQueue.main.async {
                        progressView.setProgress(value)
                    }
                })
                Logger.shared.log("DatabaseKey", "launch migration complete: \(report.complete), \(report.results), skipped \(report.skipped)")
                DispatchQueue.main.async {
                    self.launchApp(accountManager: accountManager, encryptionParameters: parameters, appEncryption: appEncryption)
                }
            }
        })
        return .ok
    }

    private func startDatabaseKeyRotationFinisher(encryptionParameters: ValueBoxEncryptionParameters, appEncryption: AppEncryptionParameters) {
        guard encryptionParameters.previous != nil, self.databaseKeyRotation == nil else {
            return
        }
        let rootPath = containerUrl!
        let rootDirectory = URL(fileURLWithPath: rootPath)
        let passcodeLocked = self.databaseKeyRotationPasscodeLocked
        self.databaseKeyRotationLockDisposable.set(self.isPasscodeLocked.start(next: { locked in
            let _ = passcodeLocked.swap(locked)
        }))
        let finisher = DatabaseKeyRotationFinisher(rootPath: rootPath, encryptionParameters: encryptionParameters, environment: DatabaseKeyRotationFinisher.Environment(isLocked: {
            return passcodeLocked.with { $0 } || AIAssistantEncryptedStorage.isLocked
        }, assistantComplete: {
            return AIAssistantEncryptedStorage.isPreviousKeyMigrationComplete(rootDirectory: rootDirectory)
        }, finishRotation: {
            return appEncryption.finishRotation()
        }, log: { message in
            Logger.shared.log("DatabaseKey", message)
        }), finished: { [weak self] in
            DispatchQueue.main.async {
                AIAssistantEncryptedStorage.configure(rootDirectory: rootDirectory, key: encryptionParameters.key.data)
                self?.databaseKeyRotation?.stop()
                self?.databaseKeyRotationLockDisposable.set(nil)
            }
        })
        self.databaseKeyRotation = finisher
        finisher.start(retryingOn: AIAssistantEncryptedStorage.previousKeyMigrationDidFinish)
    }

    private var coldStartStringsApplied = false
    private weak var coldStartLock: ModalViewController?
    private let coldStartStringsQueue = Queue(name: "AppDelegate.coldStartStrings", qos: .utility)

    private func applyColdStartStrings(rootPath: String) {
        coldStartStringsApplied = ColdStartStrings.applyStored(in: URL(fileURLWithPath: rootPath))
    }

    private func applyLaunchLocalization(_ settings: LocalizationSettings?, rootPath: String) {
        if let settings {
            applyUILocalization(settings)
            UNUserNotifications.current?.registerCategories()
        } else if coldStartStringsApplied {
            applyUILocalization(ColdStartStrings.englishLocalizationSettings)
        }
        coldStartStringsApplied = false
        let directory = URL(fileURLWithPath: rootPath)
        coldStartStringsQueue.async {
            ColdStartStrings.store(settings.flatMap(ColdStartStrings.init(settings:)), in: directory)
        }
    }

    private func launchApp(accountManager: AccountManager<TelegramAccountManagerTypes>, encryptionParameters: ValueBoxEncryptionParameters, appEncryption: AppEncryptionParameters) {
        #if DEBUG || LOOM_BENCH
        LaunchTimeline.mark("launchApp.begin")
        #endif
        armCrashMarker(folder: containerUrl)
        if let rootPath = containerUrl {
            Queue.concurrentBackgroundQueue().async {
                if !recordProfileDataFormat(rootPath: rootPath) {
                    Logger.shared.log("ProfileFormat", "could not record data format \(ProfileDataFormat.current)")
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: { [weak self] in
            self?.offerToRemoveOlderCopies()
        })
        if let rootPath = containerUrl {
            HiddenChatsCoordinator.shared.install(rootPath: rootPath, accountManager: accountManager, isPasscodeLocked: self.isPasscodeLocked)
        }
        
        
        clearUserDefaultsObject(forKeyPrefix: "dice_")
        
        self.appEncryption = appEncryption
        AIAssistantEncryptedStorage.configure(rootDirectory: URL(fileURLWithPath: containerUrl), key: encryptionParameters.key.data, previousKey: encryptionParameters.previous?.key.data)
        AIAssistantEncryptedStorage.setLocked(LocalAgentScreenLock.isCurrentSessionLocked)
        self.startDatabaseKeyRotationFinisher(encryptionParameters: encryptionParameters, appEncryption: appEncryption)
        
        let rootPath = containerUrl!
        let window = self.window!
        System.updateScaleFactor(window.backingScaleFactor)
                
        window.applyChrome(.standard)
        
        window.minSize = NSMakeSize(400, 550)
        
        let networkDisposable = MetaDisposable()
        
        
       
//
//        self.window.closeInterceptor = {
//            if !self.terminated {
//                self.currentContext?.bindings.rootNavigation().gotoEmpty(false)
//            }
//            return false
//        }
        
        let displayUpgrade:(Float?) -> Void = { progress in
            if let progress = progress {
                let existing = DatabaseUpgradeView.existing(in: self.window.contentView)
                let view = existing.flatMap { $0.isDismissing ? nil : $0 } ?? DatabaseUpgradeView(frame: self.window.bounds)
                view.setProgress(progress)
                self.window.contentView?.addSubview(view, positioned: .below, relativeTo: self.window.contentView?.subviews.first)
                self.window.makeKeyAndOrderFront(self)
                self.revealLaunchWindow()
            } else {
                DatabaseUpgradeView.existing(in: self.window.contentView)?.dismiss()
            }
        }
        
        
        let _ = (Signal<Void, NoError>.complete() |> deliverOnMainQueue).start(completed: {
            #if DEBUG || LOOM_BENCH
            LaunchTimeline.mark("launchApp.upgradeChecked")
            #endif
            armCrashMarker(folder: rootPath)
            
            
            let passcodeSignal: Signal<PostboxAccessChallengeData, NoError> = accountManager.transaction { transaction -> PostboxAccessChallengeData in
                transaction.getAccessChallengeData()
            }
            let initialThemeSignal: Signal<ThemePaletteSettings, NoError> = themeSettingsView(accountManager: accountManager) |> take(1)
            let localizationSignal: Signal<LocalizationSettings?, NoError> = accountManager.transaction { transaction -> LocalizationSettings? in
                transaction.getSharedData(SharedDataKeys.localizationSettings)?.get(LocalizationSettings.self)
            }
            let rawLaunchData: Signal<(PostboxAccessChallengeData, ThemePaletteSettings, LocalizationSettings?), NoError> = combineLatest(passcodeSignal, initialThemeSignal, localizationSignal)
            let migratedQueueData: Signal<(PostboxAccessChallengeData, ThemePaletteSettings, LocalizationSettings?), NoError> = rawLaunchData |> deliverOn(Queue(name: "LaunchPasscodeMigration"))
            let migratedData: Signal<(PostboxAccessChallengeData, ThemePaletteSettings, LocalizationSettings?, Bool), NoError> = migratedQueueData |> map { passcode, themeSettings, localization in
                let migratedPasscode = migrateLegacyAccountPasscode(passcode, encryption: appEncryption, migrated: { code in
                    if #available(macOS 10.15, *) {
                        Queue.concurrentDefaultQueue().async {
                            syncPasscodeCredential(code: code, verified: appEncryption)
                        }
                    }
                })
                return (passcode, themeSettings, localization, migratedPasscode)
            }
            let data: Signal<(PostboxAccessChallengeData, ThemePaletteSettings, LocalizationSettings?, Bool), NoError> = migratedData |> deliverOnMainQueue

            _ = data.start(next: { passcode, themeSettings, localization, migratedPasscode in
                self.finishLaunchApp(
                    accountManager: accountManager,
                    encryptionParameters: encryptionParameters,
                    appEncryption: appEncryption,
                    rootPath: rootPath,
                    window: window,
                    networkDisposable: networkDisposable,
                    displayUpgrade: displayUpgrade,
                    passcode: passcode,
                    themeSettings: themeSettings,
                    localization: localization,
                    migratedPasscode: migratedPasscode
                )
            })
        })
    }

    private func finishLaunchApp(
        accountManager: AccountManager<TelegramAccountManagerTypes>,
        encryptionParameters: ValueBoxEncryptionParameters,
        appEncryption: AppEncryptionParameters,
        rootPath: String,
        window: Window,
        networkDisposable: MetaDisposable,
        displayUpgrade: @escaping (Float?) -> Void,
        passcode: PostboxAccessChallengeData,
        themeSettings: ThemePaletteSettings,
        localization: LocalizationSettings?,
        migratedPasscode: Bool
    ) {
                #if DEBUG || LOOM_BENCH
                LaunchTimeline.mark("launchApp.settingsLoaded")
                #endif
                if migratedPasscode {
                    _ = accountManager.transaction {
                        if $0.getAccessChallengeData() == passcode {
                            $0.setAccessChallengeData(.plaintextPassword(value: ""))
                        }
                    }.start()
                }
                
                self.applyLaunchLocalization(localization, rootPath: rootPath)
                            
                telegramUpdateTheme(updateTheme(with: themeSettings), window: window, animated: false)
                #if DEBUG || LOOM_BENCH
                LaunchTimeline.mark("launchApp.themeApplied")
                #endif
                
                let basicTheme = Atomic<ThemePaletteSettings?>(value: themeSettings.withUpdatedPalette(theme.colors))
                let viewDidChangedAppearance: ValuePromise<Bool> = ValuePromise(true)
                let backingProperties: ValuePromise<CGFloat> = ValuePromise(System.backingScale, ignoreRepeated: true)
                
                
                let previousBackingScale: Atomic<CGFloat> = Atomic(value: System.backingScale)
                let themeInputs: Signal<(ThemePaletteSettings, CGFloat, ColorPalette), NoError> = combineLatest(queue: .mainQueue(), themeSettingsView(accountManager: accountManager), backingProperties.get(), systemThemeColorsSignal())
                let resolvedThemeInputs: Signal<(ThemePaletteSettings, CGFloat), NoError> = themeInputs |> map { settings, backingScale, systemColors in
                    let resolved = settings.palette.name == systemPalette.name ? settings.withUpdatedPalette(systemColors) : settings
                    return (resolved, backingScale)
                }
                let resourceThemeInputs: Signal<(ThemePaletteSettings, CGFloat), NoError> = resolvedThemeInputs |> deliverOn(resourcesQueue)
                let updatedThemeSignal: Signal<(theme: TelegramPresentationTheme, animated: Bool, chatStyleChanged: Bool)?, NoError> = resourceThemeInputs |> map { settings, backingScale in
                    let previous = basicTheme.swap(settings)
                    let previousScale = previousBackingScale.swap(backingScale)
                    let chatStyleChanged: Bool = previous?.bubbled != settings.bubbled
                    let paletteChanged: Bool = previous?.palette != settings.palette
                    let appearanceChanged: Bool = paletteChanged || chatStyleChanged || previous?.wallpaper != settings.wallpaper || previous?.fontSize != settings.fontSize
                    let extraChanged: Bool = previous?.cloudTheme != settings.cloudTheme || previous?.contentFilter != settings.contentFilter || previous?.fontFamily != settings.fontFamily || previousScale != backingScale
                    if appearanceChanged || extraChanged {
                        let filterOrFontChanged: Bool = previous != nil && (previous?.contentFilter != settings.contentFilter || previous?.fontFamily != settings.fontFamily)
                        let animated: Bool = (previous?.fontSize == settings.fontSize && paletteChanged) || chatStyleChanged || previous?.cloudTheme?.id != settings.cloudTheme?.id || previous?.palette.isDark != settings.palette.isDark || filterOrFontChanged
                        return (theme: updateTheme(with: settings, animated: animated, resolvedSystemPalette: settings.palette, scaleFactor: backingScale), animated: animated, chatStyleChanged: chatStyleChanged)
                    } else {
                        return nil
                    }
                }
                let signal: Signal<(theme: TelegramPresentationTheme, animated: Bool, chatStyleChanged: Bool)?, NoError> = updatedThemeSignal |> deliverOnMainQueue
                
                _ = signal.start(next: { updated in
                    if let (theme, animated, chatStyleChanged) = updated {
                        if self.contextValue == nil {
                            telegramUpdateTheme(theme, window: window, animated: animated, chatStyleChanged: chatStyleChanged)
                        } else {
                            self.enumerateApplicationContexts({ context in
                                telegramUpdateTheme(theme, window: context.context.window, animated: animated, chatStyleChanged: chatStyleChanged)
                                context.applyNewTheme()
                            })
                            self.enumerateExternalChatContexts({ context in
                                telegramUpdateTheme(theme, window: context.window, animated: animated, chatStyleChanged: chatStyleChanged)
                            })
                        }
                    }
                })
                
                NotificationCenter.default.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: window, queue: nil, using: { notification in
                    System.updateScaleFactor(window.backingScaleFactor)
                    backingProperties.set(window.backingScaleFactor)
                })
                
                let autoNightInner: Signal<(AutoNightThemePreferences, Void), NoError> = viewDidChangedAppearance.get() |> mapToSignal { _ -> Signal<(AutoNightThemePreferences, Void), NoError> in
                    return autoNightSettings(accountManager: accountManager) |> mapToSignal { preference -> Signal<(AutoNightThemePreferences, Void), NoError> in
                        if preference.schedule != nil || preference.systemBased {
                            let delayedTick: Signal<Void, NoError> = Signal<Void, NoError>.single(Void()) |> delay(60, queue: Queue.mainQueue())
                            let repeatedTick: Signal<Void, NoError> = delayedTick |> restart
                            let ticker: Signal<Void, NoError> = Signal<Void, NoError>.single(Void()) |> then(repeatedTick)
                            return combineLatest(.single(preference), ticker)
                        } else {
                            return .single((preference, Void()))
                        }
                    }
                }
                let autoNightSignal: Signal<(AutoNightThemePreferences, Void), NoError> = autoNightInner |> deliverOnMainQueue
                
                
                _ = combineLatest(autoNightSignal, additionalSettings(accountManager: accountManager)).start(next: { value1, value2 in
                    
                    let preference = value1.0
                    _ = value2.alwaysDarkMode
                    
                    var isEnabled: Bool
                    var isDark: Bool = false
                    

                    if let schedule = preference.schedule {
                        
                        isEnabled = true
                        
                        let nowTimestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
                        var now: time_t = time_t(nowTimestamp)
                        var timeinfoNow: tm = tm()
                        localtime_r(&now, &timeinfoNow)
                        let t = timeinfoNow.tm_hour * 60 * 60 + timeinfoNow.tm_min * 60 + timeinfoNow.tm_sec
                        
                        switch schedule {
                        case let .sunrise(latitude, longitude, _):
                            if latitude == 0 || longitude == 0 {
                                isEnabled = theme.colors.isDark
                            } else {
                                if let sunrise = EDSunriseSet(date: Date(), timezone: NSTimeZone.local, latitude: latitude, longitude: longitude) {
                                    let from = Int32(sunrise.sunset.timeIntervalSince1970 - sunrise.sunset.startOfDay.timeIntervalSince1970)
                                    let to = Int32(sunrise.sunrise.timeIntervalSince1970 - sunrise.sunrise.startOfDay.timeIntervalSince1970)
                                    isDark = to > from && t >= from && t <= to || to < from && (t >= from || t <= to)
                                } else {
                                    isDark = false
                                }
                            }
                        case let .timeSensitive(from, to):
                            let from = from * 60 * 60
                            let to = to * 60 * 60
                            isDark = to > from && t >= from && t < to || to < from && (t >= from || t < to)
                        }
                        
                    } else if preference.systemBased {
                        isEnabled = true
                        if #available(OSX 10.14, *) {
                            switch systemAppearance.name {
                            case NSAppearance.Name.aqua:
                                isDark = false
                            case NSAppearance.Name.darkAqua:
                                isDark = true
                            default:
                                isDark = false
                            }
                        } else {
                            isDark = false
                        }
                    } else {
                        isEnabled = false
                    }
                    
                    _ = updateThemeInteractivetly(accountManager: accountManager, f: { settings -> ThemePaletteSettings in
                        var settings = settings
                        if isEnabled {
                            settings = settings.withUpdatedToDefault(dark: isDark)
                            if isDark {
                                if let theme = preference.theme.cloud {
                                    settings = settings.withUpdatedCloudTheme(theme.cloud).withUpdatedPalette(theme.palette).updateWallpaper { current in
                                        return ThemeWallpaper(wallpaper: theme.wallpaper.wallpaper, associated: theme.wallpaper)
                                    }
                                } else {
                                    settings = settings.withUpdatedPalette(preference.theme.local.palette).withUpdatedCloudTheme(nil).installDefaultWallpaper().installDefaultAccent()
                                }
                            }
                        }
                        return settings
                    }).start()
                })
                
                
                let appliedLocalization = Atomic<AppliedLocalization>(value: .launch(localization))
                let storedLocalization = accountManager.sharedData(keys: [SharedDataKeys.localizationSettings]) |> map { view -> (PreferencesEntry, LocalizationEntryFingerprint)? in
                    guard let entry = view.entries[SharedDataKeys.localizationSettings] else {
                        return nil
                    }
                    return (entry, LocalizationEntryFingerprint(entry))
                }
                _ = (storedLocalization |> deliverOnMainQueue).start(next: { value in
                    guard let (entry, fingerprint) = value, !appliedLocalization.with({ $0.isStored(fingerprint) }), let settings = entry.get(LocalizationSettings.self) else {
                        return
                    }
                    if appliedLocalization.swap(.stored(fingerprint)).differs(from: settings) {
                        self.applyLaunchLocalization(settings, rootPath: rootPath)
                    }
                })
                
                
                let voipVersions = OngoingCallContext.versions(includeExperimental: true, includeReference: false).map { version, supportsVideo -> CallSessionManagerImplementationVersion in
                    CallSessionManagerImplementationVersion(version: version, supportsVideo: supportsVideo)
                }
            
                _ = Configuration.value(for: .source)
                
                
               
                
                let appData: Signal<Data?, NoError> = Signal { subscriber in
                    subscriber.putNext(ApiEnvironment.appData)
                    subscriber.putCompletion()
                    return EmptyDisposable
                } |> runOn(.concurrentBackgroundQueue())
                
                
                var useBetaFeatures: Bool = false
                #if BETA || DEBUG
                useBetaFeatures = false
                #endif
                
                let systemDeviceModel = deviceModelPretty()
                ApiEnvironment.systemDeviceModel = systemDeviceModel
                let networkArguments = NetworkInitializationArguments(apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash, languagesCategory: ApiEnvironment.language, appVersion: ApiEnvironment.version, voipMaxLayer: OngoingCallContext.maxLayer, voipVersions: voipVersions, appData: appData, externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in return .complete() }, autolockDeadine: .single(nil), encryptionProvider: OpenSSLEncryptionProvider(), deviceModelName: ApiEnvironment.customDeviceModel ?? systemDeviceModel, useBetaFeatures: useBetaFeatures, isICloudEnabled: false, networkEngineFactory: RustNetworkEngineFactory())
                
                let sharedContext = SharedAccountContext(accountManager: accountManager, networkArguments: networkArguments, rootPath: rootPath, encryptionParameters: encryptionParameters, appEncryption: appEncryption, displayUpgradeProgress: displayUpgrade)
                let focusPolicySource: any FocusFilterPolicySource
                let publishedCatalogAccounts = ValuePromise<Set<Int64>?>(nil, ignoreRepeated: true)
                if #available(macOS 13.0, *) {
                    let coordinator = FocusFilterCoordinator(sharedContext: sharedContext, makeRepository: { [logger = self.focusFilterLogger] in
                        let location = try FocusFilterStorageLocation.resolve(appGroupIdentifier: ApiEnvironment.group, buildSource: Configuration.value(for: .source))
                        return FocusFilterStore(location: location, onReadFailure: { error in
                            os_log("Unable to read Focus filter state: %{private}@", log: logger, type: .error, error.localizedDescription)
                        })
                    }, catalogPublished: { ids in
                        publishedCatalogAccounts.set(ids)
                    })
                    self.focusFilterCoordinator = coordinator
                    focusPolicySource = coordinator
                } else {
                    focusPolicySource = InactiveFocusFilterPolicySource()
                }
                let focusPolicies = Signal<FocusFilterPolicy, NoError> { subscriber in
                    let observation = focusPolicySource.observe { policy in
                        subscriber.putNext(policy)
                    }
                    return ActionDisposable { observation.invalidate() }
                }
                ChatListFocusHooks.install(.init(policies: { focusPolicies }))
                self.focusFilterWarningDisposable.set((focusPolicies
                    |> map { $0.isNotificationFilteringUnavailable }
                    |> distinctUntilChanged
                    |> deliverOnMainQueue).start(next: { [weak self, weak focusPolicySource] unavailable in
                    guard let self, let focusPolicySource else { return }
                    if unavailable {
                        self.showFocusFilterWarningIfNeeded(for: focusPolicySource)
                    } else {
                        self.didShowFocusFilterWarning = false
                    }
                }))
                
                #if DEBUG || LOOM_BENCH
                LaunchTimeline.mark("sharedContext.created")
                #endif
                self.hangKeybind(sharedContext)
                
                let deviceModel: Signal<String, NoError> = Signal { subscriber in
                    subscriber.putNext(ApiEnvironment.customDeviceModel ?? systemDeviceModel)
                    let observer = NotificationCenter.default.addObserver(forName: ApiEnvironment.deviceModelDidChange, object: nil, queue: nil, using: { _ in
                        subscriber.putNext(ApiEnvironment.customDeviceModel ?? systemDeviceModel)
                    })
                    return ActionDisposable {
                        NotificationCenter.default.removeObserver(observer)
                    }
                }
                _ = combineLatest(sharedContext.activeAccounts, deviceModel).start(next: { accounts, deviceModel in
                    #if DEBUG || LOOM_BENCH
                    LaunchTimeline.mark("sharedContext.activeAccounts")
                    #endif
                    for (_, account, _) in accounts.accounts {
                        updateDeviceModel(account.network, deviceModel)
                    }
                    if let auth = accounts.currentAuth {
                        updateDeviceModel(auth.network, deviceModel)
                    }
                })
                
                
              
                
                let rawAccounts = sharedContext.activeAccounts
                    |> map { _, accounts, _ -> [Account] in
                        return accounts.map({ $0.1 })
                }
                let _ = (sharedAccountInfos(accountManager: sharedContext.accountManager, accounts: rawAccounts)
                    |> deliverOn(Queue())).start(next: { infos in
                        storeAccountsData(rootPath: rootPath, accounts: infos)
                    })
                
                
                let notificationsBindings = SharedNotificationBindings(navigateToChat: { account, peerId in
                    if let contextValue =  self.accountContext(for: account.id) {
                        let navigation = contextValue.bindings.rootNavigation()
                        
                        if let controller = navigation.controller as? ChatController {
                            if controller.chatInteraction.peerId == peerId {
                                controller.scrollup()
                            } else {
                                confirmLockdownChat(context: contextValue, peerId: peerId) {
                                    navigation.push(ChatAdditionController(context: contextValue, chatLocation: .peer(peerId)))
                                }
                            }
                        } else {
                            confirmLockdownChat(context: contextValue, peerId: peerId) {
                                navigation.push(ChatController(context: contextValue, chatLocation: .peer(peerId)))
                            }
                        }
                        NSApp.activate(ignoringOtherApps: true)
                        contextValue.window.deminiaturize(nil)
                    } else {
                        sharedContext.switchToAccount(id: account.id, action: .chat(peerId, necessary: true))
                        NSApp.activate(ignoringOtherApps: true)
                        window.deminiaturize(nil)
                    }
                }, navigateToThread: { account, threadId, fromId, threadData in
                    if let contextValue =  self.accountContext(for: account.id) {
                        let pushController: (ChatLocation, ChatMode, MessageId?, Atomic<ChatLocationContextHolder?>, Bool) -> Void = { chatLocation, mode, messageId, contextHolder, addition in
                            confirmLockdownChatNavigation(context: contextValue, peerId: chatLocation.peerId) {
                                let navigation = contextValue.bindings.rootNavigation()
                                let controller: ChatController
                                if addition {
                                    controller = ChatAdditionController(context: contextValue, chatLocation: chatLocation, mode: mode, focusTarget: .init(messageId: messageId), initialAction: nil, chatLocationContextHolder: contextHolder)
                                } else {
                                    controller = ChatController(context: contextValue, chatLocation: chatLocation, mode: mode, focusTarget: .init(messageId: messageId), initialAction: nil, chatLocationContextHolder: contextHolder)
                                }
                                navigation.push(controller)
                            }
                        }
                        
                        let navigation = contextValue.bindings.rootNavigation()
                        
                        let currentInChat = navigation.controller is ChatController
                        let controller = navigation.controller as? ChatController
                        
                        if controller?.chatLocation.peerId == threadId.peerId,  controller?.chatLocation.threadMsgId == threadId {
                            controller?.scrollup()
                        } else {
                            
                            if let _ = threadData {
                                
                                _ = (ForumUI.openTopic(Int64(threadId.id), peerId: threadId.peerId, context: contextValue) |> take(1)).start()
                            } else if let fromId = fromId {
                                let signal:Signal<ThreadInfo, FetchChannelReplyThreadMessageError> = fetchAndPreloadReplyThreadInfo(context: contextValue, subject: .channelPost(threadId))
                                
                                _ = showModalProgress(signal: signal |> take(1), for: contextValue.window).start(next: { result in
                                    let chatLocation: ChatLocation = .thread(result.message)
                                    
                                    let updatedMode: ReplyThreadMode
                                    if result.isChannelPost {
                                        updatedMode = .comments(origin: fromId)
                                    } else {
                                        updatedMode = .replies(origin: fromId)
                                    }
                                    pushController(chatLocation, .thread(mode: updatedMode), fromId, result.contextHolder, currentInChat)
                                    
                                }, error: { error in
                                    
                                })
                            }
                        }
                        NSApp.activate(ignoringOtherApps: true)
                        contextValue.window.deminiaturize(nil)
                    } else {
                        sharedContext.switchToAccount(id: account.id, action: .thread(threadId, fromId, threadData, necessary: true))
                        NSApp.activate(ignoringOtherApps: true)
                        window.deminiaturize(nil)
                    }
                }, navigateToStory: { account, peerId in
                    if let contextValue = self.accountContext(for: account.id) {
                        closeAllModals(window: contextValue.window)
                        contextValue.window.makeKeyAndOrderFront(nil)
                        NSApp.activate(ignoringOtherApps: true)
                        contextValue.window.deminiaturize(nil)
                        StoryModalController.ShowStories(context: contextValue, isHidden: false, initialId: StoryInitialIndex(peerId: peerId, id: nil, messageId: nil, takeControl: nil), singlePeer: true)
                    } else {
                        sharedContext.switchToAccount(id: account.id, action: .story(peerId))
                        NSApp.activate(ignoringOtherApps: true)
                        window.deminiaturize(nil)
                    }
                }, applyMaxReadIndexInteractively: { index in
                    if let context = self.contextValue?.context {
                        _ = context.engine.messages.applyMaxReadIndexInteractively(index: index).start()
                    }

                })
                
                let sharedNotificationManager = SharedNotificationManager(activeAccounts: sharedContext.activeAccounts |> map { ($0.0, $0.1.map { ($0.0, $0.1) }) }, accountManager: accountManager, bindings: notificationsBindings, focusPolicySource: focusPolicySource, initialUnlockVerified: true, publishedCatalogAccounts: publishedCatalogAccounts.get(), catalogAccessUpdated: { [weak self] isUnlocked in
                    self?.updateFocusCatalogAccess(isUnlocked: isUnlocked)
                })
                let sharedWakeupManager = SharedWakeupManager(sharedContext: sharedContext, inForeground: self.presentAccountStatus.get())
                let sharedApplicationContext = SharedApplicationContext(sharedContext: sharedContext, notificationManager: sharedNotificationManager, sharedWakeupManager: sharedWakeupManager)
                
                self.sharedApplicationContextValue = sharedApplicationContext
                
                self.supportAccountContextValue = .init(applicationContext: sharedApplicationContext)
                
                
                self.sharedContextPromise.set(accountManager.transaction { transaction -> (SharedApplicationContext, LoggingSettings) in
                    return (sharedApplicationContext, transaction.getSharedData(SharedDataKeys.loggingSettings)?.get(LoggingSettings.self) ?? LoggingSettings.defaultSettings)
                }
                |> mapToSignal { sharedApplicationContext, loggingSettings -> Signal<SharedApplicationContext, NoError> in
                    #if BETA || ALPHA
                    Logger.shared.logToFile = true
                    #else
                    Logger.shared.logToFile = loggingSettings.logToFile
                    #endif
                    Logger.shared.logToConsole = false//loggingSettings.logToConsole
                    Logger.shared.redactSensitiveData = true//loggingSettings.redactSensitiveData
                    return .single(sharedApplicationContext)
                })
                
                self.context.set(self.makeAuthorizedContextSignal(sharedContext: sharedContext, window: window))
                self.authContext.set(self.makeUnauthorizedContextSignal(window: window))
                
                
                
                
                let readyContextSignal: Signal<AuthorizedApplicationContext?, NoError> = self.context.get() |> mapToSignal { context -> Signal<AuthorizedApplicationContext?, NoError> in
                    if let context = context {
                        return context.ready |> map { [weak context] _ in
                            return context
                        }
                    } else {
                        return .single(nil)
                    }
                }
                let mainReadyContextSignal: Signal<AuthorizedApplicationContext?, NoError> = readyContextSignal |> deliverOnMainQueue
                _ = mainReadyContextSignal.start(next: { context in
                        assert(Queue.mainQueue().isCurrent())
                        #if DEBUG || LOOM_BENCH
                        LaunchTimeline.mark("context.ready")
                        #endif
                        
                        if let contextValue = self.contextValue {
                            LocalAgentActionService.shared.stop()
                            contextValue.context.isCurrent = false
                            contextValue.rootView.removeFromSuperview()
                        }
                        
                        DatabaseUpgradeView.existing(in: self.window.contentView)?.dismiss()
                        
                        self.coldStartLock?.close()
                        closeAllPopovers(for: window)
                        
                        self.contextValue = context
                        if context == nil {
                            deactivateFloatingAssistant()
                        }
                                                
                        if let context = context {
                            context.context.isCurrent = true
                            LocalAgentActionService.shared.start(context: context.context)
                            activateAIAssistant(context: context.context)
                            context.applyNewTheme()
                            self.window.contentView?.addSubview(context.rootView, positioned: .below, relativeTo: self.window.contentView?.subviews.first)
                            #if DEBUG || LOOM_BENCH
                            LaunchTimeline.mark("context.rootViewAdded")
                            #endif
                            context.runLaunchAction()
                            #if DEBUG
                            GifPanelLab.startIfRequested(context: context.context, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            ScreenCaptureLab.startIfRequested(outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            CallVideoLab.startIfRequested(outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            PeerCallLab.startIfRequested(context: context.context, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            VideoPlayerLab.startIfRequested(context: context.context, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            GalleryReleaseLab.startIfRequested(context: context.context, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            ChatNavigationLab.startIfRequested(context: context.context, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            ChatReadingMotionLab.startIfRequested(context: context.context, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            MediaUtilsGoldenLab.startIfRequested(outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            MessageTextGoldenLab.startIfRequested(account: context.context.account, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            ChatMessageTextGoldenLab.startIfRequested(context: context.context, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            AppLabs.startAccountParityIfRequested(context: context.context)
                            PerfLabViewCensusLab.startIfRequested(window: self.window, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"), screens: [
                                .init("chats", open: { context.context.bindings.mainViewController.showChatList() }),
                                .init("settings", open: { context.context.bindings.mainViewController.showPreferences() }),
                                .init("calls", open: { context.context.bindings.mainViewController.showCalls() }),
                                .init("edit-profile", open: {
                                    LoomScreens.open("settings.editAccountInfo", context: context.context, presentation: .push)
                                }),
                                .init("peer-info", open: {
                                    let accountContext = context.context
                                    _ = (accountContext.account.postbox.loadedPeerWithId(accountContext.peerId) |> deliverOnMainQueue).start(next: { peer in
                                        accountContext.bindings.rootNavigation().push(PeerInfoController(context: accountContext, peer: peer))
                                    })
                                }),
                                .init("peer-gifts", open: { [weak self] in
                                    let accountContext = context.context
                                    _ = (accountContext.account.postbox.loadedPeerWithId(accountContext.peerId) |> deliverOnMainQueue).start(next: { peer in
                                        accountContext.bindings.rootNavigation().push(PeerInfoController(context: accountContext, peer: peer))
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                            if let root = self?.window.contentView {
                                                PerfLabViewCensus.scrollToBottom(root, minX: 0.3)
                                            }
                                        }
                                    })
                                })
                            ])
                            NetworkLab.startIfRequested(context: context.context, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            StoryMorphLab.startIfRequested(context: context.context, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            ChatListStoriesLab.startIfRequested(context: context.context, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            AppLabs.startPerformanceIfRequested(context: context.context, outputDirectory: URL(fileURLWithPath: self.containerUrl).appendingPathComponent("perf-lab"))
                            #endif
                            if let executeUrlAfterLogin = self.executeUrlAfterLogin {
                                self.executeUrlAfterLogin = nil
                                execute(inapp: inApp(for: executeUrlAfterLogin.nsstring, context: context.context))
                            }
                            #if !APP_STORE
                            let netPrefs: Signal<PreferencesView, NoError> = context.context.account.postbox.preferencesView(keys: [PreferencesKeys.networkSettings])
                            let delayedNetPrefs: Signal<PreferencesView, NoError> = netPrefs |> delay(5.0, queue: Queue.mainQueue())
                            let mainNetPrefs: Signal<PreferencesView, NoError> = delayedNetPrefs |> deliverOnMainQueue
                            networkDisposable.set(mainNetPrefs.start(next: { settings in
                                let settings = settings.values[PreferencesKeys.networkSettings]?.get(NetworkSettings.self)
                                
                                let applicationUpdateUrlPrefix: String?
                                if let prefix = settings?.applicationUpdateUrlPrefix {
                                    if prefix.range(of: "://") == nil {
                                        applicationUpdateUrlPrefix = "https://" + prefix
                                    } else {
                                        applicationUpdateUrlPrefix = prefix
                                    }
                                } else {
                                    applicationUpdateUrlPrefix = nil
                                }
                                setAppUpdaterBaseDomain(applicationUpdateUrlPrefix)
                                #if STABLE || BETA || DEBUG
                                updater_resetWithUpdaterSource(.internal(context: context.context))
                                #else
                                updater_resetWithUpdaterSource(.external(context: context.context))
                                #endif
                                
                            }))
                            #endif
                            
                            let unlockedWithPasscode = self.coldStartUnlockedWithPasscode.swap(false)
                            if let url = AppDelegate.eventProcessed {
                                self.processURL(url, receivedWhileLocked: unlockedWithPasscode)
                            }
                            if let action = AppDelegate.spotlightAction {
                                self.processSpotlightAction(action)
                            }
                            
                            if !self.window.isKeyWindow {
                                self.window.makeKeyAndOrderFront(self)
                            }
                            self.window.deminiaturize(self)
                            NSApp.activate(ignoringOtherApps: true)
                            DispatchQueue.main.async {
                                self.revealLaunchWindow()
                            }
                            #if DEBUG || LOOM_BENCH
                            LaunchTimeline.mark("context.applied")
                            #endif

                            self.showFocusFilterWarningIfNeeded(for: focusPolicySource)
                             
                            
                        }
                    })
                
                
                var presentAuthAnimated: Bool = false
                
                let authContextReadyDisposable = MetaDisposable()
                
                _ = (self.authContext.get()
                    |> deliverOnMainQueue).start(next: { context in
                        
                        DatabaseUpgradeView.existing(in: self.window.contentView)?.dismiss()
                        
                        if let authContextValue = self.authContextValue {
                            authContextValue.account.shouldBeServiceTaskMaster.set(.single(.never))
                            authContextValue.modal.close()
                        }
                        self.authContextValue = context
                        if let context = context {
                            let isReady: Signal<Bool, NoError> = .single(true)
                            let filteredReady: Signal<Bool, NoError> = isReady |> filter { $0 }
                            let firstReady: Signal<Bool, NoError> = filteredReady |> take(1)
                            let mainReady: Signal<Bool, NoError> = firstReady |> deliverOnMainQueue
                            authContextReadyDisposable.set(mainReady.start(next: { _ in
                                    
                                    window.makeKeyAndOrderFront(nil)
                                    showModal(with: context.modal, for: window, animated: presentAuthAnimated)
                                    self.revealLaunchWindow()
                                    
                                    #if !APP_STORE
                                    let netPrefs: Signal<PreferencesView, NoError> = context.account.postbox.preferencesView(keys: [PreferencesKeys.networkSettings])
                                    let delayedNetPrefs: Signal<PreferencesView, NoError> = netPrefs |> delay(5.0, queue: Queue.mainQueue())
                                    let mainNetPrefs: Signal<PreferencesView, NoError> = delayedNetPrefs |> deliverOnMainQueue
                                    networkDisposable.set(mainNetPrefs.start(next: { settings in
                                        let settings = settings.values[PreferencesKeys.networkSettings]?.get(NetworkSettings.self)
                                        
                                        let applicationUpdateUrlPrefix: String?
                                        if let prefix = settings?.applicationUpdateUrlPrefix {
                                            if prefix.range(of: "://") == nil {
                                                applicationUpdateUrlPrefix = "https://" + prefix
                                            } else {
                                                applicationUpdateUrlPrefix = prefix
                                            }
                                        } else {
                                            applicationUpdateUrlPrefix = nil
                                        }
                                        setAppUpdaterBaseDomain(applicationUpdateUrlPrefix)
                                        #if STABLE
                                        if let context = self.contextValue?.context {
                                            updater_resetWithUpdaterSource(.internal(context: context))
                                        } else {
                                            updater_resetWithUpdaterSource(.external(context: nil))
                                        }
                                        #else
                                        updater_resetWithUpdaterSource(.external(context: self.contextValue?.context))
                                        #endif
                                        
                                    }))
                                    #endif
                                    
                                    
                                }))
                        } else {
                            presentAuthAnimated = true
                            authContextReadyDisposable.set(nil)
                        }
                    })
                
                
                
                
                
                //
                
                
                if #available(OSX 10.14, *) {
                    DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: nil, using: { _ in
                        delay(0.1, closure: {
                            forceUpdateStatusBarIconByDockTile(sharedContext: sharedContext)
                            viewDidChangedAppearance.set(true)
                        })
                    })
                    
                    (window.contentView as? View)?.viewDidChangedEffectiveAppearance = {
                        viewDidChangedAppearance.set(true)
                    }
                }
                
                NotificationCenter.default.addObserver(self, selector: #selector(self.windiwDidChangeBackingProperties), name: NSWindow.didChangeBackingPropertiesNotification, object: window)
                
                self.window.contentView?.wantsLayer = true
                
                sharedWakeupManager.onSleepValueUpdated = { value in
                    self.updatePeerPresence()
                }
                sharedContext.updateStatusBarLock(sharedNotificationManager.isLocked)
                sharedNotificationManager.didUpdateLocked = { value in
                    self.updatePeerPresence()
                    sharedContext.updateStatusBarLock(value.isLocked)
                }
                
                self.timer = SwiftSignalKit.Timer(timeout: 5, repeat: true, completion: {
                    self.updatePeerPresence()
                }, queue: .mainQueue())
                self.timer?.start()
    }

    private func makeAuthorizedContextSignal(sharedContext: SharedAccountContext, window: Window) -> Signal<AuthorizedApplicationContext?, NoError> {
        let onMain: Signal<SharedApplicationContext, NoError> = self.sharedContextPromise.get() |> deliverOnMainQueue
        return onMain |> mapToSignal { sharedApplicationContext -> Signal<AuthorizedApplicationContext?, NoError> in
            let primarySignal: Signal<(Account?, LaunchSettings?), NoError> = sharedApplicationContext.sharedContext.activeAccounts |> mapToSignal { primary, _, _ -> Signal<(Account?, LaunchSettings?), NoError> in
                .single((primary, nil))
            }
            let distinctPrimary: Signal<(Account?, LaunchSettings?), NoError> = primarySignal |> distinctUntilChanged(isEqual: { lhs, rhs in
                lhs.0 === rhs.0
            })
            let withInitialData: Signal<(Account?, LaunchSettings?, AccountContextInitialData?), NoError> = distinctPrimary |> mapToSignal { account, _ -> Signal<(Account?, LaunchSettings?, AccountContextInitialData?), NoError> in
                if let account = account {
                    let action = sharedContext.getLaunchActionOnce(for: account.id)
                    return account.postbox.transaction { transaction -> (Account?, LaunchSettings?, AccountContextInitialData?) in
                        let settings: LaunchSettings?
                        if let action = action {
                            settings = LaunchSettings(applyText: nil, previousText: nil, navigation: action)
                        } else {
                            settings = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.launchSettings)?.get(LaunchSettings.self)
                        }
                        return (account, settings, AccountContextInitialData.read(transaction, peerId: account.peerId))
                    }
                } else {
                    return .single((nil, nil, nil))
                }
            }
            let withFolders: Signal<(Account?, LaunchSettings?, ChatListFolders?, AccountContextInitialData?), NoError> = withInitialData |> mapToSignal { account, settings, initialData -> Signal<(Account?, LaunchSettings?, ChatListFolders?, AccountContextInitialData?), NoError> in
                if let account = account {
                    let filtersSignal: Signal<ChatListFolders, NoError> = chatListFilterPreferences(engine: TelegramEngine(account: account)) |> take(1)
                    return filtersSignal |> map { folders in
                        (account, settings, folders, initialData)
                    }
                } else {
                    return .single((account, settings, nil, initialData))
                }
            }
            let mainWithFolders: Signal<(Account?, LaunchSettings?, ChatListFolders?, AccountContextInitialData?), NoError> = withFolders |> deliverOnMainQueue
            return mainWithFolders |> map { account, settings, folders, initialData -> AuthorizedApplicationContext? in
                if let account = account {
                    #if DEBUG || LOOM_BENCH
                    LaunchTimeline.mark("context.creating")
                    #endif
                    let context = AccountContext(sharedContext: sharedApplicationContext.sharedContext, window: window, account: account, initialData: initialData)
                    #if DEBUG || LOOM_BENCH
                    LaunchTimeline.mark("context.accountContextCreated")
                    #endif
                    let applicationContext = AuthorizedApplicationContext(window: window, context: context, launchSettings: settings ?? LaunchSettings.defaultSettings, callSession: sharedContext.getCrossAccountCallSession(), groupCallContext: sharedContext.getCrossAccountGroupCall(), inlinePlayerContext: sharedContext.getCrossInlinePlayer(), folders: folders)
                    #if DEBUG || LOOM_BENCH
                    LaunchTimeline.mark("context.created")
                    #endif
                    return applicationContext
                } else {
                    return nil
                }
            }
        }
    }

    private func makeUnauthorizedContextSignal(window: Window) -> Signal<UnauthorizedApplicationContext?, NoError> {
        typealias PhoneNumberEntry = (String, AccountRecordId, Bool)
        typealias AuthAccountPhones = (UnauthorizedAccount, (PhoneNumberEntry?, [PhoneNumberEntry]))
        let onMain: Signal<SharedApplicationContext, NoError> = self.sharedContextPromise.get() |> deliverOnMainQueue
        return onMain |> mapToSignal { sharedApplicationContext -> Signal<UnauthorizedApplicationContext?, NoError> in
            let authSignal: Signal<(Account?, UnauthorizedAccount, [Account])?, NoError> = sharedApplicationContext.sharedContext.activeAccounts |> map { primary, accounts, auth -> (Account?, UnauthorizedAccount, [Account])? in
                if let auth = auth {
                    return (primary, auth, Array(accounts.map({ $0.1 })))
                } else {
                    return nil
                }
            }
            let distinctAuth: Signal<(Account?, UnauthorizedAccount, [Account])?, NoError> = authSignal |> distinctUntilChanged(isEqual: { lhs, rhs in
                lhs?.1 === rhs?.1
            })
            let withPhones: Signal<AuthAccountPhones?, NoError> = distinctAuth |> mapToSignal { authAndAccounts -> Signal<AuthAccountPhones?, NoError> in
                if let (primary, auth, accounts) = authAndAccounts {
                    let phoneSignals: [Signal<(AccountRecordId, String, Bool)?, NoError>] = accounts.map { account -> Signal<(AccountRecordId, String, Bool)?, NoError> in
                        return account.postbox.transaction { transaction -> (AccountRecordId, String, Bool)? in
                            if let phone = (transaction.getPeer(account.peerId) as? TelegramUser)?.phone {
                                return (account.id, phone, account.testingEnvironment)
                            } else {
                                return nil
                            }
                        }
                    }
                    let phoneNumbers: Signal<[(AccountRecordId, String, Bool)?], NoError> = combineLatest(phoneSignals)
                    return phoneNumbers |> map { phoneNumbers -> AuthAccountPhones? in
                        var primaryNumber: PhoneNumberEntry?
                        if let primary = primary {
                            for idAndNumber in phoneNumbers {
                                if let (id, number, testingEnvironment) = idAndNumber, id == primary.id {
                                    primaryNumber = (number, id, testingEnvironment)
                                    break
                                }
                            }
                        }
                        var otherNumbers: [PhoneNumberEntry] = []
                        for item in phoneNumbers {
                            if let (id, number, testingEnvironment) = item {
                                otherNumbers.append((number, id, testingEnvironment))
                            }
                        }
                        return (auth, (primaryNumber, otherNumbers))
                    }
                } else {
                    return .single(nil)
                }
            }
            let mainWithPhones: Signal<AuthAccountPhones?, NoError> = withPhones |> deliverOnMainQueue
            return mainWithPhones |> mapToSignal { accountAndSettings -> Signal<UnauthorizedApplicationContext?, NoError> in
                if let accountAndSettings = accountAndSettings {
                    #if DEBUG
                    AppLabs.startMediaImagesIfRequested(postbox: accountAndSettings.0.postbox)
                    #endif
                    return .single(UnauthorizedApplicationContext(window: window, sharedContext: sharedApplicationContext.sharedContext, account: accountAndSettings.0, otherAccountPhoneNumbers: accountAndSettings.1))
                } else {
                    return .single(nil)
                }
            }
        }
    }

    func openAccountInNewWindow(_ account: Account) {
        supportAccountContextValue?.open(account: account)
    }
    
    func openPeerInNewWindow(peerId: PeerId, parent: AccountContext) {
        supportAccountContextValue?.openChat(peerId: peerId, parent: parent)
    }
    
    
    private func updatePeerPresence() {
        if let sharedApplicationContextValue = sharedApplicationContextValue {
            let isOnline = NSApp.isActive && NSApp.isRunning && !NSApp.isHidden && !sharedApplicationContextValue.sharedWakeupManager.isSleeping && !sharedApplicationContextValue.notificationManager._lockedValue.screenLock && !sharedApplicationContextValue.notificationManager._lockedValue.passcodeLock && SystemIdleTime() < 30
            
            
            presentAccountStatus.set(.single(isOnline) |> then(.single(isOnline) |> delay(50, queue: Queue.concurrentBackgroundQueue())) |> restart)
        }
    }
    
    @objc public func windiwDidChangeBackingProperties() {
        System.updateScaleFactor(window.backingScaleFactor)
    }
    
    func playSound(_ path: String) {
        if let context = self.contextValue?.context {
            SoundEffectPlay.play(postbox: context.account.postbox, path: path, volume: 0.7)
        }
    }


    @IBAction func checkForUpdates(_ sender: Any) {
        #if !APP_STORE
            if let controller = AppUpdateViewController(modal: true) as? ModalViewController {
                showModal(with: controller, for: window)
            }
            #if STABLE
                if let context = self.contextValue?.context {
                    updater_resetWithUpdaterSource(.internal(context: context))
                } else {
                    updater_resetWithUpdaterSource(.external(context: nil))
                }
            #else
                updater_resetWithUpdaterSource(.external(context: self.contextValue?.context))
            #endif
        #endif
    }
    
    override func awakeFromNib() {
        #if APP_STORE
        if let menu = NSApp.mainMenu?.item(at: 0)?.submenu, let sparkleItem = menu.item(withTag: 1000) {
            menu.removeItem(sparkleItem)
        }
        #endif
        installServicesMenu()
    }

    private func installServicesMenu() {
        guard NSApp.servicesMenu == nil, let menu = NSApp.mainMenu?.item(at: 0)?.submenu, let index = menu.items.firstIndex(where: { $0.action == #selector(showQuickSwitcher(_:)) }) else {
            return
        }
        let servicesMenu = NSMenu(title: L.app.menuServices)
        let servicesItem = NSMenuItem(title: L.app.menuServices, action: nil, keyEquivalent: "")
        servicesItem.submenu = servicesMenu
        menu.insertItem(servicesItem, at: index)
        menu.insertItem(.separator(), at: index + 1)
        NSApp.servicesMenu = servicesMenu
    }
    
    
    @objc func checkUpdates() {
        #if !APP_STORE
        if let controller = AppUpdateViewController(modal: true) as? ModalViewController {
            showModal(with: controller, for: window)
        }
        #endif
    }
    
    
    
    private func setupLogger(containerPath: String) {
        MTLogSetEnabled(UserDefaults.standard.bool(forKey: "enablelogs"))

        let logger = Logger(rootPath: containerPath, basePath: containerPath + "/logs")
        logger.logToConsole = false
        logger.logToFile = UserDefaults.standard.bool(forKey: "enablelogs")
        
        #if DEBUG
            MTLogSetEnabled(true)
            logger.logToConsole = false
            logger.logToFile = true
        #endif
        
        Logger.setSharedLogger(logger)
        #if DEBUG
        LaunchTimelineRecorder.loggerReady = true
        #endif
        isolatedServiceLoggerReady()
    }
    
    static private(set) var previousRunCrashed = false

    private func applyLeanSyncCoreDefault(accountManager: AccountManager<TelegramAccountManagerTypes>) {
        let marker = "leanSyncCoreDefaultApplied"
        guard !UserDefaults.standard.bool(forKey: marker) else { return }
        UserDefaults.standard.set(true, forKey: marker)
        _ = updateLeanSyncCoreSettings(accountManager: accountManager, { current in
            current.useLeanSyncCore == nil ? LeanSyncCoreSettings(useLeanSyncCore: true) : current
        }).startStandalone()
    }

    private func recoverFromCrashOnLaunchIfNeeded(containerPath: String) {
        let marker = readCrashMarker(folder: containerPath)
        AppDelegate.previousRunCrashed = marker != nil
        self.rustEngineCrash = marker?.crashedRun(onThread: rustEngineOwnsThread(named:), orQueue: rustEngineOwnsQueue(label:))
        clearCrashMarker(folder: containerPath)
        guard let marker = marker else {
            return
        }
        Logger.shared.log("CrashRecovery", "the previous run crashed: signal \(marker.signal) after \(marker.elapsed) s, build \(marker.bundleVersion ?? "unknown"), queue \(marker.queueLabel ?? "unknown"), thread \(marker.threadName ?? "unnamed")")
        guard marker.isInstantCrash else {
            return
        }
        Logger.shared.log("CrashRecovery", "crashed on the previous launch, showing recovery")
        disarmCrashMarker()
        let result = runCrashRecovery(update: crashRecoveryUpdate())
        Logger.shared.log("CrashRecovery", "result: \(result)")
        if result == .resetLocalData {
            try? FileManager.default.removeItem(atPath: containerPath)
            try? FileManager.default.createDirectory(atPath: containerPath, withIntermediateDirectories: true, attributes: nil)
            setupLogger(containerPath: containerPath)
            Logger.shared.log("CrashRecovery", "local data was reset")
        }
        armCrashMarker(folder: containerPath)
    }
    
    private func crashRecoveryUpdate() -> CrashRecoveryUpdate {
        #if APP_STORE
        return .appStore
        #elseif GITHUB || DEBUG
        return .website
        #else
        return .updater(crashRecoveryUpdater())
        #endif
    }
    
    private static var eventProcessed: String? = nil
    private static var spotlightAction: SpotlightIdentifier? = nil

    @objc func handleURLEvent(_ event:NSAppleEventDescriptor, with replyEvent:NSAppleEventDescriptor) {
        let url = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue
        processURL(url)
    }
    
    func deferUntilPasscodeUnlock(_ action: @escaping () -> Void) -> Bool {
        return self.sharedApplicationContextValue?.notificationManager.deferUntilPasscodeUnlock(action) ?? false
    }

    private func processURL(_ url: String?, receivedWhileLocked: Bool = false) {
        AppDelegate.eventProcessed = url
        
        if let url = AppDelegate.eventProcessed {
            NSApp.activate(ignoringOtherApps: true)
            self.window.deminiaturize(self)
            if self.deferUntilPasscodeUnlock({ [weak self] in self?.processURL(url, receivedWhileLocked: true) }) {
                AppDelegate.eventProcessed = nil
                return
            }
            if let context = self.contextValue?.context {
                AppDelegate.eventProcessed = nil
                if TelegramLoomPlugins.link(url, context: context) { return }
                if context.appConfiguration.getGeneralValue("dev", orElse: 0) == 1,
                   let components = URLComponents(string: url), components.scheme == "tg", components.host == "voxelclash",
                   let gameLink = components.queryItems?.first(where: { $0.name == "url" })?.value,
                   let gameURL = URL(string: gameLink), gameURL.scheme == "https", gameURL.host == "voxel-clash-production.up.railway.app",
                   let chat = HTMLDemoCatalog.chat("html-voxel-clash") {
                    confirmLockdownCategory(for: context.window, category: .miniApps, scope: .extended, title: L.lockdown.confirmOpenGameTitle, information: gameLink, action: L.lockdown.confirmOpenGame, blockedInformation: L.lockdown.blockedMiniApps) { confirmed in
                        guard confirmed else { return }
                        let contents = HTMLDemoChatContents.reusing(chat: chat, accountPeerId: context.peerId, accountName: (context.myPeer as? TelegramUser)?.firstName ?? "You")
                        contents.openGameLink(gameLink)
                        contents.openExternalLink = { link in
                            guard let url = URL(string: link), url.scheme == "https" else { return }
                            confirmLockdownCategory(for: context.window, category: .links, scope: .extended, title: L.inApp.linksOpenLinkTitle, information: link, action: L.inApp.linksOpenLink, blockedInformation: L.lockdown.blockedLinks) { confirmed in
                                if confirmed { NSWorkspace.shared.open(url) }
                            }
                        }
                        context.bindings.rootNavigation().push(ChatAdditionController(context: context, chatLocation: .peer(context.peerId), mode: .customChatContents(contents: contents)), true)
                    }
                    return
                }
                
                let link = inApp(for: url as NSString, context: context, openInfo: { (peerId, isChat, postId, action) in
                    var action = action
                    if receivedWhileLocked, case let .start(parameter, _)? = action {
                        action = .start(parameter: parameter, behavior: .interactive)
                    }
                    let initialAction = action
                    confirmLockdownChat(context: context, peerId: peerId) {
                        context.bindings.rootNavigation().push(ChatController(context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: postId), initialAction: initialAction), true)
                    }
                }, applyProxy: { proxy in
                    applyExternalProxy(proxy, accountManager: context.sharedContext.accountManager)
                })
                execute(inapp: link, isExternal: true)
            } else if let authContext = self.authContextValue {
                let settings = proxySettings(from: url)
                if settings.1 {
                    AppDelegate.eventProcessed = nil
                    if let proxy = settings.0 {
                        applyExternalProxy(proxy, accountManager: authContext.sharedContext.accountManager)
                    } else {
                        _ = updateProxySettingsInteractively(accountManager: authContext.sharedContext.accountManager, { current -> ProxySettings in
                            return current.withUpdatedActiveServer(nil)
                        }).start()
                    }
                }
                
                if url.range(of: legacyPassportUsername) != nil || url.range(of: "tg://passport") != nil {
                    alert(for: mainWindow, info: L.secureId.loginText)
                    self.executeUrlAfterLogin = url
                }
            }
        }
    }
    
    private func hangKeybind(_ sharedContext: SharedAccountContext) {
        let signal = combineLatest(queue: .mainQueue(), voiceCallSettings(sharedContext.accountManager), sharedContext.groupCallContext)
        
        _ = signal.start(next: { settings, activeCall in
            if let pushToTalk = settings.pushToTalk, let _ = activeCall {
                self.window.isPushToTalkEquaivalent = { event in
                    if !pushToTalk.modifierFlags.isEmpty, pushToTalk.keyCodes.contains(event.keyCode) {
                        for modifier in pushToTalk.modifierFlags {
                            if modifier.flag == event.modifierFlags.rawValue {
                                return true
                            }
                        }
                    }
                    return false
                }
            } else {
                self.window.isPushToTalkEquaivalent = nil
            }
            
        })

        
        
    }
    
    
    
    
    func window(_ window: NSWindow, willPositionSheet sheet: NSWindow, using rect: NSRect) -> NSRect {
        var rect = rect
        rect.origin.y -= 22
        return rect;
    }
    
    private func showFocusFilterWarningIfNeeded(for source: any FocusFilterPolicySource) {
        guard contextValue != nil, source.policy.isNotificationFilteringUnavailable, !didShowFocusFilterWarning else { return }
        didShowFocusFilterWarning = true
        guard !focusFilterWarningIsVisible else { return }
        focusFilterWarningIsVisible = true
        let warning = focusFilterConfigurationWarning()
        alert(for: window, header: warning.title, info: warning.message, onDeinit: { [weak self] in
            self?.focusFilterWarningIsVisible = false
        })
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if #available(macOS 13.0, *) {
            focusFilterCoordinator?.refresh()
            refreshFocusCatalogAccess()
        }
        updatePeerPresence()
        Analytics.shared.startSession()
        analyticsForegroundStart = Analytics.shared.now
        Analytics.shared.send(AnalyticsEvents.appForeground())
    }
    
    func tryApplyAutologinToken(_ url: String) -> String? {
        var result: String?
        self.enumerateAccountContexts { context in
            if context.window == NSApp.keyWindow {
                let hiddenChats = HiddenChatsContext.context(for: context.account)
                result = HiddenChatsAutologinGuard.apply(to: url, isProtected: {
                    return HiddenChatsAutologinGuard.isProtected(hiddenChats.currentIfLoaded)
                }, token: {
                    return context.autologinToken
                }, inject: { link, token in
                    let config = context.appConfiguration
                    return AutologinToken.with(appConfiguration: config, autologinToken: token)?.applyTo(link, isTestServer: contextValue?.context.account.testingEnvironment ?? false)
                })
            }
        }
        return result
    }
    
    func applicationDidHide(_ notification: Notification) {
        updatePeerPresence()
        updateRenderingVisibility()
    }

    func applicationDidUnhide(_ notification: Notification) {
        updateRenderingVisibility()
    }
    
    func applicationDidChangeOcclusionState(_ notification: Notification) {
        updateRenderingVisibility()
    }
    
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        updateDisplayColorSpace()
    }
    
    private func updateDisplayColorSpace() {
        let screen = self.window?.screen ?? NSScreen.main
        let screenColorSpace = screen?.colorSpace?.cgColorSpace
        let windowColorSpace = WindowColorSpace.usesSRGB ? WindowColorSpace.sRGB : screenColorSpace
        setDisplayColorSpace(windowColorSpace)
        setDisplayColorSpace(screenColorSpace, target: .viewer)
        TelegramIconsDisplay.setColorSpace(windowColorSpace)
    }
    
    private func updateRenderingVisibility() {
        let visible = !NSApp.isHidden && NSApp.occlusionState.contains(.visible)
        SharedDisplayLinkDriver.shared.updateForegroundState(visible)
        setLottieRenderingSuspended(!visible)
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
    
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !self.window.isVisible || (viewer == nil && (NSApp.mainWindow.map { $0.level.rawValue > NSWindow.Level.normal.rawValue } ?? true)) {
            self.window.makeKeyAndOrderFront(self)
            self.window.orderFrontRegardless()
        }
        if viewer != nil {
            viewer?.windowDidResignKey()
        }
        
        return true
    }
    
    
    override func acceptsPreviewPanelControl(_ panel:QLPreviewPanel) ->Bool {
        return true
    }
    
    
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.delegate = QuickLookPreview.current
        panel.dataSource = QuickLookPreview.current
    }
    
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.delegate = nil
        panel.dataSource = nil
        QuickLookPreview.current.hide()
    }
    
   

   
    @IBAction func paste(_ sender: Any) {
        if let window = NSApp.keyWindow as? Window {
            window.pasteToFirstResponder(sender)
        }
    }
    @IBAction func copy(_ sender: Any) {
        if let window = NSApp.keyWindow as? Window {
            window.copyFromFirstResponder(sender)
        }
    }
    
    func applicationWillUnhide(_ notification: Notification) {
        window.makeKeyAndOrderFront(nil)
    }
    
    func applicationWillBecomeActive(_ notification: Notification) {
        if contextValue != nil, !self.window.isMiniaturized {
            if !self.window.isVisible {
                self.window.makeKeyAndOrderFront(self)
                self.window.orderFrontRegardless()
            }
            if let viewer = viewer {
                viewer.windowDidResignKey()
            }
            self.activeValue.set(true)
            
        }
    }
    
    func updateActiveContexts() {
        let records = [self.contextValue?.context.account.id].compactMap { $0 } + (supportAccountContextValue?.accountIds ?? [])
        BrowserStateContext.focus(records)
    }
    
    
    func applicationDidResignActive(_ notification: Notification) {
        updatePeerPresence()
        if let start = analyticsForegroundStart {
            analyticsForegroundStart = nil
            Analytics.shared.send(AnalyticsEvents.appBackground(durationMs: Int(((Analytics.shared.now - start) * 1000).rounded())))
        }
        if viewer != nil, NSScreen.main == viewer?.window.screen {
            viewer?.window.orderOut(nil)
        }
        self.activeValue.set(false)
    }
    
    func applicationWillTerminate(_ notification: Notification) {
        focusCatalogAccessRetry?.cancel()
        try? focusCatalogAccessSession?.update(isUnlocked: false)
        self.terminated = true
        TelegramLoomPlugins.shutdown()
        MediaBoxPlaintextLeaseStore.shared.purgeAll()
        disarmCrashMarker()
        if let containerUrl = self.containerUrl, !refusedProfile {
            clearCrashMarker(folder: containerUrl)
        }
        
        DatabaseKeyMigrationExitGuard.shared.applicationWillTerminate()
        holdDatabaseQueuesUntilExit()
        
        if let sharedContext = self.sharedApplicationContextValue?.sharedContext, sharedContext.getCrossAccountCallSession() != nil || sharedContext.getCrossAccountGroupCall() != nil {
            _exit(0)
        }
    }
    
    private func holdDatabaseQueuesUntilExit() {
        let queues = [Postbox.sharedQueue, AccountManager<TelegramAccountManagerTypes>.sharedQueue]
        let held = DispatchSemaphore(value: 0)
        for queue in queues {
            queue.async {
                held.signal()
                DispatchSemaphore(value: 0).wait()
            }
        }
        let deadline = DispatchTime.now() + 2.0
        for _ in queues {
            if held.wait(timeout: deadline) == .timedOut {
                _exit(0)
            }
        }
    }
    
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        
        if let context = self.contextValue?.context {
            let navigation = context.bindings.rootNavigation()
            (navigation.controller as? ChatController)?.chatInteraction.saveState(sync: true)
        }
        
        #if !APP_STORE
        if updateAppIfNeeded(completion: { sender.reply(toApplicationShouldTerminate: true) }) {
            return .terminateLater
        }
        #endif
        return .terminateNow
    }
    
    
    func windowDidDeminiaturize(_ notification: Notification) {
        window.makeKeyAndOrderFront(nil)
    }
    
    func windowDidMiniaturize(_ notification: Notification) {
        window.resignMain()
    }
    
    
    
    @IBAction func unhide(_ sender: Any) {
         window.makeKeyAndOrderFront(sender)
    }
    
    @IBAction func aboutAction(_ sender: Any) {
        if let modal = LoomScreens.modal("settings.about", environment: telegramLoomUI) {
            showModal(with: modal, for: window)
        }
        window.makeKeyAndOrderFront(sender)
    }
    @IBAction func preferencesAction(_ sender: Any) {
        
        if let context = contextValue?.context {
            if NSApp.currentEvent?.type == .keyDown {
                Analytics.shared.send(AnalyticsEvents.shortcutUse(shortcut: .settings))
            }
            context.bindings.mainViewController.showPreferences()
        }
        window.makeKeyAndOrderFront(sender)

    }
    @IBAction func globalSearch(_ sender: Any) {
        if let context = contextValue?.context {
            if NSApp.currentEvent?.type == .keyDown {
                Analytics.shared.send(AnalyticsEvents.shortcutUse(shortcut: .globalSearch))
            }
            context.bindings.mainViewController.focusSearch(animated: true)
        }
    }
    @IBAction func closeWindow(_ sender: Any) {
        NSApp.keyWindow?.close()
    }
    
    func isLocked() -> Signal<Bool, NoError> {
        if let context = sharedApplicationContextValue {
            return context.notificationManager.isLockedValue
        }
        return .single(false)
    }
    func isLockedValue() -> Bool {
        if let context = sharedApplicationContextValue {
            return context.notificationManager.isLocked
        }
        return false
    }

    func isPasscodeLockedValue() -> Bool {
        sharedApplicationContextValue?.notificationManager._lockedValue.passcodeLock ?? false
    }
    
    func showSavedPathSuccess(_ path: String) {
        if let context = contextValue?.context {
            
            let text: String = L.savedAs.modalOk
            
            let attributedText = parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .bold(15), textColor: .white), bold: MarkdownAttributeSet(font: .bold(15), textColor: .white), link: MarkdownAttributeSet(font: .bold(15), textColor: .link), linkAttribute: { contents in
                return (NSAttributedString.Key.link.rawValue, inAppLink.callback(contents, { _ in }))
            }))

            _ = showSaveModal(for: window, context: context, animation: LocalAnimatedSticker.success_saved, text: attributedText, onReveal: {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }, delay: 3.0).start()
        }
    }
    
    func application(_ application: NSApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([NSUserActivityRestoring]) -> Void) -> Bool {
        if userActivity.activityType == CSSearchableItemActionType {
            if let uniqueIdentifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
                if let identifier = parseSpotlightIdentifier(uniqueIdentifier) {
                    self.processSpotlightAction(identifier)
                }
            }
        }
        
        return true
    }
        
    private func processSpotlightAction(_ identifier: SpotlightIdentifier) {
        if self.deferUntilPasscodeUnlock({ [weak self] in self?.processSpotlightAction(identifier) }) {
            AppDelegate.spotlightAction = nil
            return
        }
        if let context = contextValue?.context {
            AppDelegate.spotlightAction = nil
            if context.account.id == identifier.recordId {
                switch identifier.source {
                case let .peerId(peerId):
                    navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(peerId))
                }
            } else {
                switch identifier.source {
                case let .peerId(peerId):
                    context.sharedContext.switchToAccount(id: identifier.recordId, action: .chat(peerId, necessary: true))
                }
            }
        } else {
            AppDelegate.spotlightAction = identifier
        }
        
    }
    
    @IBAction func showQuickSwitcher(_ sender: Any) {
        if authContextValue == nil {
            _ = sharedContextOnce.start(next: { applicationContext in
                if !applicationContext.notificationManager.isLocked {
                    self.enumerateApplicationContexts { applicationContext in
                        if applicationContext.context.window.isKeyWindow {
                            if !hasModals(applicationContext.context.window) {
                                if let controller = QuickSwitcherModalController(applicationContext.context) {
                                    showModal(with: controller, for: applicationContext.context.window)
                                }
                                applicationContext.context.window.makeKeyAndOrderFront(sender)
                            }
                        }
                    }
                }
            })
        }
        
    }
    
    func applyExternalLoginCode(_ code: String) {
        self.authContextValue?.applyExternalLoginCode(code)
    }
}

private func updateDeviceModel(_ network: Network, _ deviceModel: String) {
    guard class_getInstanceVariable(MTApiEnvironment.self, "_deviceModelName") != nil else {
        return
    }
    network.context.updateApiEnvironment { current in
        guard let current = current, current.deviceModel != deviceModel else {
            return nil
        }
        let copy = current.withUpdatedLangPackCode(current.langPackCode)
        copy.setValue(deviceModel, forKey: "deviceModelName")
        let updated = copy.withUpdatedLangPackCode(copy.langPackCode)
        return updated.deviceModel == deviceModel ? updated : nil
    }
}

private let plainCacheQuarantinePrefix = "lottie-animations-plain-"

private func quarantinePlainCacheDirectory(_ directory: String, rootPath: String) -> String? {
    let quarantine = rootPath + "/" + plainCacheQuarantinePrefix + UUID().uuidString
    guard rename(directory, quarantine) == 0 else {
        return nil
    }
    guard (try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: nil)) != nil else {
        return nil
    }
    return quarantine
}

private func drainPlainCacheQuarantines(rootPath: String, into directory: String) -> (restored: Int, removed: Int) {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: rootPath) else {
        return (0, 0)
    }
    var restored = 0
    var removed = 0
    for name in names where name.hasPrefix(plainCacheQuarantinePrefix) {
        let quarantine = rootPath + "/" + name
        for file in (try? FileManager.default.contentsOfDirectory(atPath: quarantine)) ?? [] where !file.hasPrefix(".") {
            let path = quarantine + "/" + file
            var info = stat()
            guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
                continue
            }
            if MediaBoxContent.isProtected(path: path), renamex_np(path, directory + "/" + file, UInt32(RENAME_EXCL)) == 0 {
                restored += 1
            } else if unlink(path) == 0 {
                removed += 1
            }
        }
        try? FileManager.default.removeItem(atPath: quarantine)
    }
    return (restored, removed)
}

private func removePlainCacheFiles(inDirectory directory: String) -> Int {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
        return 0
    }
    var removed = 0
    for name in names where !name.hasPrefix(".") {
        let path = directory + "/" + name
        var info = stat()
        guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, !MediaBoxContent.isProtected(path: path) else {
            continue
        }
        if unlink(path) == 0 {
            removed += 1
        }
    }
    return removed
}

extension AppDelegate {
    var currentApplicationContext: AuthorizedApplicationContext? {
        return self.contextValue
    }
}

extension ColdStartStrings {
    static func applyStored(in directory: URL) -> Bool {
        guard let snapshot = ColdStartStrings.load(from: directory) else {
            return false
        }
        applyUILocalization(snapshot.localizationSettings)
        return true
    }

    static let englishLocalizationSettings = LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: "en", localizedName: "English", localization: Localization(version: 0, entries: []), customPluralizationCode: nil), secondaryComponent: nil)

    static func flatten(_ localization: Localization) -> [String: String] {
        var result: [String: String] = [:]
        for entry in localization.entries {
            switch entry {
            case let .string(key, value):
                result[key] = value
            case let .pluralizedString(key, zero, one, two, few, many, other):
                result[key + "_zero"] = zero
                result[key + "_one"] = one
                result[key + "_two"] = two
                result[key + "_few"] = few
                result[key + "_many"] = many
                result[key + "_other"] = other
            }
        }
        return result
    }

    init?(settings: LocalizationSettings) {
        let primary = settings.primaryComponent
        let secondary = settings.secondaryComponent
        self.init(primary: Language(code: primary.languageCode, customPluralizationCode: primary.customPluralizationCode), secondary: secondary.map { Language(code: $0.languageCode, customPluralizationCode: $0.customPluralizationCode) }, localizedName: primary.localizedName, primaryStrings: ColdStartStrings.flatten(primary.localization), secondaryStrings: secondary.map { ColdStartStrings.flatten($0.localization) } ?? [:])
    }

    var localizationSettings: LocalizationSettings {
        let entries = strings.keys.sorted().map { LocalizationEntry.string(key: $0, value: strings[$0]!) }
        let primaryComponent = LocalizationComponent(languageCode: primary.code, localizedName: localizedName, localization: Localization(version: 0, entries: entries), customPluralizationCode: primary.customPluralizationCode)
        let secondaryComponent = secondary.map { LocalizationComponent(languageCode: $0.code, localizedName: localizedName, localization: Localization(version: 0, entries: []), customPluralizationCode: $0.customPluralizationCode) }
        return LocalizationSettings(primaryComponent: primaryComponent, secondaryComponent: secondaryComponent)
    }
}
