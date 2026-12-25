import Foundation
import LoomCompiler
import LoomCore
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import StoryContent
#if canImport(OpenSSLEncryption)
import OpenSSLEncryption
private typealias Encryption = OpenSSLEncryptionProvider
#else
import EncryptionProvider
private typealias Encryption = PortableEncryptionProvider
#endif

func storyStageDocument() throws -> Document {
    let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return try LoomCompiler.compile(String(contentsOf: package.appendingPathComponent("Sources/StoriesUI/Loom/stories.viewer.stage.loom"), encoding: .utf8))
}

func author(_ id: Int64, username: String? = nil) -> EnginePeer {
    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id))
    return .user(TelegramUser(id: peerId, accessHash: .personal(id), firstName: "Author", lastName: nil, username: username, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
}

func story(id: Int32 = 1, timestamp: Int32 = 0, isPublic: Bool = true, protected: Bool = false, username: String? = "storyowner", isMy: Bool = false) -> StoryContentItem {
    let media = TelegramMediaImage(imageId: MediaId(namespace: 0, id: Int64(id)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    let item = EngineStoryItem(id: id, timestamp: timestamp, expirationTimestamp: Int32.max, media: EngineMedia(media), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: isPublic, isPending: false, isCloseFriends: !isPublic, isContacts: false, isSelectedContacts: false, isForwardingDisabled: protected, isEdited: false, isMy: isMy, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: [])
    return StoryContentItem(position: nil, dayCounters: nil, peer: author(100, username: username), storyItem: item, itemPeer: nil)
}

final class StoryServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let log = Atomic<[Data]>(value: [])
    var requests: [Data] { log.with { $0 } }

    static func incrementStoryViews(userId: Int32, ids: [Int32]) -> Data { payload(-1308456197, userId, ids) }
    static func getStoriesViews(userId: Int32, ids: [Int32]) -> Data { payload(685862088, userId, ids) }

    private static func payload(_ function: Int32, _ userId: Int32, _ ids: [Int32]) -> Data {
        let inputPeerUser: Int32 = -571955892, vector: Int32 = 481674261
        let words = [function, inputPeerUser, userId, 0, userId, 0, vector, Int32(ids.count)] + ids
        return Data(words.flatMap { word in (0 ..< 4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } })
    }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        _ = log.modify { $0 + [request.payload] }
        return EmptyDisposable
    }
}

class StoryTestCase: XCTestCase {
    static let ownId = author(100).id
    private static let environment: Void = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
    }()

    let server = StoryServer()
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() {
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    func open(_ fill: @escaping (Transaction) -> Void) throws -> Account {
        _ = Self.environment
        let root = root.path
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "StoryContentTests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: Encryption(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: server)
        let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        return try first(manager.transaction { transaction -> AccountRecordId in
            transaction.createRecord([.environment(AccountEnvironmentAttribute(environment: .test))])
        } |> mapToSignal { id in
            openPostbox(basePath: root + "/" + accountRecordIdPathName(id) + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
                        isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<AccountRecordId, NoError> in
                guard case let .postbox(postbox) = result else { return .complete() }
                return postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: Self.ownId, state: nil, invalidatedChannels: []))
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
        })
    }

    func first<T>(_ signal: Signal<T, NoError>, line: UInt = #line) throws -> T {
        var result: T?
        let disposable = (signal |> take(1) |> deliverOnMainQueue).start(next: { result = $0 })
        defer { disposable.dispose() }
        wait("a value", line: line) { result != nil }
        return try XCTUnwrap(result, line: line)
    }

    func read<T>(_ account: Account, _ body: @escaping (Transaction) -> T) throws -> T {
        try first(account.postbox.transaction(body))
    }

    func wait(_ what: String, line: UInt = #line, until done: () -> Bool) {
        let end = Date().addingTimeInterval(30)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertTrue(done(), what, line: line)
    }
}
