import ImageDecodeXPC
import Cocoa
import LoomAppKit; import TelegramThemeShare
import Postbox
import TelegramCore
import MTProtoRustEngine
import ApiCredentials
import SwiftSignalKit
import ThemeSettings
import OpenSSLEncryption
import BuildConfig
import Localization
import FoundationUtils
import PasscodeCore
import LottiePlayer
import LottieRenderXPC
import LoomCompilerXPC

class ShareViewController: NSViewController {

    override var nibName: NSNib.Name? {
        return "ShareViewController"
    }
    
    
    
    private var contextValue: AuthorizedApplicationContext?
    private let context = Promise<AuthorizedApplicationContext?>()
    private var passlock: SEPasslockController? = nil
    private let preparationQueue = Queue(name: "ShareViewController.preparation", qos: .userInitiated)
    private var preparationInProgress = false
    private var launchStarted = false
    private var cancelled = false
    
    override func viewDidLoad() {
        super.viewDidLoad()

        guard let containerUrl = ApiEnvironment.containerURL else {
            return
        }
        if localWipeMarkerExists(rootPath: containerUrl.path) || profileDataAccess(rootPath: containerUrl.path) != .allowed {
            let extensionContext = self.extensionContext
            DispatchQueue.main.async {
                extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError, userInfo: nil))
            }
            return
        }
        let logger = Logger(rootPath: containerUrl.path, basePath: containerUrl.path + "/logs")
        logger.logToConsole = false
        logger.logToFile = true
        Logger.setSharedLogger(logger)

        setEnglishCatalogCopyDirectory(ApiEnvironment.containerURL)
        MediaBox.encryptsNewMediaByDefault = true
        installTelegramThemeHooks(); Window.installLoomBridge()
        ImageDecodeClient.shared.prewarm()
        if LottieRenderPool.shared == nil {
            LottieRenderPool.install(log: { text in
                Logger.shared.log("LottieRender", text)
            }).prewarm()
        }
        makeLottieRenderer = { data, color, fitz in
            LottieRenderPool.shared?.makeRenderer(data: data, options: LottieRenderOptions(fitzModifier: fitz, color: color.map { [Double($0.sRGB.redComponent), Double($0.sRGB.greenComponent), Double($0.sRGB.blueComponent)] }))
        }
        LoomCompilerClient.install()
        LoomImagePipeline.deliverOnMain = ImageDecodeMainDelivery.shared.deliver; LoomImagePipeline.redrawScope = { ImageDecodeRedraw.perform($0) }
        System.updateScaleFactor(Platform.current.screens.main?.backingScaleFactor ?? 1)
        try! PasscodeEnvironment.shared.configure(PasscodeConfiguration(appGroupIdentifier: ApiEnvironment.group, processRole: .appExtension, keychainScope: ApiEnvironment.keychainScope))
        configureDatabaseDeviceKey()
        initializeAccountManagement()

        self.openAccountsMetadataAndLaunch(containerUrl: containerUrl)
    }

    private func deliverPreparation(_ completion: @escaping (ShareViewController) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.cancelled, !self.launchStarted else {
                return
            }
            self.preparationInProgress = false
            completion(self)
        }
    }

    private func cancelLaunch() {
        cancelled = true
        extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError, userInfo: nil))
    }

    private func completeLaunch(accountManager: AccountManager<TelegramAccountManagerTypes>, encryptionParameters: ValueBoxEncryptionParameters, appEncryption: AppEncryptionParameters) {
        deliverPreparation { controller in
            controller.launchStarted = true
            controller.launchExtension(accountManager: accountManager, encryptionParameters: encryptionParameters, appEncryption: appEncryption)
        }
    }

    private func refuseAccountsMetadata(_ status: AppEncryptionStatus, containerUrl: URL) {
        deliverPreparation { controller in
            controller.presentAccountsMetadataFailure(status, containerUrl: containerUrl)
        }
    }

    private func presentAccountsMetadataFailure(_ status: AppEncryptionStatus, containerUrl: URL) {
        telegramUpdateTheme(updateTheme(with: ThemePaletteSettings.defaultTheme), window: nil, animated: false)
        let passlock = SEPasslockController(status: status, verificationQueue: preparationQueue, checkNextValue: { _ in
            return status
        }, retry: { [weak self] in
            let accountsMetadataPath = containerUrl.path + "/accounts-metadata"
            let probe = probeAccountsMetadata(rootPath: containerUrl.path, basePath: accountsMetadataPath, owner: false)
            if case let .blocked(status) = accountsMetadataAccess(deviceKey: probe.deviceKey, database: probe.database, guardDatabase: probe.guardDatabase, owner: false, deviceKeyVerified: { false }) {
                return status
            }
            self?.deliverPreparation { controller in
                if let passlock = controller.passlock {
                    passlock.view.removeFromSuperview()
                    controller.passlock = nil
                }
                controller.openAccountsMetadataAndLaunch(containerUrl: containerUrl)
            }
            return .ok
        }, cancelImpl: { [weak self] in
            self?.cancelLaunch()
        })
        self.passlock = passlock
        passlock.view.frame = self.view.bounds
        self.view.addSubview(passlock.view)
    }

    private func openAccountsMetadataAndLaunch(containerUrl: URL) {
        guard !preparationInProgress, !launchStarted, !cancelled else {
            return
        }
        preparationInProgress = true
        preparationQueue.async { [weak self] in
            self?.prepareAccountsMetadataAndLaunch(containerUrl: containerUrl)
        }
    }

    private func prepareAccountsMetadataAndLaunch(containerUrl: URL) {
        let rootPath = containerUrl.path
        let accountsMetadataPath = containerUrl.path + "/accounts-metadata"
        let probe = probeAccountsMetadata(rootPath: rootPath, basePath: accountsMetadataPath, owner: false)
        let accountsMetadataEncryption: ValueBoxEncryptionParameters?
        switch accountsMetadataAccess(deviceKey: probe.deviceKey, database: probe.database, guardDatabase: probe.guardDatabase, owner: false, deviceKeyVerified: { false }) {
        case .encrypted:
            guard let parameters = probe.encryptionParameters else {
                self.refuseAccountsMetadata(.deviceKeyUnavailable, containerUrl: containerUrl)
                return
            }
            accountsMetadataEncryption = parameters
        case .plaintext:
            accountsMetadataEncryption = nil
        case let .blocked(status):
            self.refuseAccountsMetadata(status, containerUrl: containerUrl)
            return
        }
        guard let accountManager = AccountManager<TelegramAccountManagerTypes>.openReadOnly(basePath: accountsMetadataPath, useCaches: true, removeDatabaseOnError: false, accessChallenge: makeAccountManagerAccessChallenge(basePath: accountsMetadataPath, isTemporary: false, isReadOnly: true), encryptionParameters: accountsMetadataEncryption) else {
            self.refuseAccountsMetadata(.databaseUnavailable, containerUrl: containerUrl)
            return
        }
        accountManager.mediaBox.protect(directory: containerUrl.path + "/Wallpapers")
        accountManager.mediaBox.protect(directory: containerUrl.path + "/lottie-animations")

        let themeSemaphore = DispatchSemaphore(value: 0)
        var themeSettings: ThemePaletteSettings = ThemePaletteSettings.defaultTheme
        _ = (themeSettingsView(accountManager: accountManager) |> take(1)).start(next: { settings in
            themeSettings = settings
            themeSemaphore.signal()
        })
        themeSemaphore.wait()
        
        var localization: LocalizationSettings? = nil
        let localizationSemaphore = DispatchSemaphore(value: 0)
        _ = (accountManager.transaction { transaction in
            localization = transaction.getSharedData(SharedDataKeys.localizationSettings)?.get(LocalizationSettings.self)
            localizationSemaphore.signal()
        }).start()
        localizationSemaphore.wait()
        
        let appEncryption = AppEncryptionParameters(path: rootPath)

        var legacyPasscode: String?
        let challengeSemaphore = DispatchSemaphore(value: 0)
        _ = (accountManager.transaction { transaction in
            switch transaction.getAccessChallengeData() {
            case let .numericalPassword(value), let .plaintextPassword(value):
                legacyPasscode = value.isEmpty ? nil : value
            default:
                legacyPasscode = nil
            }
            challengeSemaphore.signal()
        }).start()
        challengeSemaphore.wait()
        let requiredLegacyPasscode = legacyPasscode.flatMap { appEncryption.hasPasscode() ? nil : $0 }

        let parameters: ValueBoxEncryptionParameters?
        if requiredLegacyPasscode == nil, !appEncryption.hasPasscode(), let decrypted = appEncryption.decrypt() {
            parameters = databaseEncryptionParameters(decrypted)
        } else {
            parameters = nil
        }
        let status = parameters == nil ? appEncryption.status() : .ok
        let passcode: AppPasscodeState = requiredLegacyPasscode != nil ? .set : appEncryption.passcodeState()
        deliverPreparation { controller in
            if let localization {
                applyUILocalization(localization)
            }
            telegramUpdateTheme(updateTheme(with: themeSettings), window: nil, animated: false)
            controller.presentAccountsMetadata(accountManager: accountManager, appEncryption: appEncryption, requiredLegacyPasscode: requiredLegacyPasscode, parameters: parameters, status: status, passcode: passcode)
        }
    }

    private func presentAccountsMetadata(accountManager: AccountManager<TelegramAccountManagerTypes>, appEncryption: AppEncryptionParameters, requiredLegacyPasscode: String?, parameters: ValueBoxEncryptionParameters?, status: AppEncryptionStatus, passcode: AppPasscodeState) {
        if let parameters {
            launchStarted = true
            launchExtension(accountManager: accountManager, encryptionParameters: parameters, appEncryption: appEncryption)
        } else {
            let launchWithoutPasscode: (Bool) -> AppEncryptionStatus = { [weak self] legacyPasscodeVerified in
                appEncryption.applyPasscode(AppEncryptionParameters.defaultKey())
                let status = appEncryption.status()
                if status == .ok, requiredLegacyPasscode == nil || legacyPasscodeVerified, !appEncryption.hasPasscode(), let params = appEncryption.decrypt(), let parameters = databaseEncryptionParameters(params) {
                    self?.completeLaunch(accountManager: accountManager, encryptionParameters: parameters, appEncryption: appEncryption)
                    return .ok
                }
                guard status == .ok else {
                    return status
                }
                return (requiredLegacyPasscode != nil && !legacyPasscodeVerified) || appEncryption.passcodeState() == .set ? .wrongPasscode : .deviceKeyUnavailable
            }

            self.passlock = SEPasslockController(status: status, verificationQueue: preparationQueue, passcode: passcode, passcodeState: {
                return requiredLegacyPasscode != nil ? .set : appEncryption.passcodeState()
            }, checkNextValue: { [weak self] passcode in
                guard passcode != AppEncryptionParameters.defaultKey() else {
                    return .wrongPasscode
                }
                if let requiredLegacyPasscode {
                    guard passcode == requiredLegacyPasscode else {
                        return .wrongPasscode
                    }
                    if appEncryption.hasPasscode() {
                        appEncryption.applyPasscode(passcode)
                    }
                } else {
                    appEncryption.applyPasscode(passcode)
                }
                if let params = appEncryption.decrypt(), let parameters = databaseEncryptionParameters(params) {
                    self?.completeLaunch(accountManager: accountManager, encryptionParameters: parameters, appEncryption: appEncryption)
                    return .ok
                }
                let status = appEncryption.status()
                return status == .ok ? launchWithoutPasscode(true) : status
            }, retry: {
                return launchWithoutPasscode(false)
            }, cancelImpl: { [weak self] in
                self?.cancelLaunch()
            })
            
            self.passlock!.view.frame = self.view.bounds
            self.view.addSubview(self.passlock!.view)
        }
    }

    
    private func launchExtension(accountManager: AccountManager<TelegramAccountManagerTypes>, encryptionParameters: ValueBoxEncryptionParameters, appEncryption: AppEncryptionParameters) {
        
        
        let extensionContext = self.extensionContext!

        let containerUrl = ApiEnvironment.containerURL!
        
        let rootPath = containerUrl.path

        let application = Platform.current.application
        let appData: Signal<Data?, NoError> = Signal { subscriber in
            subscriber.putNext(ApiEnvironment.appData(certificateDigest: application.signingCertificateDigest))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(.concurrentBackgroundQueue())
        
        let networkArguments = NetworkInitializationArguments(apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash, languagesCategory: ApiEnvironment.language, appVersion: ApiEnvironment.version, voipMaxLayer: 90, voipVersions: [], appData: appData, externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in return .complete() }, autolockDeadine: .single(nil), encryptionProvider: OpenSSLEncryptionProvider(), deviceModelName: ApiEnvironment.customDeviceModel ?? Platform.current.application.deviceModelName, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: RustNetworkEngineFactory())
        
        let sharedContext = SharedAccountContext(accountManager: accountManager, networkArguments: networkArguments, rootPath: rootPath, encryptionParameters: encryptionParameters, appEncryption: appEncryption, displayUpgradeProgress: { _ in })
        
      

        
        let rawAccounts = sharedContext.activeAccounts
            |> map { _, accounts, _ -> [Account] in
                return accounts.map({ $0.1 })
        }
        let _ = (sharedAccountInfos(accountManager: sharedContext.accountManager, accounts: rawAccounts)
            |> deliverOn(Queue())).start(next: { infos in
                storeAccountsData(rootPath: rootPath, accounts: infos)
            })
        
        
        
        let readyDisposable = MetaDisposable()
        _ = (self.context.get() |> mapToSignal { context -> Signal<AuthorizedApplicationContext?, NoError> in
            return .single(context)
            
            } |> deliverOnMainQueue).start(next: { context in
                assert(Queue.mainQueue().isCurrent())
                
                if let context = context {
                    context.rootController.load(frame: self.view.bounds)
                    
                    readyDisposable.set((context.rootController.ready.get() |> take(1)).start(next: { [weak context] _ in
                        guard let context = context else { return }
                        if let previous = self.contextValue?.rootController.view {
                            performSubviewRemoval(previous, animated: false)
                        }
                        let hasPrevious = self.contextValue != nil
                        self.contextValue = context
                        if let passlock = self.passlock {
                            performSubviewRemoval(passlock.view, animated: true)
                            self.passlock = nil
                        }
                        if let rootView = context.rootController.view {
                            rootView.frame = self.view.bounds
                            self.view.addSubview(rootView, positioned: .below, relativeTo: self.view.subviews.first)
                        }
                        context.rootController.appear(animated: hasPrevious)
                        
                    }))
                }
            })
        
        
        self.context.set(sharedContext.activeAccounts
            |> map { primary, _, _ -> Account? in
                return primary
            }
            |> distinctUntilChanged(isEqual: { lhs, rhs in
                if lhs !== rhs {
                    return false
                }
                return true
            })
            |> map { account in
                if let account = account {
                    let context = AccountContext(sharedContext: sharedContext, window: Window(contentRect: NSZeroRect, styleMask: [], backing: NSWindow.BackingStoreType.buffered, defer: true), account: account)
                    return AuthorizedApplicationContext(context: context, shareContext: extensionContext)
                    
                } else {
                    return nil
                }
            })
    }

}

