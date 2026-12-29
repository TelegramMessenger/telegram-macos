import ApiCredentials
import AppWiring
import BuildConfig
import EncryptionProvider
import FeatureScreensUI
import Foundation
import LottiePlayer
import MTProtoRustEngine
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMedia

final class StartFolder {
    static let name = Bundle.main.object(forInfoDictionaryKey: "DataFolder") as? String
    static let home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(name ?? "Telegram Desktop Loom")
    private static let own = "telegram.folder"
    static let kept: Set<String> = [own, "lock", "links.socket"]
    static let sqlitePathLimit = 512, longest = sqlitePathLimit - "/account-18446744073709551615/postbox/media/cache-storage/db/db_sqlite-reencrypt/db_sqlite-journal".utf8.count

    let url: URL, key: AppEncryptionParameters, encryption: ValueBoxEncryptionParameters?
    let share: StartShare, arrivals = ValuePipe<StartArrival>()
    let crashFolder: String, previousCrash: CrashMarker?
    private let hold: (lock: PlatformFileLock, listener: AnyObject?), secretsObservation = WalletSecrets.closeOnLock()

    init(_ folder: URL, links: [String] = [], files: [String] = [], activationToken: @escaping (String) -> Void = { _ in }, warn: @escaping (String) -> Void) throws {
        guard profileDataAccess(rootPath: folder.path) == .allowed else { throw TelegramStart.NewerProfile() }
        #if !os(Windows)
        guard folder.path.utf8.count <= Self.longest else { throw StartAccounts.FolderUnavailable(description: "The path of the data folder is \(folder.path.utf8.count) bytes long, Telegram can keep its data in a folder of up to \(Self.longest)") }
        #endif
        let isNew = PlatformFiles.kind(folder) == .missing || PlatformFiles.entries(folder).map(Self.kept.isSuperset) == true
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let share = StartShare(warn: warn) { [arrivals] in arrivals.putNext(.files($0)) }
        let hold = try StartLinks.hold(folder, links: links, files: files, openLinks: { [arrivals] in $0.forEach { arrivals.putNext(.link($0)) } }, openFiles: { share.receive($0) }, shown: { Platform.current.application.activate(ignoringOtherApps: true) }, activationToken: activationToken, warn: warn)
        if isNew { _ = PlatformFiles.save([], to: folder.appendingPathComponent(Self.own)) }
        let owned = Self.isOwn(folder)
        if owned {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try Self.finishErasing(folder, secrets: Platform.current.secrets, pagesIn: Self.isHome(folder) ? folder.deletingLastPathComponent() : nil)
            DispatchQueue.global(qos: .utility).async { _ = removeLocalWipeLeftovers(rootPath: folder.path) }
        }
        let temporary = folder.appendingPathComponent("temp/app")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temporary.path)
        crashFolder = owned ? folder.path : temporary.path
        armCrashMarker(folder: crashFolder)
        (key, encryption) = try DatabaseKey.open(in: folder, secrets: Platform.current.secrets, warn: warn)
        (url, self.hold, self.share) = (folder, hold, share)
        WalletSecrets.open(in: folder)
        let logger = Logger(rootPath: folder.path, basePath: ApiEnvironment.logsURL(in: folder).path)
        logger.logToConsole = false
        logger.logToFile = UserDefaults.standard.bool(forKey: "enablelogs")
        Logger.setSharedLogger(logger)
        previousCrash = takeCrashMarker(folder: crashFolder) { message in
            logger.log("CrashRecovery", message)
            warn(message)
        }
        TempBox.initializeShared(basePath: folder.path, processType: "app", launchSpecificId: .random(in: 0 ... .max))
        temporaryMediaFolder = TempBox.shared.tempDirectory().path + "/"
    }

    static func isMarked(_ folder: URL) -> Bool { PlatformFiles.kind(folder.appendingPathComponent(own)) == .file }

    static func isHome(_ folder: URL) -> Bool { folder.standardizedFileURL.path == home.standardizedFileURL.path }

    static func isOwn(_ folder: URL) -> Bool { isHome(folder) || isMarked(folder) }

    static func finishErasing(_ folder: URL, secrets: PlatformSecrets, pagesIn data: URL?, attempts: Int = 50) throws {
        var left: Error?
        if isLocalWipePending(rootPath: folder.path), let data {
            do { try DataRemoval.removePages(in: data, attempts: attempts) } catch { left = error }
        }
        let wipe = performPendingLocalWipe(rootPath: folder.path, keeping: kept, keepsMarker: left != nil) { _ in DatabaseKey.forget(in: folder, secrets: secrets) }
        guard wipe != .failed else { throw DatabaseKey.Failure.unerased }
        guard let left else { return }
        _ = removeLocalWipeLeftovers(rootPath: folder.path)
        throw left
    }

    func erase() -> Bool {
        guard Self.isOwn(url), writeLocalWipeMarker(rootPath: url.path) else { return false }
        _ = shredLocalDatabaseKey(rootPath: url.path) { [url] _ in DatabaseKey.forget(in: url, secrets: Platform.current.secrets) }
        return true
    }
}

