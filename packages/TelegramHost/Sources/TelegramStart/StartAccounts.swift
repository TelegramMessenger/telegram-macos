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
        let temporary = folder.appendingPathComponent("temporary-media")
        do { try FileManager.default.removeItem(at: temporary) } catch CocoaError.fileNoSuchFile {} catch { warn("temporary-media could not be emptied: \(error)") }
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        temporaryMediaFolder = temporary.path + "/"
        let (key, encryption) = try DatabaseKey.open(in: folder, secrets: Platform.current.secrets, warn: warn), root = folder.path, logger = Logger(rootPath: root, basePath: root + "/logs")
        logger.logToConsole = false
        logger.logToFile = UserDefaults.standard.bool(forKey: "enablelogs")
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
        prepareAccountMedia()
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts-metadata", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {}), encryptionParameters: encryption)
        let network = NetworkInitializationArguments(
            apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash, languagesCategory: ApiEnvironment.language, appVersion: ApiEnvironment.version, voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
            externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil), encryptionProvider: PortableEncryptionProvider(),
            deviceModelName: Platform.current.application.deviceModelName, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: RustNetworkEngineFactory())
        let account = { (entry: AccountEntry) in
            accountWithId(accountManager: manager, networkArguments: network, id: entry.id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root,
                          beginWithTestingEnvironment: entry.isTesting, backupData: nil, auxiliaryMethods: telegramAccountAuxiliaryMethods, encryptsDatabase: true)
        }
        let shared = StartShared(accountManager: manager, key: key, lock: lock, listener: listener)
        shared.openAccounts(with: OpenAccounts.Host(open: account, openSignIn: account, setup: {
            setupAccount($0, fetchCachedResourceRepresentation: fetchCachedResourceRepresentation, transformOutgoingMessageMedia: transformOutgoingMessageMedia)
        }, cleanup: {
            managedCleanupAccounts(networkArguments: network, accountManager: manager, rootPath: root, auxiliaryMethods: telegramAccountAuxiliaryMethods, encryptionParameters: encryption)
        }, signsInToTest: usesTestServers))
        return shared
    }
}
