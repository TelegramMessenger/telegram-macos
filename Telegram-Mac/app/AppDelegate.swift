import TelegramCoreBackend
import ImageDecodeXPC
import Cocoa
import LoomUI
import LoomCore
import FFMpegBinding
import SwiftSignalKit
import Postbox
import HiddenChats
import TelegramCore
import ObjcUtils
import LoomAppKit
import TelegramIconsTheme
import AppAnalytics
import Quartz
import MtProtoKit
import MTProtoRustEngine
import MTProtoRustEngineMapping
import CoreServices
import OpenSSLEncryption
import CoreSpotlight
import BuildConfig
import Localization
import ApiCredentials
import InputTextView
import FoundationUtils
import InAppSettings
import ThemeSettings
import Metal
import MetalEngine
import SceneEffects
import TelegramMedia
import PasscodeCore
import FeatureScreensUI
import GalleryUI
import ChatUI
import StoriesUI
import ChatListUI
import WalletContext
import InputDataUI
import HTMLBubbles
import LocalAgent
import LockdownDialogs
import ChatHistoryModel
import LocalAnimations

import TelegramCallsCore
import TelegramLinks
import TelegramTheme
import TelegramUtils
import WebAppUI
import SettingsUI
import TelegramContext

private(set) var appDelegate: AppDelegate?

private struct AutologinToken {
    let token: String
    let domains: [String]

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

extension LocalizationEntryFingerprint {
    init(_ entry: PreferencesEntry) {
        var hasher = Hasher()
        hasher.combine(entry.data)
        self.init(count: entry.data.count, hash: hasher.finalize())
    }
}

class AppDelegate: NSResponder, NSApplicationDelegate, NSWindowDelegate {