enum StartAccounts {
    struct AlreadyRunning: Error, CustomStringConvertible { let description = "Telegram is already running with this folder" }
    struct FolderUnavailable: Error, CustomStringConvertible { let description: String }

    static func opening<Opened>(_ folder: URL, warn: (String) -> Void, _ open: () throws -> Opened) throws -> Opened {
        let unusable: Set<CocoaError.Code> = [.fileWriteNoPermission, .fileWriteVolumeReadOnly, .fileWriteOutOfSpace, .fileWriteFileExists]
        do { return try open() } catch let error where error is PlatformFileLock.Unavailable || (error as? CocoaError).map { unusable.contains($0.code) } == true {
            warn("\(error)")
            throw FolderUnavailable(description: "Telegram can't use \(folder.path). Check that the folder is yours and not read-only, and that the disk has room.")
        }
    }

    static func accessChallenge(_ key: AppEncryptionParameters) -> AccountManagerAccessChallenge {
        AccountManagerAccessChallenge(prepare: { _ in }, resolve: { _, _ in key.hasPasscode() ? .plaintextPassword(value: "") : PostboxAccessChallengeData.none }, finishInitialization: {})
    }

    static func open(_ folder: StartFolder, encryption: ValueBoxEncryptionParameters, usesTestServers: Bool) -> StartShared {
        let root = folder.url.path, key = folder.key
        initializeAccountManagement()
        prepareAccountMedia()
        startLottieCacheCleaner()
        let listCopy = AccountListCopy(in: folder.url.appendingPathComponent("accounts-metadata"))
        _ = listCopy.restore()
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts-metadata", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: accessChallenge(key), encryptionParameters: encryption)
        let wallpapers = "\(root)/\(ApiEnvironment.prefix)/Wallpapers", frames = "\(root)/\(ApiEnvironment.prefix)/lottie-animations"
        [wallpapers, frames].forEach(manager.mediaBox.protect)
        Queue.concurrentBackgroundQueue().after(MediaBox.migrationDelay) {
            [wallpapers, frames].forEach { _ = MediaBoxContent.removeUnreadableFiles(inDirectory: $0) }
            _ = MediaBoxContent.encryptPlainFiles(inDirectory: wallpapers)
        }
        _ = manager.accountRecords().start(next: { _ in listCopy.store() })
        let systemProxy = SystemProxyFollower(service: Platform.current.systemProxy, network: Platform.current.network, url: SystemProxyEngineFactory.telegram)
        ApiEnvironment.systemDeviceModel = Platform.current.application.deviceModelName
        let network = NetworkInitializationArguments(
            apiId: ApiEnvironment.apiId, apiHash: ApiEnvironment.apiHash, languagesCategory: ApiEnvironment.language, appVersion: ApiEnvironment.version, voipMaxLayer: OngoingCallContext.maxLayer, voipVersions: .supported, appData: .single(nil),
            externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil), encryptionProvider: PortableEncryptionProvider(),
            deviceModelName: ApiEnvironment.deviceModel, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: SystemProxyEngineFactory(RustNetworkEngineFactory(), follower: systemProxy))
        let account = { (entry: AccountEntry) in
            accountWithId(accountManager: manager, networkArguments: network, id: entry.id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root,
                          beginWithTestingEnvironment: entry.isTesting, backupData: nil, auxiliaryMethods: telegramAccountAuxiliaryMethods, encryptsDatabase: true)
        }
        let shared = StartShared(accountManager: manager, folder: folder, systemProxy: systemProxy)
        shared.openAccounts(with: OpenAccounts.Host(open: account, openSignIn: account, setup: setupMedia, upgrading: { [weak shared] in shared?.showUpgrade($0, $1) }, cleanup: {
            managedCleanupAccounts(networkArguments: network, accountManager: manager, rootPath: root, auxiliaryMethods: telegramAccountAuxiliaryMethods, encryptionParameters: encryption)
        }, signsInToTest: usesTestServers))
        shared.connectSpeech()
        shared.followDeviceName()
        shared.finishNewKey(encryption)
        return shared
    }
}
