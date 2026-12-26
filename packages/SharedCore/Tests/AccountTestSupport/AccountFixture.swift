import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
#if canImport(OpenSSLEncryption)
import OpenSSLEncryption
private typealias Encryption = OpenSSLEncryptionProvider
#else
import EncryptionProvider
private typealias Encryption = PortableEncryptionProvider
#endif

public struct AccountFixture {
    public static let ownId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    public static let environment: Void = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
    }()

    private let root: String
    public let manager: AccountManager<TelegramAccountManagerTypes>

    public init(at root: String, manager: AccountManager<TelegramAccountManagerTypes>? = nil) {
        self.root = root
        self.manager = manager ?? AccountManager(basePath: root + "/accounts", isTemporary: false,
                                                isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
    }

    public func open(version: String, server: NetworkEngineFactory = SilentServer(), peerId: PeerId = ownId,
                     state: AuthorizedAccountState.State? = nil, methods: AccountAuxiliaryMethods? = nil,
                     fill: @escaping (Transaction) -> Void = { _ in }) -> Signal<Account, NoError> {
        session(version: version, server: server, methods: methods) { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2,
                                                        peerId: peerId, state: state, invalidatedChannels: []))
            fill(transaction)
        } |> mapToSignal { result -> Signal<Account, NoError> in
            guard case let .authorized(account) = result else { return .complete() }
            let media = account.postbox.mediaBox
            return combineLatest(media.storageBox.totalSize(), media.cacheStorageBox.totalSize()) |> map { _ in account }
        }
    }

    public func session(version: String, server: NetworkEngineFactory = SilentServer(), methods: AccountAuxiliaryMethods? = nil,
                        record: Signal<AccountRecordId, NoError>? = nil, prepare: @escaping (Transaction) -> Void) -> Signal<AccountResult, NoError> {
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false,
                                                       key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: version,
                                                     voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]),
                                                     externalRecaptchaRequestVerification: { _, _ in .complete() },
                                                     autolockDeadine: .single(nil),
                                                     encryptionProvider: Encryption(), deviceModelName: nil, useBetaFeatures: false,
                                                     isICloudEnabled: false, networkEngineFactory: server)
        let methods = methods ?? AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil },
                                                         fetchResourceMediaReferenceHash: { _ in .single(nil) },
                                                         prepareSecretThumbnailData: { _ in nil },
                                                         backgroundUpload: { _, _, _ in .single(nil) })
        let id = record ?? manager.transaction { transaction in
            transaction.createRecord([.environment(AccountEnvironmentAttribute(environment: .test))])
        }
        return id |> mapToSignal { id in
            openPostbox(basePath: self.root + "/" + accountRecordIdPathName(id) + "/postbox",
                        seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption,
                        timestampForAbsoluteTimeBasedOperations: 0,
                        isMainProcess: true, isTemporary: false, isReadOnly: false,
                        useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<AccountRecordId, NoError> in
                guard case let .postbox(postbox) = result else { return .complete() }
                return postbox.transaction { transaction in
                    prepare(transaction)
                    return id
                }
            } |> take(1)
        } |> mapToSignal { id in
            accountWithId(accountManager: self.manager, networkArguments: network, id: id,
                          encryptionParameters: encryption, supplementary: false, isSupportUser: false,
                          rootPath: self.root, beginWithTestingEnvironment: true,
                          backupData: nil, auxiliaryMethods: methods, shouldKeepAutoConnection: false)
        }
    }
}

open class SilentServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    public init() {}

    public let kind: NetworkEngineKind = .rust
    public let datacenterId = 2
    public var requestService: NetworkEngineRequestService { self }

    public func makeEngine(context: MTContext) -> NetworkEngine { self }
    public func makeSession(datacenterId: Int, role: NetworkEngineSessionRole,
                            usageCalculationInfo: MTNetworkUsageCalculationInfo?,
                            delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    public func setPaused(_ paused: Bool) {}
    public func setOnline(_ online: Bool) {}
    public func awaitLaunchLead() {}
    open func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    public func stop() {}
    open func add(_ request: NetworkEngineRequest) -> Disposable { EmptyDisposable }
}