    @IBOutlet weak var window: Window! {
        didSet {
            window.isRestorable = false
            window.alphaValue = 0
            window.delegate = self
            window.isOpaque = true
            let notInitial = window.initSaver()
            if !notInitial {
                let size = NSMakeSize(700, 550)
                if let screen = Platform.current.screens.main {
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
    private(set) var supportAccountContextValue: SupportAccountContext?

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

    private(set) var currentApplicationContext: AuthorizedApplicationContext?
    private var authContextValue: UnauthorizedApplicationContext?
    private var authDissolve: ThemeDissolveCover?
    private var animateSignIn = false
    private var pendingURL: String?
    private var pendingSpotlight: SpotlightIdentifier?
    private lazy var services = ApplicationServices(self)
    private let accountSubscriptions = DisposableSet()
    private var analyticsLaunchReported = false
    private var analyticsLaunchStart: TimeInterval = 0
    private var analyticsForegroundStart: TimeInterval?
    private(set) var appEncryption: AppEncryptionParameters!
    private var memoryPressureMonitor: MemoryPressureMonitor?
    private var browserKeyMonitor: PlatformObservation?
    private var rustEngineCrash: CrashedRun?

    func applicationWillFinishLaunching(_ notification: Notification) {
        #if DEBUG
        LaunchTimeline.mark("app.willFinishLaunching")
        #endif
        Platform.accessibilityTreeEnabled = FastSettings.accessibilityTreeEffective
        Analytics.shared.isEnabled = false
        analyticsLaunchStart = Analytics.shared.now
        AnalyticsLifecycle.install()
        #if DEBUG
        Analytics.shared.log = { text in
            Logger.shared.log("Analytics", text)
        }
        #endif
    }

    var allowedDomains: [String] {
        currentApplicationContext?.context.appConfiguration.data?["whitelisted_domains"] as? [String] ?? []
    }

    private(set) weak var currentContext: AccountContext?

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        #if DEBUG
        LaunchTimeline.mark("app.didFinishLaunching")
        LaunchTimeline.observe(window: window)
        #endif
        memoryPressureMonitor = MemoryPressureMonitor()
        ImageDecodeClient.synchronousQueue.async {
            migrateWallpapersToEightBitChannels()
        }
        if browserKeyMonitor == nil {
            browserKeyMonitor = Platform.current.input.monitorLocal(matching: .keyDown, handler: BrowserStateContext.checkKey)
        }
        UserDefaults.standard.set(true, forKey: "NSApplicationCrashOnExceptions")
        let singleColumnThreshold: CGFloat = 650
        let chromeMode: Window.ChromeMode = window.frame.width < singleColumnThreshold ? .compact : .standard
        window.applyChrome(chromeMode)
        if !window.isFullScreen {
            window.clampToScreen()
        }
        appDelegate = self
        guard let containerUrl = requestContainer() else {
            Platform.current.application.terminate()
            return
        }
        ApiEnvironment.migrate()
        self.containerUrl = containerUrl.path
        setupLogger(containerPath: containerUrl.path)
        applyColdStartStrings(rootPath: containerUrl.path)
        if case let .newerFormat(recorded) = profileDataAccess(rootPath: containerUrl.path) {
            Logger.shared.log("ProfileFormat", "data format \(recorded) is newer than \(ProfileDataFormat.current); not opening it")
            refuseNewerProfile()
            return
        }
        recoverFromCrashOnLaunchIfNeeded(containerPath: containerUrl.path)
        #if DEBUG
        LaunchTimeline.mark("app.crashRecoveryChecked")
        #endif
        initializeSelectManager()
        startLottieCacheCleaner()
        updateDisplayColorSpace()
        services.observeScreens { [weak self] in LoomWindowScale.shared.refresh(); self?.updateDisplayColorSpace() }
        for name in [NSWindow.didChangeScreenNotification, NSWindow.didChangeScreenProfileNotification] {
            services.observe(.default, name, object: window, queue: .main) { [weak self] in self?.updateDisplayColorSpace() }
        }
        makeLottieRenderer = { data, color, fitzModifier in
            return makeAppLottieRenderer(data, color: color, fitzModifier: fitzModifier)
        }
        MenuIconFrames.prepare(MenuIconFrames.stickers, color: theme.colors.text, scale: Int(System.backingScale))
        DispatchQueue.global(qos: .utility).async {
            mirrorEnglishCatalog(into: containerUrl)
        }
        try! PasscodeEnvironment.shared.configure(PasscodeConfiguration(appGroupIdentifier: ApiEnvironment.group, processRole: .mainApp, biometricKeychainService: walletBiometricKeychainService, keychainScope: ApiEnvironment.keychainScope), privateAccessGroup: { ApiEnvironment.group })
        loomLaunchSkin()
        #if DEBUG
        LaunchTimeline.mark("app.skinRestored")
        #endif
        TempBox.initializeShared(basePath: self.containerUrl, processType: "app", launchSpecificId: arc4random64())
        let v = FlippableView()
        v.flip = false
        window.contentView = v
        v.autoresizingMask = [.width, .height]
        v.autoresizesSubviews = true
        LoomWindowScale.shared.install(on: window, percent: FastSettings.interfaceScale) { window in
            window is Window ? Platform.current.screens.screen(for: window.frame)?.visibleFrame ?? .zero : nil
        }
        System.updateScaleFactor(window.backingScaleFactor)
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
        mw = window
        telegramUIDeclareEncodables()
        let bundleId = Bundle.main.bundleIdentifier
        if let bundleId = bundleId {
            LSSetDefaultHandlerForURLScheme("tg" as CFString, bundleId as CFString)
        }
        #if DEBUG
        LaunchTimeline.mark("app.launchInterface")
        #endif
        scheduleLaunchWindowReveal()
        launchInterface()
        #if DEBUG
        LaunchTimeline.mark("app.didFinishLaunching.end")
        #endif
    }

    private func requestContainer() -> URL? {
        while true {
            if let containerUrl = ApiEnvironment.containerURL {
                return containerUrl
            }
            guard runStartupAlert(title: L.appDelegate.dataUnavailable, info: L.appDelegate.dataUnavailableInfo, buttons: [L.appDelegate.tryAgain, L.appDelegate.quit]) == 0 else {
                return nil
            }
        }
    }

    private var refusedProfile = false

    private func refuseNewerProfile() {
        refusedProfile = true
        runStartupAlert(title: L.appDelegate.newerData, info: L.appDelegate.newerDataInfo, buttons: [L.appDelegate.quit])
        Platform.current.application.terminate()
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
                Platform.current.workspace.recycle(older, completion: { moved, error in
                    Logger.shared.log("OlderCopies", "moved \(moved.count) of \(older.count) to the Trash\(error == nil ? "" : ", error \((error as NSError?)?.code ?? 0)")")
                })
            }
        }
        #endif
    }

    private var launchRevealWork: DispatchWorkItem?

    private func scheduleLaunchWindowReveal() {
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
        #if DEBUG
        LaunchTimeline.mark("window.revealed")
        #endif
    }

    private func launchInterface() {
        initializeAccountManagement()
        let rootPath = containerUrl!
        let window = self.window!
        LoomWindowScale.shared.setMinimum(NSMakeSize(400, 550), for: window)
        var localWipe: LocalWipeResult = .failed
        while localWipe == .failed {
            guard let lock = waitForLocalWipeLock(rootPath: rootPath) else {
                Platform.current.application.terminate()
                return
            }
            localWipe = performPendingLocalWipe(rootPath: rootPath, holdingLock: true)
            releaseLocalWipeLock(lock)
            if localWipe == .failed {
                Logger.shared.log("LocalWipe", "pending wipe at launch failed")
                guard confirmLocalWipeRetry(rootPath: rootPath) else {
                    Platform.current.application.terminate()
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
            #if DEBUG
            LaunchTimeline.mark("coldStart.begin")
            #endif
            let appEncryption = AppEncryptionParameters(path: rootPath)
            let accountsMetadataPath = rootPath + "/accounts-metadata"
            var openedAccountManager: AccountManager<TelegramAccountManagerTypes>?
            let openAccountManager: () -> AppEncryptionStatus = {
                if openedAccountManager != nil {
                    return .ok
                }
                guard profileStorageAcceptsWrites(rootPath: rootPath) else {
                    Logger.shared.log("DatabaseKey", "the disk has no room to open the databases")
                    return .databaseUnavailable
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
                #if DEBUG
                LaunchTimeline.mark("coldStart.accountManagerOpened")
                #endif
                ApplicationServices.protectCaches(accountManager.mediaBox, rootPath: rootPath)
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
                    self.applyLaunchLocalization(localization.map(PreparedUILocalization.init), rootPath: rootPath)
                }
                telegramUpdateTheme(updateTheme(with: themeSettings), window: window, animated: false)
                self.window.makeKeyAndOrderFront(self)
                Platform.current.application.activate(ignoringOtherApps: true)
                self.currentApplicationContext = nil
                PasscodeLoomScreens.ensureRegistered()
                let session = ColdStartLock(status: status, passcode: passcode, checkNextValue: coldStart.check, retry: coldStart.retry, passcodeState: coldStart.passcodeState, logoutImpl: {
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
                if let environment = InputDataUIHooks.shared.loomEnvironment(theme),
                   let coldStartLock = LoomScreens.modal("passcode.coldstart", environment: environment, native: ["lock": session]) {
                    self.coldStartLock = coldStartLock
                    LoomScreens.present(coldStartLock, for: window)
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
                    Platform.current.application.abortModal()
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
                Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: rootPath)])
            default:
                return false
            }
        }
    }

    func accountContext(for id: AccountRecordId) -> AccountContext? {
        if let value = supportAccountContextValue?.find(id) { return value }
        guard let primary = currentApplicationContext?.context, primary.account.id == id else { return nil }
        return primary
    }

    func activeContext(for id: AccountRecordId?) -> AccountContext? {
        id.flatMap(accountContext(for:)) ?? currentApplicationContext?.context
    }

    func enumerateAccountContexts(_ f: (AccountContext) -> Void) {
        enumerateApplicationContexts { f($0.context) }
    }

    func enumerateApplicationContexts(_ f: (AuthorizedApplicationContext)->Void) {
        if let currentApplicationContext {
            f(currentApplicationContext)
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
            #if DEBUG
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
            self.applyLaunchLocalization(localization.map(PreparedUILocalization.init), rootPath: rootPath)
            self.coldStartLock?.close()
            let progressView = DatabaseUpgradeOverlay(size: self.window.bounds.size)
            progressView?.setProgress(0)
            progressView?.show(in: self.window)
            self.window.makeKeyAndOrderFront(self)
            self.revealLaunchWindow()
            Queue.concurrentDefaultQueue().async {
                let report = migrateDatabaseKeyDatabases(rootPath: rootPath, encryptionParameters: parameters, progress: { value in
                    DispatchQueue.main.async {
                        progressView?.setProgress(value)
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
    private weak var coldStartLock: ModalPresentable?
    private let coldStartStringsQueue = Queue(name: "AppDelegate.coldStartStrings", qos: .utility)

    private func applyColdStartStrings(rootPath: String) {
        coldStartStringsApplied = ColdStartStrings.applyStored(in: URL(fileURLWithPath: rootPath))
    }

    func applyLaunchLocalization(_ prepared: PreparedUILocalization?, rootPath: String) {
        if let prepared {
            prepared.apply()
            UNUserNotifications.current?.registerCategories()
        } else if coldStartStringsApplied {
            applyUILocalization(ColdStartStrings.englishLocalizationSettings)
        }
        coldStartStringsApplied = false
        let directory = URL(fileURLWithPath: rootPath)
        let settings = prepared?.settings
        coldStartStringsQueue.async {
            ColdStartStrings.store(settings.flatMap(ColdStartStrings.init(settings:)), in: directory)
        }
    }

    private func launchApp(accountManager: AccountManager<TelegramAccountManagerTypes>, encryptionParameters: ValueBoxEncryptionParameters, appEncryption: AppEncryptionParameters) {
        currentApplicationContext = nil
        #if DEBUG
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
        window.applyChrome(.standard)
        LoomWindowScale.shared.setMinimum(NSMakeSize(400, 550), for: window)
        #if DEBUG
        LaunchTimeline.mark("launchApp.upgradeChecked")
        #endif
        armCrashMarker(folder: rootPath)
        let rawLaunchData = accountManager.transaction { transaction in
            let passcode = transaction.getAccessChallengeData()
            let theme = transaction.getSharedData(ApplicationSharedPreferencesKeys.themeSettings)
            let localization = transaction.getSharedData(SharedDataKeys.localizationSettings)
            return (passcode, theme, localization)
        }
        let migratedQueueData = rawLaunchData |> deliverOn(Queue(name: "LaunchPasscodeMigration"))
        let migratedData = migratedQueueData |> map { passcode, themeEntry, localizationEntry in
            let launchTheme = LaunchThemeSettings(themeEntry)
            let localization = LaunchLocalization(localizationEntry)
            let preparedLocalization = localization.settings.map(PreparedUILocalization.init)
            let migratedPasscode = migrateLegacyAccountPasscode(passcode, encryption: appEncryption, migrated: { code in
                if #available(macOS 10.15, *) {
                    Queue.concurrentDefaultQueue().async {
                        syncPasscodeCredential(code: code, verified: appEncryption)
                    }
                }
            })
            return (passcode, launchTheme, localization, preparedLocalization, migratedPasscode)
        }
        let data = migratedData |> deliverOnMainQueue
        _ = data.start(next: { passcode, launchTheme, localization, preparedLocalization, migratedPasscode in
            self.finishLaunchApp(accountManager: accountManager, encryptionParameters: encryptionParameters,
                appEncryption: appEncryption, rootPath: rootPath, window: window,
                passcode: passcode, launchTheme: launchTheme, localization: localization,
                preparedLocalization: preparedLocalization, migratedPasscode: migratedPasscode)
        })
    }

    private func finishLaunchApp(
        accountManager: AccountManager<TelegramAccountManagerTypes>,
        encryptionParameters: ValueBoxEncryptionParameters,
        appEncryption: AppEncryptionParameters,
        rootPath: String,
        window: Window,
        passcode: PostboxAccessChallengeData,
        launchTheme: LaunchThemeSettings,
        localization: LaunchLocalization,
        preparedLocalization: PreparedUILocalization?,
        migratedPasscode: Bool
    ) {
        #if DEBUG
        LaunchTimeline.mark("launchApp.settingsLoaded")
        #endif
        if migratedPasscode {
            _ = accountManager.transaction {
                if $0.getAccessChallengeData() == passcode {
                    $0.setAccessChallengeData(.plaintextPassword(value: ""))
                }
            }.start()
        }
        self.applyLaunchLocalization(preparedLocalization, rootPath: rootPath)
        let themeSettings = TelegramSkins.shared.resolve(launchTheme.settings)
        telegramUpdateTheme(updateTheme(with: themeSettings.settings, resolvedSystemPalette: themeSettings.skinned ? themeSettings.settings.palette : nil), window: window, animated: false)
        #if DEBUG
        LaunchTimeline.mark("launchApp.themeApplied")
        #endif
        services.observeAppearance(accountManager: accountManager, launchTheme: launchTheme, localization: localization, rootPath: rootPath, window: window)
        let sharedContext = makeSharedContext(accountManager, encryptionParameters, appEncryption, rootPath)
        let notificationsBindings = notificationBindings(sharedContext, window: window)
        let sharedNotificationManager = SharedNotificationManager(activeAccounts: sharedContext.activeAccounts |> map { ($0.0, $0.1.map { ($0.0, $0.1) }) }, accountManager: accountManager, bindings: notificationsBindings)
        let sharedWakeupManager = SharedWakeupManager(sharedContext: sharedContext, inForeground: self.presentAccountStatus.get())
        let sharedApplicationContext = SharedApplicationContext(sharedContext: sharedContext, notificationManager: sharedNotificationManager, sharedWakeupManager: sharedWakeupManager)
        self.sharedApplicationContextValue = sharedApplicationContext
        self.supportAccountContextValue = .init(applicationContext: sharedApplicationContext) { [weak self] in self?.updateActiveContexts() }
        self.sharedContextPromise.set(accountManager.transaction { transaction -> (SharedApplicationContext, LoggingSettings) in
            return (sharedApplicationContext, transaction.getSharedData(SharedDataKeys.loggingSettings)?.get(LoggingSettings.self) ?? LoggingSettings.defaultSettings)
        }
        |> mapToSignal { sharedApplicationContext, loggingSettings -> Signal<SharedApplicationContext, NoError> in
            #if BETA || ALPHA
            Logger.shared.logToFile = true
            #else
            Logger.shared.logToFile = loggingSettings.logToFile
            #endif
            Logger.shared.logToConsole = false
            Logger.shared.redactSensitiveData = true
            return .single(sharedApplicationContext)
        })
        observeAccounts(primary: makeAuthorizedContextSignal(sharedContext: sharedContext, window: window),
                        signIn: makeUnauthorizedContextSignal(window: window))
        observePresence(sharedApplicationContext, window: window)
    }

    private func makeSharedContext(_ accountManager: AccountManager<TelegramAccountManagerTypes>, _ encryptionParameters: ValueBoxEncryptionParameters,
                                   _ appEncryption: AppEncryptionParameters, _ rootPath: String) -> SharedAccountContext {
        let voipVersions = OngoingCallContext.versions(includeExperimental: true, includeReference: false).map { version, supportsVideo -> CallSessionManagerImplementationVersion in
            CallSessionManagerImplementationVersion(version: version, supportsVideo: supportsVideo)
        }
        _ = Configuration.value(for: .source)
        let application = Platform.current.application
        let appData: Signal<Data?, NoError> = Signal { subscriber in
            subscriber.putNext(ApiEnvironment.appData(certificateDigest: application.signingCertificateDigest))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(.concurrentBackgroundQueue())
        let systemDeviceModel = deviceModelPretty()
        ApiEnvironment.systemDeviceModel = systemDeviceModel
        let networkArguments = NetworkInitializationArguments(apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash, languagesCategory: ApiEnvironment.language, appVersion: ApiEnvironment.version, voipMaxLayer: OngoingCallContext.maxLayer, voipVersions: voipVersions, appData: appData, externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in return .complete() }, autolockDeadine: .single(nil), encryptionProvider: OpenSSLEncryptionProvider(), deviceModelName: ApiEnvironment.customDeviceModel ?? systemDeviceModel, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: RustNetworkEngineFactory())
        let sharedContext = SharedAccountContext(accountManager: accountManager, networkArguments: networkArguments, rootPath: rootPath, encryptionParameters: encryptionParameters, appEncryption: appEncryption) { [weak self] progress in
            guard let self else { return }
            let existing = DatabaseUpgradeOverlay.existing(in: self.window)
            let overlay = existing.flatMap { $0.isDismissing ? nil : $0 } ?? DatabaseUpgradeOverlay(size: self.window.bounds.size)
            overlay?.setProgress(progress)
            overlay?.show(in: self.window, behindContent: true)
            self.window.makeKeyAndOrderFront(self)
            self.revealLaunchWindow()
        }
        #if DEBUG
        LaunchTimeline.mark("sharedContext.created")
        #endif
        services.observeSharedAccounts(sharedContext, systemDeviceModel: systemDeviceModel, rootPath: rootPath)
        return sharedContext
    }

    private func notificationBindings(_ sharedContext: SharedAccountContext, window: Window) -> SharedNotificationBindings {
        SharedNotificationBindings(navigate: { [weak self] id, action in
            guard let self else { return }
            guard let context = self.accountContext(for: id) else {
                sharedContext.switchToAccount(id: id, action: action)
                Platform.current.application.activate(ignoringOtherApps: true)
                window.deminiaturize(nil)
                return
            }
            switch action {
            case let .chat(peerId, _):
                let navigation = context.bindings.rootNavigation()
                if let chat = ChatController.binding(navigation.controller), chat.chatInteraction.peerId == peerId {
                    chat.scrollup()
                } else {
                    confirmLockdownChat(context: context, peerId: peerId) {
                        navigation.push(ChatController.makePage(context: context, chatLocation: .peer(peerId)))
                    }
                }
            case let .thread(threadId, fromId, threadData, _):
                if let chat = ChatController.binding(context.bindings.rootNavigation().controller),
                   chat.chatLocation.peerId == threadId.peerId, chat.chatLocation.threadMsgId == threadId {
                    chat.scrollup()
                } else if threadData != nil {
                    _ = (ForumUI.openTopic(Int64(threadId.id), peerId: threadId.peerId, context: context) |> take(1)).start()
                } else if let fromId {
                    let signal = fetchAndPreloadReplyThreadInfo(context: context, subject: .channelPost(threadId))
                    _ = pendingToast(signal |> take(1), for: context.window).start(next: { result in
                        confirmLockdownChatNavigation(context: context, peerId: ChatLocation.thread(result.message).peerId) {
                            context.pushReplyThread(result, fromId: fromId)
                        }
                    })
                }
            case let .story(peerId):
                LoomModals.closeAll(in: context.window)
                context.window.makeKeyAndOrderFront(nil)
                Platform.current.application.activate(ignoringOtherApps: true)
                context.window.deminiaturize(nil)
                StoryModalController.ShowStories(context: context, isHidden: false, initialId: StoryInitialIndex(peerId: peerId, id: nil, messageId: nil), singlePeer: true)
                return
            case .settings, .profile:
                return
            }
            Platform.current.application.activate(ignoringOtherApps: true)
            context.window.deminiaturize(nil)
        }, applyMaxReadIndexInteractively: { [weak self] index in
            if let context = self?.currentApplicationContext?.context {
                _ = context.engine.messages.applyMaxReadIndexInteractively(index: index).start()
            }
        })
    }

    private func observePresence(_ application: SharedApplicationContext, window: Window) {
        let sharedContext = application.sharedContext
        let notifications = application.notificationManager
        services.observeSystemAppearance(sharedContext, window: window)
        window.contentView?.wantsLayer = true
        sharedContext.updateStatusBarLock(notifications.isLocked)
        notifications.didUpdateLocked = { [weak self, weak sharedContext] value in
            self?.updatePeerPresence()
            sharedContext?.updateStatusBarLock(value.isLocked)
        }
        services.observePresence(application) { [weak self] in self?.updatePeerPresence() }
    }

    private enum PrimarySession { case active(AuthorizedApplicationContext), restricted(AccountContext) }

    private var restrictedScreen: LoomScreenController?

    private func observeAccounts(primary: Signal<PrimarySession?, NoError>, signIn: Signal<UnauthorizedApplicationContext?, NoError>) {
        let pending = MetaDisposable()
        accountSubscriptions.add(pending)
        accountSubscriptions.add((primary |> deliverOnMainQueue).start(next: { [weak self] session in
            guard let self else { return }
            pending.set(nil)
            switch session {
            case let .active(context):
                pending.set((context.ready |> deliverOnMainQueue).start(next: { [weak self] _ in self?.selectPrimary(context) }))
            case let .restricted(context):
                self.selectPrimary(nil)
                let window = context.window
                LoomModals.closeAll(in: window)
                let shared = context.sharedContext
                guard let screen = LoomScreens.controller("sessions.restricted", context: context, onResult: { value in
                    #if DEBUG
                    if value.asString == "stopFreeze" { SimBindDebug.simulatesFreeze = false; return }
                    #endif
                    if let id = value.asString.flatMap(Int64.init) {
                        shared.switchToAccount(id: AccountRecordId(rawValue: id), action: nil)
                    }
                }) as? LoomScreenController else { return }
                self.restrictedScreen = screen
                #if DEBUG
                screen.set("simulated", .bool(SimBindDebug.simulatesFreeze))
                #endif
                screen.isEmbeddedPage = true
                screen.loadViewIfNeeded(window.contentView?.bounds ?? .zero)
                screen.view.autoresizingMask = [.width, .height]
                screen.viewWillAppear(false)
                window.contentView?.addSubview(screen.view, positioned: .below, relativeTo: window.contentView?.subviews.first)
                screen.viewDidAppear(false)
                pending.set((shared.activeAccountsWithInfo |> deliverOnMainQueue).start(next: { [weak screen] _, accounts in
                    screen?.set("alternatives", .list(accounts.filter { $0.account.id != context.account.id }.map {
                        ["id": .string(String($0.account.id.int64)), "title": .string($0.peer.displayTitle)]
                    }))
                }))
                window.makeKeyAndOrderFront(self)
                self.revealLaunchWindow()
            case nil: self.selectPrimary(nil)
            }
        }))
        accountSubscriptions.add((signIn |> deliverOnMainQueue).start(next: { [weak self] in self?.presentSignIn($0) }))
    }

    private func selectPrimary(_ context: AuthorizedApplicationContext?) {
        assert(Queue.mainQueue().isCurrent())
        let window = self.window!
        #if DEBUG
        LaunchTimeline.mark("context.ready")
        #endif
        if let screen = restrictedScreen {
            screen.viewWillDisappear(false)
            screen.view.removeFromSuperview()
            screen.viewDidDisappear(false)
            restrictedScreen = nil
        }
        let changed = currentApplicationContext !== context
        if let previous = currentApplicationContext {
            LocalAgentActionService.shared.stop()
            currentContext = nil
            previous.rootView.removeFromSuperview()
        }
        DatabaseUpgradeOverlay.existing(in: window)?.dismiss()
        coldStartLock?.close()
        LoomPopovers.closeAll(in: window)
        currentApplicationContext = context
        if changed {
            HiddenChatsCoordinator.shared.leaveAll()
            TelegramLoomPlugins.activate(context, passcode: isPasscodeLocked)
            #if !APP_STORE
            TelegramLoomApps.activate(context, passcode: isPasscodeLocked)
            LoomDeveloperHooks.activateTools(context: context?.context, locked: isPasscodeLocked)
            #endif
        }
        updateActiveContexts()
        Analytics.shared.setEngine(context?.context.engine)
        guard let context else {
            Analytics.shared.screens.reset()
            deactivateFloatingAssistant()
            if authContextValue == nil { services.stopUpdater() }
            return
        }
        if !analyticsLaunchReported {
            analyticsLaunchReported = true
            Analytics.shared.send(AnalyticsEvents.appLaunch(start: .cold, durationMs: Int(((Analytics.shared.now - analyticsLaunchStart) * 1000).rounded())))
        }
        currentContext = context.context
        LocalAgentActionService.shared.start(context: context.context)
        activateAIAssistant(context: context.context)
        context.applyNewTheme()
        context.rootView.frame = window.contentView?.bounds ?? context.rootView.frame
        window.contentView?.addSubview(context.rootView, positioned: .below, relativeTo: window.contentView?.subviews.first)
        if let dissolve = authDissolve {
            authDissolve = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { dissolve.reveal() }
        }
        #if DEBUG
        LaunchTimeline.mark("context.rootViewAdded")
        #endif
        context.runLaunchAction()
        #if !APP_STORE
        services.observeUpdater(context.context.account.postbox, primary: context.context)
        #endif
        let unlocked = coldStartUnlockedWithPasscode.swap(false)
        if let url = pendingURL { processURL(url, receivedWhileLocked: unlocked) }
        if let action = pendingSpotlight { processSpotlightAction(action) }
        if !window.isKeyWindow { window.makeKeyAndOrderFront(self) }
        window.deminiaturize(self)
        Platform.current.application.activate(ignoringOtherApps: true)
        TelegramLoomPlugins.whenSurfacesReady(within: 0.15) { [weak self] in self?.revealLaunchWindow() }
        ChatOpenWarmup.start(context: context.context)
        #if DEBUG
        LaunchTimeline.mark("context.applied")
        #endif
    }

    private func presentSignIn(_ context: UnauthorizedApplicationContext?) {
        let window = self.window!
        DatabaseUpgradeOverlay.existing(in: window)?.dismiss()
        if let previous = authContextValue {
            previous.account.shouldBeServiceTaskMaster.set(.single(.never))
            if context == nil, let dissolve = authDissolveCover(window) {
                authDissolve?.reveal()
                authDissolve = dissolve
                let reveal = { [weak self, weak dissolve] in
                    dissolve?.reveal()
                    if self?.authDissolve === dissolve { self?.authDissolve = nil }
                }
                if currentApplicationContext != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: reveal) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: reveal)
            }
            previous.modal.close(animationType: .common)
        }
        authContextValue = context
        guard let context else {
            animateSignIn = true
            return
        }
        window.makeKeyAndOrderFront(nil)
        LoomScreens.present(context.modal, for: window, style: .sheet.animated(animateSignIn), replacesSameClass: true, ordersFront: true)
        revealLaunchWindow()
        if let url = pendingURL { processURL(url) }
        #if !APP_STORE
        services.observeUpdater(context.account.postbox, primary: nil)
        #endif
    }

    private func makeAuthorizedContextSignal(sharedContext: SharedAccountContext, window: Window) -> Signal<PrimarySession?, NoError> {
        let onMain: Signal<SharedApplicationContext, NoError> = self.sharedContextPromise.get() |> deliverOnMainQueue
        return onMain |> mapToSignal { sharedApplicationContext -> Signal<PrimarySession?, NoError> in
            let primary = sharedApplicationContext.sharedContext.activeAccounts |> map { $0.primary }
            let launch = primaryAccountLaunch(primary, initialData: { account -> Signal<(LaunchSettings?, AccountContextInitialData), NoError> in
                let action = sharedContext.getLaunchActionOnce(for: account.id)
                return account.postbox.transaction { transaction -> (LaunchSettings?, AccountContextInitialData) in
                    let settings = action.map { LaunchSettings(applyText: nil, previousText: nil, navigation: $0) }
                        ?? transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.launchSettings)?.get(LaunchSettings.self)
                    return (settings, AccountContextInitialData.read(transaction, peerId: account.peerId))
                }
            }, folders: { account in
                chatListFilterPreferences(engine: TelegramEngine(account: account))
            })
            return launch |> mapToSignal { result -> Signal<PrimarySession?, NoError> in
                guard let result else { return .single(nil) }
                let account = result.account
                return TelegramEngine(account: account).accountData.simBindState()
                |> map { $0?.restricted == true } |> distinctUntilChanged |> deliverOnMainQueue
                |> map { restricted -> PrimarySession? in
                    let (settings, initialData) = result.initialData
                    let folders = result.folders
                    #if DEBUG
                    LaunchTimeline.mark("context.creating")
                    #endif
                    let context = AccountContext(sharedContext: sharedApplicationContext.sharedContext, window: window, account: account, initialData: initialData)
                    #if DEBUG
                    LaunchTimeline.mark("context.accountContextCreated")
                    #endif
                    if restricted { return .restricted(context) }
                    let applicationContext = AuthorizedApplicationContext(window: window, context: context, launchSettings: settings ?? LaunchSettings.defaultSettings, callSession: sharedContext.getCrossAccountCallSession(), groupCallContext: sharedContext.getCrossAccountGroupCall(), inlinePlayerContext: sharedContext.getCrossInlinePlayer(), folders: folders)
                    #if DEBUG
                    LaunchTimeline.mark("context.created")
                    LaunchTimeline.observeNetwork(account.network.connectionStatus)
                    #endif
                    return .active(applicationContext)
                }
            }
        }
    }

    private func makeUnauthorizedContextSignal(window: Window) -> Signal<UnauthorizedApplicationContext?, NoError> {
        typealias Phone = (String, AccountRecordId, Bool)
        typealias Login = (UnauthorizedAccount, (Phone?, [Phone]))
        return sharedContextPromise.get() |> deliverOnMainQueue |> mapToSignal { application in
            let accounts = application.sharedContext.activeAccounts |> map { primary, accounts, auth in
                auth.map { ($0, primary?.id, accounts.map { $0.1 }) }
            } |> distinctUntilChanged(isEqual: { $0?.0 === $1?.0 })
            let login = accounts |> mapToSignal { selection -> Signal<Login?, NoError> in
                guard let (auth, primaryId, accounts) = selection else { return .single(nil) }
                let phones = accounts.map { account in
                    account.postbox.transaction { transaction -> Phone? in
                        guard let phone = (transaction.getPeer(account.peerId) as? TelegramUser)?.phone else { return nil }
                        return (phone, account.id, account.testingEnvironment)
                    }
                }
                return combineLatest(phones) |> deliverOnMainQueue |> map { entries in
                    let numbers = entries.compactMap { $0 }
                    return (auth, (numbers.first { $0.1 == primaryId }, numbers))
                }
            }
            return login |> deliverOnMainQueue |> map { login -> UnauthorizedApplicationContext? in
                guard let (account, phones) = login else { return nil }
                return UnauthorizedApplicationContext(window: window, sharedContext: application.sharedContext, account: account, otherAccountPhoneNumbers: phones)
            }
        }
    }

    private func updatePeerPresence() {
        if let sharedApplicationContextValue = sharedApplicationContextValue {
            let isOnline = Platform.current.application.isActive && Platform.current.application.isRunning && !Platform.current.application.isHidden
                && !sharedApplicationContextValue.sharedWakeupManager.isSleeping
                && !sharedApplicationContextValue.notificationManager.isLocked && SystemIdleTime() < 30
            presentAccountStatus.set(.single(isOnline) |> then(.single(isOnline) |> delay(50, queue: Queue.concurrentBackgroundQueue())) |> restart)
        }
    }

    func playSound(_ path: String) {
        if let context = self.currentApplicationContext?.context {
            SoundEffectPlay.play(postbox: context.account.postbox, path: path, volume: 0.7)
        }
    }

    @IBAction func checkForUpdates(_ sender: Any) {
        #if !APP_STORE
            checkUpdates()
            services.resetUpdater()
        #endif
    }

    override func awakeFromNib() {
        #if APP_STORE
        if let menu = Platform.current.application.nativeMainMenu?.item(at: 0)?.submenu, let sparkleItem = menu.item(withTag: 1000) {
            menu.removeItem(sparkleItem)
        }
        #endif
        installServicesMenu()
        guard let view = Platform.current.application.nativeMainMenu?.items.first(where: { $0.identifier?.rawValue == "H8h-7b-M4v" })?.submenu else { return }
        view.insertItem(.separator(), at: 0)
        for (key, name, step) in [("0", "Reset", 0), ("-", "Decrease", -1), ("=", "Increase", 1), ("+", "Increase", 1)] {
            let item = MMMenuItem(title: "", action: #selector(changeInterfaceScale), keyEquivalent: key)
            item.identifier = NSUserInterfaceItemIdentifier("Menu.InterfaceScale." + name)
            item.target = self
            item.tag = step
            item.isHidden = key == "="
            item.allowsKeyEquivalentWhenHidden = item.isHidden
            view.insertItem(item, at: 0)
        }
    }

    @objc private func changeInterfaceScale(_ sender: NSMenuItem) {
        guard let active = Platform.current.input.nativeEvent?.window as? Window ?? window else { return }
        let displayed = Int((LoomWindowScale.shared.metrics(for: active).factor * 100).rounded())
        FastSettings.interfaceScale = FastSettings.steppedScale(FastSettings.interfaceScale, displayed: displayed, step: sender.tag)
    }

    private func installServicesMenu() {
        guard Platform.current.application.nativeServicesMenu == nil, let menu = Platform.current.application.nativeMainMenu?.item(at: 0)?.submenu, let index = menu.items.firstIndex(where: { $0.action == #selector(showQuickSwitcher(_:)) }) else {
            return
        }
        let servicesMenu = NSMenu(title: L.app.menuServices)
        let servicesItem = NSMenuItem(title: L.app.menuServices, action: nil, keyEquivalent: "")
        servicesItem.submenu = servicesMenu
        menu.insertItem(servicesItem, at: index)
        menu.insertItem(.separator(), at: index + 1)
        Platform.current.application.nativeServicesMenu = servicesMenu
    }

    @objc func checkUpdates() {
        #if !APP_STORE
        LoomScreens.present("settings.appupdate", environment: telegramLoomUI, for: window, native: ["modal": true])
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

    @objc func handleURLEvent(_ event:NSAppleEventDescriptor, with _:NSAppleEventDescriptor) {
        let url = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue
        processURL(url)
    }

    func deferUntilPasscodeUnlock(_ action: @escaping () -> Void) -> Bool {
        return self.sharedApplicationContextValue?.notificationManager.deferUntilPasscodeUnlock(action) ?? false
    }

    private func processURL(_ url: String?, receivedWhileLocked: Bool = false) {
        pendingURL = url
        if let url = pendingURL {
            Platform.current.application.activate(ignoringOtherApps: true)
            self.window?.deminiaturize(self)
            if self.deferUntilPasscodeUnlock({ [weak self] in self?.processURL(url, receivedWhileLocked: true) }) {
                pendingURL = nil
                return
            }
            if let context = self.currentApplicationContext?.context {
                pendingURL = nil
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
                                if confirmed { Platform.current.workspace.open(url) }
                            }
                        }
                        context.bindings.rootNavigation().push(ChatController.makePage(context: context, chatLocation: .peer(context.peerId), mode: .customChatContents(contents: contents)), true)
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
                        context.bindings.rootNavigation().push(ChatController.makePage(context: context, chatLocation: .peer(peerId), focusTarget: .init(messageId: postId), initialAction: initialAction), true)
                    }
                }, applyProxy: { proxy in
                    applyExternalProxy(proxy, accountManager: context.sharedContext.accountManager)
                })
                execute(inapp: link, isExternal: true)
            } else if let authContext = self.authContextValue {
                let settings = proxySettings(from: url)
                if settings.1 {
                    pendingURL = nil
                    if let proxy = settings.0 {
                        applyExternalProxy(proxy, accountManager: authContext.sharedContext.accountManager)
                    } else {
                        _ = updateProxySettingsInteractively(accountManager: authContext.sharedContext.accountManager, { current -> ProxySettings in
                            return current.withUpdatedActiveServer(nil)
                        }).start()
                    }
                }
                if let route = passportUnavailableRoute(url) {
                    pendingURL = nil
                    showPassportUnavailable(for: mainWindow, cancellationURL: route.cancellationURL)
                }
            }
        }
    }

    func window(_ window: NSWindow, willPositionSheet sheet: NSWindow, using rect: NSRect) -> NSRect {
        var rect = rect
        rect.origin.y -= 22
        return rect;
    }

    func applicationDidBecomeActive(_ notification: Notification) {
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
                    guard let domains = context.appConfiguration.data?["autologin_domains"] as? [String] else { return nil }
                    return AutologinToken(token: token, domains: domains).applyTo(link, isTestServer: currentApplicationContext?.context.account.testingEnvironment ?? false)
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
        let screens = Platform.current.screens
        let screenColorSpace = (self.window.flatMap { screens.screen(for: $0.frame) } ?? screens.main)?.colorSpace
        let windowColorSpace = WindowColorSpace.usesSRGB ? WindowColorSpace.sRGB : screenColorSpace
        setDisplayColorSpace(windowColorSpace)
        setDisplayColorSpace(screenColorSpace, target: .viewer)
        TelegramIconsDisplay.setColorSpace(windowColorSpace)
    }

    private func updateRenderingVisibility() {
        let visible = !Platform.current.application.isHidden && Platform.current.application.isVisible
        LoomScreenFrames.shared.isForeground = visible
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
        if currentApplicationContext != nil, !self.window.isMiniaturized {
            if !self.window.isVisible {
                self.window.makeKeyAndOrderFront(self)
                self.window.orderFrontRegardless()
            }
            if let viewer = viewer {
                viewer.windowDidResignKey()
            }
        }
    }

    func updateActiveContexts() {
        let records = [self.currentApplicationContext?.context.account.id].compactMap { $0 } + (supportAccountContextValue?.accountIds ?? [])
        BrowserStateContext.focus(records)
    }

    func applicationDidResignActive(_ notification: Notification) {
        updatePeerPresence()
        if let start = analyticsForegroundStart {
            analyticsForegroundStart = nil
            Analytics.shared.send(AnalyticsEvents.appBackground(durationMs: Int(((Analytics.shared.now - start) * 1000).rounded())))
        }
        if let viewer, Platform.current.screens.screen(for: viewer.window.frame) == Platform.current.screens.main {
            viewer.window.orderOut(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let browserKeyMonitor {
            browserKeyMonitor.cancel()
            self.browserKeyMonitor = nil
        }
        TelegramLoomPlugins.shutdown()
        #if !APP_STORE
        TelegramLoomApps.shutdown()
        LoomDeveloperHooks.shutdownTools()
        #endif
        stopServices()
        MediaBoxPlaintextLeaseStore.shared.purgeAll()
        disarmCrashMarker()
        if let containerUrl = self.containerUrl, !refusedProfile {
            clearCrashMarker(folder: containerUrl)
        }
        DatabaseKeyMigrationExitGuard.shared.applicationWillTerminate()
        holdDatabaseQueuesUntilExit()
        if let sharedContext = self.sharedApplicationContextValue?.sharedContext, sharedContext.hasActiveCall {
            _exit(0)
        }
    }

    deinit {
        accountSubscriptions.dispose()
        databaseKeyRotationLockDisposable.dispose()
    }

    private func stopServices() {
        accountSubscriptions.dispose()
        services.stop()
        databaseKeyRotation?.stop()
        databaseKeyRotationLockDisposable.dispose()
        NotificationCenter.default.removeObserver(self)
        if currentApplicationContext != nil { LocalAgentActionService.shared.stop() }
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
        if let context = self.currentApplicationContext?.context {
            let navigation = context.bindings.rootNavigation()
            ChatController.binding(navigation.controller)?.chatInteraction.saveState(sync: true)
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
        LoomScreens.present("settings.about", environment: telegramLoomUI, for: window)
        window.makeKeyAndOrderFront(sender)
    }
    @IBAction func preferencesAction(_ sender: Any) {
        if let context = currentApplicationContext?.context {
            if Platform.current.input.nativeEvent?.type == .keyDown {
                Analytics.shared.send(AnalyticsEvents.shortcutUse(shortcut: .settings))
            }
            context.bindings.mainViewController?.showPreferences()
        }
        window.makeKeyAndOrderFront(sender)
    }
    @IBAction func globalSearch(_ sender: Any) {
        if (NSApp.keyWindow as? Window)?.perform(shortcut: "global_search", event: Platform.current.input.nativeEvent) == .invoked {
            return
        }
        if let context = currentApplicationContext?.context {
            if Platform.current.input.nativeEvent?.type == .keyDown {
                Analytics.shared.send(AnalyticsEvents.shortcutUse(shortcut: .globalSearch))
            }
            context.bindings.mainViewController?.focusSearch(animated: true)
        }
    }
    @IBAction func closeWindow(_ sender: Any) {
        NSApp.keyWindow?.close()
    }

    func showSavedPathSuccess(_ path: String) {
        if let context = currentApplicationContext?.context {
            _ = showSaveModal(for: window, context: context, animation: LocalAnimatedSticker.success_saved, kind: "file", onReveal: {
                Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }, delay: 3.0).start()
        }
    }

    func application(_ application: NSApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([NSUserActivityRestoring]) -> Void) -> Bool {
        if userActivity.activityType == CSSearchableItemActionType,
           let key = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
           let identifier = parseSpotlightIdentifier(key) {
            processSpotlightAction(identifier)
        }
        return true
    }

    private func processSpotlightAction(_ identifier: SpotlightIdentifier) {
        if self.deferUntilPasscodeUnlock({ [weak self] in self?.processSpotlightAction(identifier) }) {
            pendingSpotlight = nil
            return
        }
        if let context = currentApplicationContext?.context {
            pendingSpotlight = nil
            if context.account.id == identifier.recordId {
                navigateToChat(navigation: context.bindings.rootNavigation(), context: context, chatLocation: .peer(identifier.peerId))
            } else {
                context.sharedContext.switchToAccount(id: identifier.recordId, action: .chat(identifier.peerId, necessary: true))
            }
        } else {
            pendingSpotlight = identifier
        }
    }

    @IBAction func showQuickSwitcher(_ sender: Any) {
        let event = Platform.current.input.nativeEvent
        if (NSApp.keyWindow as? Window)?.perform(shortcut: "quick_search", event: event) == .invoked { return }
        guard authContextValue == nil else { return }
        _ = sharedContextOnce.start(next: { applicationContext in
            guard !applicationContext.notificationManager.isLocked else { return }
            self.enumerateApplicationContexts { applicationContext in
                let window = applicationContext.context.window
                guard window.isKeyWindow else { return }
                let notices = LoomModals.controllers(in: window).filter(\.redirectMouseAfterClosing)
                notices.forEach { $0.close() }
                guard !LoomModals.has(in: window) else { return }
                if !notices.isEmpty, window.perform(shortcut: "quick_search", event: event) == .invoked { return }
                LoomScreens.present(QuickSwitcherModalController(applicationContext.context), for: window)
                window.makeKeyAndOrderFront(sender)
            }
        })
    }

    func applyExternalLoginCode(_ code: String) {
        self.authContextValue?.applyExternalLoginCode(code)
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
}

private func authDissolveCover(_ window: Window) -> ThemeDissolveCover? {
    guard ThemeDissolve.isAvailable, window.isVisible, window.occlusionState.contains(.visible), window.windowNumber > 0,
          let contentView = window.contentView, !contentView.bounds.isEmpty, let image = window.windowImageShot() else {
        return nil
    }
    return ThemeDissolve.cover(in: window, snapshot: image)
}
