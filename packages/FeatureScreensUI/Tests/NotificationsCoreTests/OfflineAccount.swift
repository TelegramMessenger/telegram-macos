import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
#if canImport(OpenSSLEncryption)
import OpenSSLEncryption
private typealias Encryption = OpenSSLEncryptionProvider
#else
import EncryptionProvider
private typealias Encryption = PortableEncryptionProvider
#endif

struct OfflineAccount {
    static let ownId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private static let environment: Void = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
    }()

    let account: Account
    let manager: AccountManager<TelegramAccountManagerTypes>

    static func open(at root: String, server: UpdatesServer, in test: XCTestCase, _ fill: @escaping (Transaction) -> Void) throws -> OfflineAccount {
        _ = environment
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "NotificationsCoreTests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: Encryption(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: server)
        let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let ready = test.expectation(description: "Open the account")
        var opened: Account?
        let disposable = (manager.transaction { transaction -> AccountRecordId in
            transaction.createRecord([.environment(AccountEnvironmentAttribute(environment: .test))])
        } |> mapToSignal { id in
            openPostbox(basePath: root + "/" + accountRecordIdPathName(id) + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
                        isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<AccountRecordId, NoError> in
                guard case let .postbox(postbox) = result else { return .complete() }
                return postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: ownId, state: .init(pts: 1, qts: 0, date: 1, seq: 1), invalidatedChannels: []))
                    fill(transaction)
                    return id
                }
            } |> take(1)
        } |> mapToSignal { id in
            accountWithId(accountManager: manager, networkArguments: network, id: id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root, beginWithTestingEnvironment: true,
                          backupData: nil, auxiliaryMethods: methods, shouldKeepAutoConnection: false)
        } |> mapToSignal { result -> Signal<Account, NoError> in
            guard case let .authorized(account) = result else { return .complete() }
            let media = account.postbox.mediaBox
            return combineLatest(media.storageBox.totalSize(), media.cacheStorageBox.totalSize()) |> map { _ in account }
        } |> take(1) |> deliverOnMainQueue).start(next: { account in
            opened = account
            ready.fulfill()
        })
        test.wait(for: [ready], timeout: 30)
        disposable.dispose()
        return OfflineAccount(account: try XCTUnwrap(opened), manager: manager)
    }
}

final class UpdatesServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    private enum Wire {
        static let getDifference = int(432207715), differenceEmpty = int(1567990072), updateShortMessage = int(826001400), updateShort = int(2027216577), updateDeleteMessages = int(-1576161051), vector = int(481674261), silent: Int32 = 1 << 13

        static func int(_ value: Int32) -> Data { Data((0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        static func string(_ text: String) -> Data {
            let bytes = [UInt8(text.utf8.count)] + Array(text.utf8)
            return Data(bytes + [UInt8](repeating: 0, count: (4 - bytes.count % 4) % 4))
        }
    }

    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let sinks = Atomic<[NetworkEngineUpdateSink]>(value: []), lastPts = Atomic<Int32>(value: 1)

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) { _ = sinks.modify { $0 + [sink] } }
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        guard request.payload.prefix(4) == Wire.getDifference else { return EmptyDisposable }
        Queue.concurrentDefaultQueue().async {
            let result = request.parse(Wire.differenceEmpty + Wire.int(1) + Wire.int(1))!
            request.completed(.success(NetworkEngineResponse(result: result, info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0))))
        }
        return EmptyDisposable
    }

    func send(_ text: String, from user: PeerId, id: Int32, silent: Bool = false) {
        let pts = lastPts.modify { $0 + 1 }, now = Int32(Date().timeIntervalSince1970), author = user.id._internalGetInt64Value()
        let head = [silent ? Wire.silent : 0, id, Int32(truncatingIfNeeded: author), Int32(truncatingIfNeeded: author >> 32)].map(Wire.int).reduce(Wire.updateShortMessage, +)
        receive([pts, 1, now].map(Wire.int).reduce(head + Wire.string(text), +))
    }

    func delete(_ ids: [Int32]) {
        let count = Int32(ids.count), pts = lastPts.modify { $0 + count }, head = Wire.updateShort + Wire.updateDeleteMessages + Wire.vector
        receive(([count] + ids + [pts, count, Int32(Date().timeIntervalSince1970)]).map(Wire.int).reduce(head, +))
    }

    private func receive(_ data: Data) {
        let update = Serialization().parseMessage(data)!
        sinks.with { $0 }.forEach { $0.networkSessionDidReceive(message: update) }
    }
}
