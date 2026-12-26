import AccountTestSupport
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import TelegramEngineBackend
import XCTest

extension XCTestCase {
    func wait(line: UInt = #line, until isDone: () -> Bool) throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try XCTUnwrap(isDone() ? true : nil, "nothing happened", line: line)
    }
}

final class SharePriceTests: XCTestCase {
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

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var engine: TelegramEngine!

    override func setUpWithError() throws {
        engine = TelegramEngine(account: try OfflineAccount.open(at: root.path).account)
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
}
