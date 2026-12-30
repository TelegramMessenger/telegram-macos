import Foundation
import NetworkPrimitives
import SwiftSignalKit
@_spi(Testing) import TelegramCore
#if canImport(OpenSSLEncryption)
import OpenSSLEncryption
private typealias Encryption = OpenSSLEncryptionProvider
#else
import EncryptionProvider
private typealias Encryption = PortableEncryptionProvider
#endif

open class OfflineServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    public let kind: NetworkEngineKind = .rust
    public let datacenterId = 2
    public var requestService: NetworkEngineRequestService { self }

    public init() {}
    public func makeEngine(context: MTContext) -> NetworkEngine { self }
    public func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    public func setPaused(_ paused: Bool) {}
    public func setOnline(_ online: Bool) {}
    public func awaitLaunchLead() {}
    public func stop() {}
    open func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    open func add(_ request: NetworkEngineRequest) -> Disposable { EmptyDisposable }
}

public struct OfflineAccount {
    public typealias Manager = AccountManager<TelegramAccountManagerTypes>
    public struct NotOpened: Error {}

    public static let ownId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    public static let encryption = EngineValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
    public static let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
    public static let environment: Logger = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
        return logger
    }()

    public let account: Account
    public let manager: Manager

    public static func drainDatabaseQueue() { EngineTestDatabase.sharedQueue.sync {} }

    public static func removeAccountDirectory(_ root: URL) {
        Manager.sharedQueue.sync {}
        EngineTestDatabase.sharedQueue.sync { try? FileManager.default.removeItem(at: root) }
    }

    public static func manager(at root: String, folder: String? = "accounts", isTemporary: Bool = false, useCaches: Bool = true) -> Manager {
        _ = environment
        let path = folder.map { root + "/" + $0 } ?? root
        return Manager(basePath: path, isTemporary: isTemporary, isReadOnly: false, useCaches: useCaches, removeDatabaseOnError: true,
                       accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
    }

    public static func network(_ server: NetworkEngineFactory = OfflineServer()) -> NetworkInitializationArguments {
        NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "Tests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                       externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                       encryptionProvider: Encryption(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: server)
    }

    public static func open(at root: String, server: NetworkEngineFactory = OfflineServer(), manager shared: Manager? = nil, ownId: EnginePeer.Id = ownId, state: AuthorizedAccountState.State? = nil,
                            methods: AccountAuxiliaryMethods = methods) throws -> OfflineAccount {
        try open(at: root, server: server, manager: shared, ownId: ownId, state: state, methods: methods) { _ in }
    }

    @_spi(Testing) public static func open(at root: String, server: NetworkEngineFactory = OfflineServer(), manager shared: Manager? = nil, ownId: EnginePeer.Id = ownId, state: AuthorizedAccountState.State? = nil,
                                           methods: AccountAuxiliaryMethods = methods, _ fill: @escaping (EngineTestTransaction) -> Void) throws -> OfflineAccount {
        let manager = shared ?? manager(at: root)
        let id = manager.transaction { $0.createRecord([.environment(AccountEnvironmentAttribute(environment: .test))]) } |> mapToSignal { id in
            stored(at: root + "/" + accountRecordIdPathName(id) + "/postbox", isTemporary: false) |> mapToSignal { postbox in
                postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: ownId, state: state, invalidatedChannels: []))
                    fill(transaction)
                    return id
                }
            } |> take(1)
        }
        guard case let .authorized(account) = try open(id, at: root, manager, server, methods) else { throw NotOpened() }
        return OfflineAccount(account: account, manager: manager)
    }

    public static func openSignIn(at root: String, server: NetworkEngineFactory = OfflineServer(), manager: Manager) throws -> UnauthorizedAccount {
        let id = manager.transaction { $0.createAuth([.environment(AccountEnvironmentAttribute(environment: .test))]) } |> mapToSignal { record in record.map { .single($0.id) } ?? .complete() }
        guard case let .unauthorized(account) = try open(id, at: root, manager, server, methods) else { throw NotOpened() }
        return account
    }

    @_spi(Testing) public static func database(at path: String) throws -> EngineTestDatabase {
        initializeAccountManagement()
        return try first(stored(at: path, isTemporary: true) |> mapToSignal { postbox in opened(postbox.mediaBox) |> map { postbox } })
    }

    private static func stored(at path: String, isTemporary: Bool) -> Signal<EngineTestDatabase, NoError> { TelegramEngine.openTestDatabase(path: path, isTemporary: isTemporary, encryptionParameters: encryption) }

    private static func opened(_ media: EngineRawMediaBox) -> Signal<Void, NoError> { combineLatest(media.storageBox.totalSize(), media.cacheStorageBox.totalSize()) |> map { _ in } }

    public static func first<T>(_ signal: Signal<T, NoError>, timeout: TimeInterval = 30) throws -> T {
        var value: T?
        let disposable = (signal |> take(1) |> deliverOnMainQueue).start(next: { value = $0 })
        defer { disposable.dispose() }
        let end = Date().addingTimeInterval(timeout)
        while value == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        guard let value else { throw NotOpened() }
        return value
    }

    private static func open(_ id: Signal<AccountRecordId, NoError>, at root: String, _ manager: Manager, _ server: NetworkEngineFactory, _ methods: AccountAuxiliaryMethods) throws -> AccountResult {
        try first(id |> mapToSignal { id in
            accountWithId(accountManager: manager, networkArguments: network(server), id: id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root, beginWithTestingEnvironment: true,
                          backupData: nil, auxiliaryMethods: methods, shouldKeepAutoConnection: false)
        } |> mapToSignal { result -> Signal<AccountResult, NoError> in
            switch result {
            case let .authorized(account): return opened(account.postbox.mediaBox) |> map { result }
            case let .unauthorized(account): return opened(account.postbox.mediaBox) |> map { result }
            case .upgrading: return .complete()
            }
        })
    }
}
