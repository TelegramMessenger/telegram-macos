import FeatureNavigation
import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramCore
import SwiftSignalKit
import XCTest
@testable import FeatureScreensUI

final class BoostOverviewScreenTests: FeaturePageTestCase {
    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }

    private func open(_ peer: TelegramChannel, next: Int?, native extra: [String: Any] = [:], location: ChatLocation? = nil) throws -> [String: Value] {
        let context = FeatureTestAccountContext()
        final class Page: LoomPageContent, NavigationChat {
            var navigationChat: (location: ChatLocation, updates: Signal<ChatLocation, NoError>)?
            func pageLoaded() {}
        }
        let page = try LoomScreenController(.binary(Document(nodes: [Node(kind: .group)]).encoded()), environment: environment), session = Page()
        session.navigationChat = location.map { ($0, .single($0)) }
        page.account = context; page.pageSession = session
        context.navigation.empty = page
        let boosts = ChannelBoostStatus(level: 2, boosts: 7, giftBoosts: nil, currentLevelBoosts: 5, nextLevelBoosts: next, premiumAudience: nil, url: "", prepaidGiveaways: [], boostedByMe: true)
        var screen = LoomScreenConfiguration(environment: environment)
        try XCTUnwrap(BoostsOverview(LoomScreenArguments(environment: environment, account: context, native: extra.merging(["peer": peer, "boosts": boosts]) { own, _ in own }))).bind(&screen)
        return screen.state
    }

    private func record(_ fields: [String: Value]) -> Value { .record(LoomRecord(fields)) }

    func testStatusArrivesAsRawTypedFacts() throws {
        let screen = try open(testChannel(42, title: "Design Weekly"), next: nil)
        XCTAssertEqual(screen["status"], record(["level": .int(2), "count": .int(7), "floor": .int(5), "boosted": .bool(true), "slots": .list([])]))
    }

    func testPeerTargetAndLinkFactsStayRaw() throws {
        let peer = testChannel(42, title: "Design Weekly", broadcast: false, username: "design", flags: [.isCreator])
        let screen = try open(peer, next: 10, native: ["infoOnly": true, "source": BoostChannelSource.unblockText(3)], location: .peer(peer.id))
        guard case let .record(facts)? = screen["facts"] else { return XCTFail("facts are missing") }
        XCTAssertEqual(facts["peer"], record(["id": .string(String(peer.id.toInt64())), "channelId": .string("42"), "username": .string("design"), "title": .string("Design Weekly"), "compactTitle": .string("Design Weekly"),
                                                "group": .bool(true), "creator": .bool(true)]))
        XCTAssertEqual(facts["target"], record(["kind": .string("unblockText"), "amount": .int(3)]))
        XCTAssertEqual(facts["location"], .string(String(peer.id.toInt64())))
        XCTAssertEqual(facts["infoOnly"], .bool(true))
        XCTAssertEqual(facts["onlyFeatures"], .bool(false))
        XCTAssertEqual(facts["linkPrefix"], .string("https://t.me/"))
    }

    func testAnUnnamedChannelHasNoUsernameAndOpensWithoutAnyLocation() throws {
        let screen = try open(testChannel(42, title: "Design Weekly"), next: 10)
        guard case let .record(facts)? = screen["facts"], case let .record(peer)? = facts["peer"] else { return XCTFail("facts are missing") }
        XCTAssertNil(peer["username"])
        XCTAssertNil(facts["location"])
        XCTAssertEqual(facts["target"], record(["kind": .string("basic"), "amount": .int(0)]))
    }
}
