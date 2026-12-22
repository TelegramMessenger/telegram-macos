import AppKit
import FeatureNavigation
import InputDataUI
@testable import struct InputDataUI.InputDataUIHooks
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import XCTest
@testable import FeatureScreensUI

final class BoostOverviewScreenTests: XCTestCase {
    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }

    override func setUp() {
        super.setUp()
        FeatureScreensTestTheme.install()
        if InputDataUIHooks.current == nil { InputDataUIHooks.install(.init(mainWindow: { fatalError("Unexpected main window access") })) }
        BoostLoomScreens.register()
    }

    private func channel(_ id: Int64, username: String?, group: Bool, creator: Bool) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil, title: "Design Weekly", username: username, photo: [], creationDate: 0, version: 0,
                        participationStatus: .member, info: group ? .group(.init(flags: [])) : .broadcast(.init(flags: [])), flags: creator ? [.isCreator] : [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
                        defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                        approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func open(_ peer: Peer, next: Int?, native extra: [String: Any] = [:], location: ChatLocation? = nil) throws -> LoomScreenController {
        let context = FeatureTestAccountContext()
        context.globalLocationId = location
        let boosts = ChannelBoostStatus(level: 2, boosts: 7, giftBoosts: nil, currentLevelBoosts: 5, nextLevelBoosts: next, premiumAudience: nil, url: "", prepaidGiveaways: [], boostedByMe: true)
        let presented = LoomScreens.controller("boosts.overview", environment: environment, account: context, native: extra.merging(["peer": peer, "boosts": boosts]) { own, _ in own })
        let screen = try XCTUnwrap((presented as? LoomScreenModal)?.screen)
        _ = screen.view
        return screen
    }

    private func value(_ screen: LoomScreenController, _ slot: String) -> Value? { screen.loomView?.runtime.value(of: slot) }
    private func record(_ fields: [String: Value]) -> Value { .record(LoomRecord(fields)) }

    func testStatusArrivesAsRawTypedFacts() throws {
        let screen = try open(channel(42, username: nil, group: false, creator: false), next: nil)
        XCTAssertEqual(value(screen, "status"), record(["level": .int(2), "count": .int(7), "floor": .int(5), "boosted": .bool(true), "slots": .list([])]))
    }

    func testPeerTargetAndLinkFactsStayRaw() throws {
        let peer = channel(42, username: "design", group: true, creator: true)
        let screen = try open(peer, next: 10, native: ["infoOnly": true, "source": BoostChannelSource.unblockText(3)], location: .peer(peer.id))
        guard case let .record(facts)? = value(screen, "facts") else { return XCTFail("facts are missing") }
        XCTAssertEqual(facts["peer"], record(["id": .string(String(peer.id.toInt64())), "channelId": .string("42"), "username": .string("design"), "title": .string("Design Weekly"), "compactTitle": .string("Design Weekly"),
                                                "group": .bool(true), "creator": .bool(true)]))
        XCTAssertEqual(facts["target"], record(["kind": .string("unblockText"), "amount": .int(3)]))
        XCTAssertEqual(facts["location"], .string(String(peer.id.toInt64())))
        XCTAssertEqual(facts["infoOnly"], .bool(true))
        XCTAssertEqual(facts["onlyFeatures"], .bool(false))
        XCTAssertEqual(facts["linkPrefix"], .string("https://t.me/"))
    }

    func testAnUnnamedChannelHasNoUsernameAndOpensWithoutAnyLocation() throws {
        let screen = try open(channel(42, username: nil, group: false, creator: false), next: 10)
        guard case let .record(facts)? = value(screen, "facts"), case let .record(peer)? = facts["peer"] else { return XCTFail("facts are missing") }
        XCTAssertNil(peer["username"])
        XCTAssertNil(facts["location"])
        XCTAssertEqual(facts["target"], record(["kind": .string("basic"), "amount": .int(0)]))
    }
}
