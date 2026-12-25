import ApiCredentials
import EncryptionProvider
import Foundation
import MTProtoRustEngine
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMedia

enum StartAccounts {
    struct AlreadyRunning: Error, CustomStringConvertible { let description = "Telegram is already running with this folder" }

    static func open(in folder: URL, usesTestServers: Bool, links: [String], openLinks: @escaping ([String]) -> Void, warn: @escaping (String) -> Void) throws -> StartShared {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (lock, listener) = try StartLinks.hold(folder, links: links, openLinks: openLinks, warn: warn)
        let temporary = folder.appendingPathComponent("temp/app")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temporary.path)
        let (key, encryption) = try DatabaseKey.open(in: folder, secrets: Platform.current.secrets, warn: warn), root = folder.path, logger = Logger(rootPath: root, basePath: root + "/logs")
        TempBox.initializeShared(basePath: folder.path, processType: "app", launchSpecificId: .random(in: 0 ... .max))
        temporaryMediaFolder = TempBox.shared.tempDirectory().path + "/"
        logger.logToConsole = false
        logger.logToFile = UserDefaults.standard.bool(forKey: "enablelogs")
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
        MediaRenderHooks.install(MediaRenderHooks())
        prepareAccountMedia()
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts-metadata", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {}), encryptionParameters: encryption)
        let systemProxy = SystemProxyFollower(service: Platform.current.systemProxy, network: Platform.current.network, url: SystemProxyEngineFactory.telegram)
        ApiEnvironment.systemDeviceModel = Platform.current.application.deviceModelName
        let network = NetworkInitializationArguments(
            apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash, languagesCategory: ApiEnvironment.language, appVersion: ApiEnvironment.version, voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
            externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil), encryptionProvider: PortableEncryptionProvider(),
            deviceModelName: ApiEnvironment.deviceModel, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: SystemProxyEngineFactory(RustNetworkEngineFactory(), follower: systemProxy))
        let account = { (entry: AccountEntry) in
            accountWithId(accountManager: manager, networkArguments: network, id: entry.id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root,
                          beginWithTestingEnvironment: entry.isTesting, backupData: nil, auxiliaryMethods: telegramAccountAuxiliaryMethods, encryptsDatabase: true)
        }
        let shared = StartShared(accountManager: manager, key: key, lock: lock, listener: listener, systemProxy: systemProxy)
        shared.openAccounts(with: OpenAccounts.Host(open: account, openSignIn: account, setup: setupMedia, cleanup: {
            managedCleanupAccounts(networkArguments: network, accountManager: manager, rootPath: root, auxiliaryMethods: telegramAccountAuxiliaryMethods, encryptionParameters: encryption)
        }, signsInToTest: usesTestServers))
        shared.followDeviceName()
        return shared
    }
}
