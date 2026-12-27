import AccountTestSupport
import ChatModeTypes
import Foundation
import InputView
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import XCTest
@testable import AppAnalytics
@testable import FeatureScreensUI

final class SharePriceTests: XCTestCase {
    private final class Share: ShareObject, ShareDeliveryProviding {
        var submitted: [PeerId: StarsAmount]?
        override func possibilityPerformTo(_ peer: Peer) -> Bool { true }
        func outgoingMessageCount(comment: ChatTextInputState?) -> Int { 0 }
        func sharingAnalyticsContext(_ inherited: AnalyticsContext?) -> AnalyticsContext { shareAnalyticsContext(context, inherited: inherited) }
        func performWithResults(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [PeerId: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
            submitted = sendPaidMessageStars
            return .single([])
        }
    }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), context = FeatureTestAccountContext()
    private lazy var backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .complete()))

    override func setUp() {
        super.setUp()
        FeatureScreensTestTheme.install()
    }

    override func tearDown() {
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    func testTheShareListShowsThePriceThatSendingTakesAndTheOrderOfTopics() throws {
        let cases: [(name: String, peer: Peer, personPrice: Int64?, price: Int64)] = [
            ("group of the owner", testChannel(11, broadcast: false, flags: [.isCreator, .isForum], price: 50), nil, 0),
            ("group of an admin", testChannel(12, broadcast: false, admin: true, price: 50), nil, 0),
            ("group of a member", testChannel(13, broadcast: false, price: 50), nil, 50),
            ("channel of the owner", testChannel(14, flags: [.isCreator], price: 50), nil, 0),
            ("messages to a channel", testChannel(15, broadcast: false, flags: [.isMonoforum], price: 50), nil, 50),
            ("person who charges", testUser(21), 100, 100),
            ("person who charges nothing", testUser(22), 0, 0),
            ("person whose price is not known", testUser(23), nil, 0),
            ("mutual contact with a price", testUser(24, flags: [.mutualContact]), 100, 100),
            ("person who also asks for Premium", testUser(25, flags: [.requirePremium]), 100, 100),
        ]
        let forum = String(cases[0].peer.id.toInt64()), direct = String(cases[4].peer.id.toInt64())
        context.offline = try OfflineAccount.open(at: root.path) { transaction in
            transaction.updatePeersInternal([testUser(1)] + cases.map(\.peer), update: { _, updated in updated })
            for item in cases where item.personPrice != nil {
                transaction.updatePeerCachedData(peerIds: [item.peer.id], update: { _, _ in CachedUserData().withUpdatedFlags((item.peer as? TelegramUser)?.flags.contains(.requirePremium) == true ? .premiumRequired : []).withUpdatedSendPaidMessageStars(StarsAmount(value: item.personPrice!, nanos: 0)) })
            }
            for (chat, threads) in [(cases[0].peer.id, 2 ... 4), (cases[4].peer.id, 21 ... 23)] as [(PeerId, ClosedRange<Int64>)] {
                transaction.setPeerThreadCombinedState(peerId: chat, state: .init(data: CodableEntry(data: Data()), validIndexBoundary: .init(timestamp: 0, threadId: 0, messageId: 1)))
                _ = transaction.addMessages(threads.map { StoreMessage(id: MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: Int32($0)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: $0, timestamp: Int32($0), flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: []) }, location: .UpperHistoryBlock)
                for thread in threads {
                    let data = MessageHistoryThreadData(creationDate: 0, isOwnedByMe: false, author: chat, info: .init(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                    transaction.setMessageHistoryThreadInfo(peerId: chat, threadId: thread, info: CodableEntry(data).map { StoredMessageHistoryThreadInfo(data: $0, summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)) })
                }
            }
        }.account
        let ready = expectation(description: "stored")
        _ = combineLatest(cases.map { context.engine.peers.addRecentlySearchedPeer(peerId: $0.peer.id) }).start(completed: { ready.fulfill() })
        waitForExpectations(timeout: 15)

        let share = Share(context), call = LoomCall { _, _ in }
        let host = ShareHost(share: share, presentation: nil, origin: shareAnalyticsContext(context), completion: nil, resultCompletion: nil, forwardJourney: nil, shareJourney: nil)
        var listed: [String: Int] = [:], threads: [String: [String]] = [:]
        let stops = try ["", forum, direct].map { chat in
            let request = try XCTUnwrap(LoomReadRequest(.shareItems, ["", true, 0, chat.isEmpty ? "" : "forum", .string(chat), false, false]))
            return try XCTUnwrap(host.observe(request, call, backend) { update in
                guard case let .record(fields) = update.value, case let .list(rows)? = fields["rows"] else { return }
                for case let .record(row) in rows {
                    if !chat.isEmpty { threads[chat, default: []].append(row["threadId"]?.asString ?? "") }
                    else if case let .string(id)? = row["peerId"], case let .int(price)? = row["paidStars"] { listed[id] = price }
                }
            })
        }
        defer { stops.forEach { $0() } }
        do { try wait { threads.count == 2 && cases.allSatisfy { listed[String($0.peer.id.toInt64())] != nil } } } catch { XCTFail("rows: \(listed.sorted { $0.key < $1.key })"); throw error }

        XCTAssertTrue(host.perform(try XCTUnwrap(LoomActionRequest(.shareSubmit, [.string("done"), .list(cases.map { .string(String($0.peer.id.toInt64())) }), .record([:]), .string(""), .list([]), .string("send"), .int(0), .string("sendButton")])), call, backend))
        try wait { share.submitted != nil }

        for item in cases {
            XCTAssertEqual(listed[String(item.peer.id.toInt64())], Int(item.price), "list: \(item.name)")
            XCTAssertEqual(share.submitted?[item.peer.id]?.value ?? 0, item.price, "sending: \(item.name)")
        }
        XCTAssertEqual(threads, [forum: ["4", "3", "2"], direct: ["23", "22", "21"]], "the newest first")
    }

    func testAnotherSourceLanguageTranslatesAgain() throws {
        context.offline = try OfflineAccount.open(at: root.path).account
        let host = try XCTUnwrap(TranslateHost(.init(account: context, state: ["text": "text", "toLang": "en"])))
        var sources: [String?] = [], results: [Value] = []
        host.translateBlock = { _, _, source, _, _ in
            sources.append(source)
            return .single((source ?? "bg", "from \(source ?? "auto")", []))
        }
        let call = LoomCall { name, values in if name == "translated" { results.append(values[1]) } }
        for (revision, source) in [Value.null, "ru", "bg", .null].enumerated() {
            XCTAssertTrue(host.perform(try XCTUnwrap(LoomActionRequest(.translateRequest, [.int(revision), "translate", source, "en", "", .null, false])), call, backend))
            try wait { results.count == revision + 1 }
        }
        XCTAssertEqual(sources, [nil, "ru"])
        XCTAssertEqual(results, ["from auto", "from ru", "from auto", "from auto"])
    }

    private func wait(line: UInt = #line, until isDone: () -> Bool) throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try XCTUnwrap(isDone() ? true : nil, "nothing happened", line: line)
    }
}
