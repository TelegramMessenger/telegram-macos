import Foundation
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import TelegramEngineBackend
import XCTest
#if canImport(OpenSSLEncryption)
import OpenSSLEncryption
private typealias Encryption = OpenSSLEncryptionProvider
#else
import EncryptionProvider
private typealias Encryption = PortableEncryptionProvider
#endif

final class SharePriceTests: XCTestCase {
    private final class SilentServer: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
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

    private final class Host: LoomShareHost {
        var submitted: [Int64: Int64]?
        var shareHasFolders: Bool { false }
        var shareHasLink: Bool { false }
        var shareIsSelectCallback: Bool { false }
        var shareIsDelivery: Bool { true }
        var shareDefaultSelectedIds: [Int64] { [] }
        var shareExcludedPeerIds: Set<Int64> { [] }
        var shareTopItems: (topSeparator: String, bottomSeparator: String, selectable: Bool, items: [(peer: Any, status: String?)])? { nil }
        var shareAIFolderId: Int32 { -1 }
        var shareAIFolderTitle: String { "" }
        func shareObserveAITargets(_ update: @escaping ([(id: Int32, title: String, status: String, peer: Any, date: Int32, badge: Bool)]) -> Void) -> () -> Void { {} }
        func shareFilterId(_ filter: Any) -> Int32 { 0 }
        func shareCanDisplayPeer(_ peer: Any) -> Bool { true }
        func shareCanPerformToCommunityChild(_ peer: Any) -> Bool { true }
        func shareFormatPresence(_ view: Any) -> Any? { nil }
        func sharePeerDisplay(_ peer: Any, rendered: Any?, presence: Any?, autoDeletion: Int32?) -> (title: String, tokenTitle: String, status: String, statusActive: Bool, isForum: Bool, countsTowardLimit: Bool) { ("", "", "", false, false, true) }
        func shareFilterStrangers(_ remote: [Any], query: String) -> [Any] { remote }
        func shareIsSavedMessagesQuery(_ query: String) -> Bool { false }
        func shareUpdateAvatars(_ peers: [Any]) {}
        func shareRegisterTopicIcon(key: String, fileId: Int64?, title: String, iconColor: Int32, isGeneral: Bool) {}
        func shareSearchUsed() {}
        func shareCopyLink() {}
        func shareLimitReached() {}
        func shareNavigated(_ kind: String) {}
        func shareResetPending() {}
        func sharePremiumRequired(peerId: Int64, text: String, button: String) {}
        func shareSendToAI(targetId: Int32, comment: String) -> Bool { false }
        func sharePickScheduleDate(_ done: @escaping (Int) -> Void) {}
        func shareShowEmoji(elementId: String, call: LoomCall, picked: @escaping (String, String?) -> Void) {}
        func shareTooltip(elementId: String, text: String, target: String?, call: LoomCall) {}
        func shareUpdateMentions(text: String, entities: Value, peerIds: [Int64], anchorId: String, call: LoomCall, picked: @escaping (String, Value) -> Void) {}
        func shareSelectRecipient(peerId: Int64, threadId: Int64?, comment: String, entities: Value, activation: String, paidStars: [Int64: Int64], balance: Int64?, reply: @escaping (String) -> Void) {}
        func shareSubmit(peerIds: [Int64], threadIds: [Int64: Int64], comment: String, entities: Value, mode: String, scheduleTimestamp: Int, activation: String, paidStars: [Int64: Int64], blocked: (failedIds: [String], target: String, targetId: String, waitSeconds: Int32?, blocker: String)?, restrictionPeerIds: [Int64], balance: Int64?, reply: @escaping (Value) -> Void) {
            submitted = paidStars
        }
    }

    private static let environment: Logger = {
        let logger = Logger(rootPath: "", basePath: "")
        (logger.logToFile, logger.logToConsole) = (false, false)
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
        return logger
    }()

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var engine: TelegramEngine!

    override func setUpWithError() throws {
        _ = Self.environment
        engine = TelegramEngine(account: try account())
    }

