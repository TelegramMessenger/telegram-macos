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
    static let chatId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(13))
    private static let environment: Void = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
    }()

    let account: Account
    let manager: AccountManager<TelegramAccountManagerTypes>

    static func open(at root: String, server: TranslationServer, in test: XCTestCase, _ fill: @escaping (Transaction) -> Void) throws -> OfflineAccount {
        _ = environment
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "ChatTranslationTests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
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
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: ownId, state: nil, invalidatedChannels: []))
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

final class TranslationServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    enum Subject: Equatable { case messages([Int32]), texts([String]), summary(Int32) }
    struct Request: Equatable {
        let subject: Subject, language: String
        var tone: String?
    }
    enum Answer { case texts([String]), failure(String) }

    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    var answer: ((Request) -> Answer?)?
    private let log = Atomic<[Request]>(value: [])
    var requests: [Request] { log.with { $0 } }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        var reader = WireReader(request.payload)
        guard let subject = reader.request() else { return EmptyDisposable }
        _ = log.modify { $0 + [subject] }
        guard let answer = answer?(subject) else { return EmptyDisposable }
        Queue.concurrentDefaultQueue().async {
            let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)
            switch answer {
            case let .failure(text): request.completed(.failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: 420, errorDescription: text), info: info)))
            case let .texts(texts):
                if case .summary = subject.subject { return request.completed(.success(NetworkEngineResponse(result: request.parse(WireWriter.text(texts[0]))!, info: info))) }
                request.completed(.success(NetworkEngineResponse(result: request.parse(WireWriter.translation(texts))!, info: info)))
            }
        }
        return EmptyDisposable
    }
}

private enum Wire {
    static let vector: Int32 = 481674261, translateText: Int32 = -164244753, summarizeText: Int32 = -1413754042, textWithEntities: Int32 = 1964978502, translateResult: Int32 = 870003448
    static let peerLength = 12
}

private struct WireReader {
    private let bytes: [UInt8]
    private var offset = 0
    init(_ data: Data) { bytes = Array(data) }

    private mutating func int() -> Int32 {
        defer { offset += 4 }
        return (0 ..< 4).reduce(0) { $0 | Int32(bitPattern: UInt32(bytes[offset + $1]) << (8 * UInt32($1))) }
    }

    private mutating func string() -> String {
        let isLong = bytes[offset] == 254, start = offset + (isLong ? 4 : 1)
        let count = isLong ? Int(bytes[offset + 1]) | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3]) << 16 : Int(bytes[offset])
        offset = (start + count + 3) / 4 * 4
        return String(decoding: bytes[start ..< start + count], as: UTF8.self)
    }

    private mutating func text() -> String {
        offset += 4
        defer { offset += 8 }
        return string()
    }

    mutating func request() -> TranslationServer.Request? {
        guard bytes.count > 8 else { return nil }
        let function = int(), flags = int()
        if function == Wire.summarizeText {
            offset += Wire.peerLength
            let id = int()
            return .init(subject: .summary(id), language: flags & 1 == 0 ? "" : string())
        }
        guard function == Wire.translateText else { return nil }
        let subject: TranslationServer.Subject
        if flags & 1 != 0 {
            offset += Wire.peerLength + 4
            subject = .messages((0 ..< int()).map { _ in int() })
        } else {
            offset += 4
            subject = .texts((0 ..< int()).map { _ in text() })
        }
        return .init(subject: subject, language: string(), tone: flags & 4 == 0 ? nil : string())
    }
}

private enum WireWriter {
    private static func int(_ value: Int32) -> Data { Data((0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }

    static func text(_ text: String) -> Data {
        let bytes = Array(text.utf8)
        var data = Data([UInt8(bytes.count)]) + bytes
        while data.count % 4 != 0 { data.append(0) }
        return int(Wire.textWithEntities) + data + int(Wire.vector) + int(0)
    }

    static func translation(_ texts: [String]) -> Data { texts.map(text).reduce(int(Wire.translateResult) + int(Wire.vector) + int(Int32(texts.count)), +) }
}
