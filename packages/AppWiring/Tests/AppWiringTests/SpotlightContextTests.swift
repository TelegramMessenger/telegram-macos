@testable import AppWiring
import Foundation
import HiddenChats
import NetworkPrimitives
import PlatformServices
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

final class SpotlightContextTests: XCTestCase {
    private final class Index: PlatformSearchIndex {
        var onRequest: ((PlatformSearchRequest) -> Void)?
        private let lock = NSLock()
        private var kept: [String: PlatformSearchEntry] = [:], seen: Set<String> = []

        func update(_ entries: [PlatformSearchEntry]) {
            lock.withLock {
                for entry in entries {
                    kept[entry.id] = entry
                    seen.insert(entry.title)
                }
            }
        }

        func remove(ids: [String]) { lock.withLock { ids.forEach { kept[$0] = nil } } }
        var titles: [String] { lock.withLock { kept.values.map(\.title).sorted() } }
        var everShown: Set<String> { lock.withLock { seen } }
        var ids: [String] { lock.withLock { kept.keys.sorted() } }
    }

    private static let environment: Void = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
    }()

    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("spotlight-" + UUID().uuidString)
    private let root = SpotlightContextTests.folder.appendingPathComponent(UUID().uuidString).path

    override class func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }
    private let index = Index()
    private var manager: AccountManager<TelegramAccountManagerTypes>!
    private var accounts: [Account] = []

    override func setUpWithError() throws {
        _ = Self.environment
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts-metadata", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                              accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        HiddenChatsStorage.accountManager = manager
    }

    override func tearDownWithError() throws {
        accounts.forEach { HiddenChatsContext.remove(accountId: $0.id) }
        HiddenChatsStorage.accountManager = nil
        (accounts, manager) = ([], nil)
    }

    private func user(_ id: Int64, _ name: String) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
                     restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                     subscriberCount: nil, verificationIconFileId: nil)
    }

    private func value<T>(_ signal: Signal<T, NoError>) throws -> T {
        let ready = expectation(description: "value")
        var result: T?
        let disposable = (signal |> take(1) |> deliverOnMainQueue).start(next: {
            result = $0
            ready.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [ready], timeout: 30)
        return try XCTUnwrap(result)
    }

    private func finish(_ signal: Signal<Never, NoError>) {
        let ready = expectation(description: "end")
        let disposable = (signal |> deliverOnMainQueue).start(completed: { ready.fulfill() })
        wait(for: [ready], timeout: 30)
        disposable.dispose()
    }

    private func open(_ own: Int64, _ name: String, recent: [TelegramUser]) throws -> Account {
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "AppWiringTests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: Encryption(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: SilentNetwork())
        let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let me = user(own, name), root = root, manager = manager!
        let account = try value(manager.transaction { $0.createRecord([.environment(AccountEnvironmentAttribute(environment: .test))]) } |> mapToSignal { id in
            openPostbox(basePath: root + "/" + accountRecordIdPathName(id) + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
                        isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<AccountRecordId, NoError> in
                guard case let .postbox(postbox) = result else { return .complete() }
                return postbox.transaction { transaction in
                    transaction.updatePeersInternal([me] + recent, update: { $1 })
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: me.id, state: nil, invalidatedChannels: []))
                    return id
                }
            } |> take(1)
        } |> mapToSignal { id in
            accountWithId(accountManager: manager, networkArguments: network, id: id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root, beginWithTestingEnvironment: true,
                          backupData: nil, auxiliaryMethods: methods, shouldKeepAutoConnection: false)
        } |> mapToSignal { result -> Signal<Account, NoError> in
            guard case let .authorized(account) = result else { return .complete() }
            return .single(account)
        })
        accounts.append(account)
        for peer in recent { _ = try value(TelegramEngine(account: account).peers.addRecentlySearchedPeer(peerId: peer.id)) }
        return account
    }

    private func hide(_ peers: [TelegramUser], in account: Account) {
        finish(HiddenChatsStorage.update(postbox: account.postbox, userId: account.peerId) { _ in HiddenChatsSettings(peerIds: peers.map(\.id)) })
    }

    private func waitForTitles(_ expected: [String], line: UInt = #line) {
        let end = Date().addingTimeInterval(20)
        while index.titles != expected, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(index.titles, expected, line: line)
    }

    func testTheRecentChatsOfEveryAccountAreFoundUntilItLogsOut() throws {
        let first = try open(1, "Ann", recent: [user(11, "Bob"), user(12, "Carl")]), second = try open(2, "Dora", recent: [user(11, "Bob")])
        let spotlights = SpotlightAccounts(index: index)
        spotlights.show([first, second], thumbnail: nil)
        waitForTitles(["Bob → Ann", "Bob → Dora", "Carl → Ann"])
        let found = index.ids.compactMap(parseSpotlightIdentifier)
        XCTAssertEqual(Set(found), [SpotlightIdentifier(recordId: first.id, peerId: user(11, "").id), SpotlightIdentifier(recordId: first.id, peerId: user(12, "").id),
                                    SpotlightIdentifier(recordId: second.id, peerId: user(11, "").id)])
        spotlights.show([second], thumbnail: nil)
        waitForTitles(["Bob → Dora"])
        spotlights.show([], thumbnail: nil)
        waitForTitles([])
    }

    func testAHiddenChatIsNeverShownAndGoesAwayWhenItIsHidden() throws {
        let bob = user(11, "Bob"), carl = user(12, "Carl"), eve = user(13, "Eve")
        let account = try open(1, "Ann", recent: [bob, carl, eve])
        hide([eve], in: account)
        let spotlights = SpotlightAccounts(index: index)
        spotlights.show([account], thumbnail: nil)
        waitForTitles(["Bob → Ann", "Carl → Ann"])
        hide([eve, carl], in: account)
        waitForTitles(["Bob → Ann"])
        XCTAssertFalse(index.everShown.contains("Eve → Ann"))
        hide([eve], in: account)
        waitForTitles(["Bob → Ann", "Carl → Ann"])
        XCTAssertFalse(index.everShown.contains("Eve → Ann"))
        withExtendedLifetime(spotlights) {}
    }

    func testTheEntriesGoWithTheirOwner() throws {
        let account = try open(1, "Ann", recent: [user(11, "Bob")])
        var spotlights: SpotlightAccounts? = SpotlightAccounts(index: index)
        spotlights?.show([account], thumbnail: nil)
        waitForTitles(["Bob → Ann"])
        spotlights = nil
        waitForTitles([])
    }

    func testOnlyAnIdentifierOfOursIsRead() {
        let identifier = SpotlightIdentifier(recordId: AccountRecordId(rawValue: -5), peerId: user(7, "").id)
        XCTAssertEqual(parseSpotlightIdentifier(identifier.stringValue), identifier)
        for text in ["", "accountId=1", "source=peerId:1", "accountId=x&source=peerId:1", "accountId=1&source=peerId:x", "accountId=1&source=chat:1", "accountId=1&source=peerId:1:2"] {
            XCTAssertNil(parseSpotlightIdentifier(text), text)
        }
    }
}

private final class SilentNetwork: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}
    func add(_ request: NetworkEngineRequest) -> Disposable { EmptyDisposable }
}
