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

    override func setUp() {
        super.setUp()
        FeatureScreensTestTheme.install()
    }

    override func tearDown() {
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
        context.offline = try OfflineAccount.open(at: root.path) { transaction in
            transaction.updatePeersInternal([Self.user(1)] + cases.map(\.peer), update: { _, updated in updated })
            for item in cases where item.personPrice != nil {
                let asksPremium = (item.peer as? TelegramUser)?.flags.contains(.requirePremium) == true
                transaction.updatePeerCachedData(peerIds: [item.peer.id], update: { _, _ in CachedUserData().withUpdatedFlags(asksPremium ? .premiumRequired : []).withUpdatedSendPaidMessageStars(StarsAmount(value: item.personPrice!, nanos: 0)) })
            }
        }.account
        let ready = expectation(description: "stored")
        let writing = combineLatest(cases.map { context.engine.peers.addRecentlySearchedPeer(peerId: $0.peer.id) }).start(completed: { ready.fulfill() })
        waitForExpectations(timeout: 15)
        writing.dispose()

        let share = Share(context), call = LoomCall { _, _ in }
        let host = ShareHost(share: share, presentation: nil, origin: shareAnalyticsContext(context), completion: nil, resultCompletion: nil, forwardJourney: nil, shareJourney: nil)
        let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .complete()))
        var listed: [String: Int] = [:]
        let request = try XCTUnwrap(LoomReadRequest(.shareItems, [.string(""), .bool(true), .int(0), .string(""), .string(""), .bool(false), .bool(false)]))
        let stop = try XCTUnwrap(host.observe(request, call, backend) { update in
            guard case let .record(fields) = update.value, case let .list(rows)? = fields["rows"] else { return }
            for case let .record(row) in rows {
                if case let .string(id)? = row["peerId"], case let .int(price)? = row["paidStars"] { listed[id] = price }
            }
        })
        defer { stop() }
        do { try wait { cases.allSatisfy { listed[String($0.peer.id.toInt64())] != nil } } } catch { XCTFail("rows: \(listed.sorted { $0.key < $1.key })"); throw error }

        XCTAssertTrue(host.perform(try XCTUnwrap(LoomActionRequest(.shareSubmit, [.string("done"), .list(cases.map { .string(String($0.peer.id.toInt64())) }), .record([:]), .string(""), .list([]), .string("send"), .int(0), .string("sendButton")])), call, backend))
        try wait { share.submitted != nil }

        for item in cases {
            XCTAssertEqual(listed[String(item.peer.id.toInt64())], Int(item.price), "list: \(item.name)")
            XCTAssertEqual(share.submitted?[item.peer.id]?.value ?? 0, item.price, "sending: \(item.name)")
        }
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
        let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .complete()))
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