    override func tearDown() {
        engine = nil
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    private static func channel(_ value: Int64, broadcast: Bool = false, flags: TelegramChannelFlags = [], admin: Bool = false) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(value)), accessHash: nil, title: "Chat \(value)", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                        info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: admin ? TelegramChatAdminRights(rights: [.canBanUsers]) : nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
                        nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: StarsAmount(value: 50, nanos: 0), linkedMonoforumId: nil)
    }

    private static func user(_ value: Int64, flags: UserInfoFlags = []) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(value)), accessHash: nil, firstName: "Person \(value)", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    func testTheShareListShowsThePriceThatSendingTakes() throws {
        let cases: [(name: String, peer: Peer, personPrice: Int64?, price: Int64)] = [
            ("group of the owner", Self.channel(11, flags: [.isCreator]), nil, 0),
            ("group of an admin", Self.channel(12, admin: true), nil, 0),
            ("group of a member", Self.channel(13), nil, 50),
            ("channel of the owner", Self.channel(14, broadcast: true, flags: [.isCreator]), nil, 0),
            ("messages to a channel", Self.channel(15, flags: [.isMonoforum]), nil, 50),
            ("person who charges", Self.user(21), 100, 100),
            ("person who charges nothing", Self.user(22), 0, 0),
            ("person whose price is not known", Self.user(23), nil, 0),
            ("mutual contact with a price", Self.user(24, flags: [.mutualContact]), 100, 100),
            ("person who also asks for Premium", Self.user(25, flags: [.requirePremium]), 100, 100),
        ]
        let ready = expectation(description: "stored")
        let stored = engine.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([Self.user(1)] + cases.map(\.peer), update: { _, updated in updated })
            for item in cases where item.personPrice != nil {
                let asksPremium = (item.peer as? TelegramUser)?.flags.contains(.requirePremium) == true
                transaction.updatePeerCachedData(peerIds: [item.peer.id], update: { _, _ in CachedUserData().withUpdatedFlags(asksPremium ? .premiumRequired : []).withUpdatedSendPaidMessageStars(StarsAmount(value: item.personPrice!, nanos: 0)) })
            }
        } |> mapToSignal { [engine] in
            combineLatest(cases.map { engine!.peers.addRecentlySearchedPeer(peerId: $0.peer.id) })
        } |> deliverOnMainQueue
        let writing = stored.start(completed: { ready.fulfill() })
        waitForExpectations(timeout: 15)
        writing.dispose()

        let host = Host()
        let visibility = LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in true }
        let session = LoomShareSession(engine: engine, hooks: LoomAppDataAccountHooks(visibility: .single(visibility)), host: host)
        let call = LoomCall { _, _ in }
        var listed: [String: Int] = [:]
        let request = try XCTUnwrap(LoomReadRequest(.shareItems, [.string(""), .bool(true), .int(0), .string(""), .string(""), .bool(false), .bool(false)]))
        let stop = session.observe(request, call) { value in
            guard case let .record(fields) = value, case let .list(rows)? = fields["rows"] else { return }
            for case let .record(row) in rows {
                if case let .string(id)? = row["peerId"], case let .int(price)? = row["paidStars"] { listed[id] = price }
            }
        }
        defer { stop() }
        do { try wait { cases.allSatisfy { listed[String($0.peer.id.toInt64())] != nil } } } catch { XCTFail("rows: \(listed.sorted { $0.key < $1.key })"); throw error }

        session.perform(try XCTUnwrap(LoomActionRequest(.shareSubmit, [.string("done"), .list(cases.map { .string(String($0.peer.id.toInt64())) }), .record([:]), .string(""), .list([]), .string("send"), .int(0), .string("sendButton")])), call)
        try wait { host.submitted != nil }

        for item in cases {
            XCTAssertEqual(listed[String(item.peer.id.toInt64())], Int(item.price), "list: \(item.name)")
            XCTAssertEqual(host.submitted?[item.peer.id.toInt64()] ?? 0, item.price, "sending: \(item.name)")
        }
    }

    private func account() throws -> Account {
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root.path + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 7, count: 32))!, salt: .init(data: Data(repeating: 9, count: 16))!)
        let network = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "TelegramEngineBackendTests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil),
                                                     externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                     encryptionProvider: Encryption(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: SilentServer())
        let methods = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let login = AccountBackupData(masterDatacenterId: 2, peerId: 1, masterDatacenterKey: Data(repeating: 0, count: 256), masterDatacenterKeyId: 1, notificationEncryptionKeyId: nil, notificationEncryptionKey: nil, additionalDatacenterKeys: [:])
        var opened: Account?
        let disposable = (manager.transaction { $0.createAuth([.environment(AccountEnvironmentAttribute(environment: .test))]) } |> mapToSignal { [root] record -> Signal<AccountResult, NoError> in
            guard let record else { return .complete() }
            return accountWithId(accountManager: manager, networkArguments: network, id: record.id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root.path,
                                 beginWithTestingEnvironment: true, backupData: login, auxiliaryMethods: methods, shouldKeepAutoConnection: false)
        } |> mapToSignal { result -> Signal<Account, NoError> in
            guard case let .authorized(account) = result else { return .complete() }
            let media = account.postbox.mediaBox
            return combineLatest(media.storageBox.totalSize(), media.cacheStorageBox.totalSize()) |> map { _ in account }
        } |> take(1) |> deliverOnMainQueue).start(next: { opened = $0 })
        defer { disposable.dispose() }
        try wait { opened != nil }
        return try XCTUnwrap(opened)
    }

    private func wait(line: UInt = #line, until isDone: () -> Bool) throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try XCTUnwrap(isDone() ? true : nil, "nothing happened", line: line)
    }
}
