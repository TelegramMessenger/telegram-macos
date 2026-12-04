import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ChannelBoostStatsFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "loading state, then the level progress, the overview, the boosters list (boosts and gifts tabs), the boost link and the giveaway entries; the empty boosters text for channels and groups: testLoadingEmptyAndLinkActions, testGroupBoostGiveawayAndPrepaidPrize",
        "copyLink copies the boost link with the copied toast; shareLink shares it; the link's context menu offers both: testLoadingEmptyAndLinkActions",
        "boost: a group's Boost Group action and the boost button open the boost flow: testGroupBoostGiveawayAndPrepaidPrize",
        "giveaway: creating a giveaway, and a prepaid giveaway with its prize: testGroupBoostGiveawayAndPrepaidPrize",
        "openPeerInfo opens a booster's profile; openSlug opens a gift code; showMore loads the next page of boosters: testBoosterRoutingAndPagination",
    ]

    private struct Call: Equatable {
        let name: String
        let arguments: [Value]

        init(_ name: String, _ arguments: [Value] = []) {
            self.name = name
            self.arguments = arguments
        }
    }

    private final class Flow {
        let runtime: LoomRuntime
        var calls: [Call] { capture.calls }
        private let capture: Capture

        private final class Capture {
            var calls: [Call] = []
            var update: ((Value) -> Void)?
        }

        init(group: Bool = false, environment: LoomEnvironment? = nil) throws {
            let capture = Capture()
            self.capture = capture
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("channelBoostStats.state") { _, _, update in
                capture.update = update
                return { capture.update = nil }
            }
            for name in ["showMore", "giveaway", "boost", "openProfile", "openGift", "copyLink", "shareLink"] {
                libraries.implementAction("channelBoostStats." + name) { args, _ in capture.calls.append(Call(name, args)) }
            }
            for name in ["toast", "menu"] {
                libraries.implementAction("ui." + name) { args, _ in capture.calls.append(Call(name, args)) }
            }
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("StatisticsUI/Sources/StatisticsUI/Loom/channel.booststats.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.title, "Stats.Boosts")
            runtime = LoomRuntime(document: document, environment: environment, lazy: false, libraries: libraries, trust: .app)
            runtime.set("isGroup", .bool(group))
            runtime.activateSources()
            _ = runtime.flush()
        }

        func update(_ value: Value) {
            capture.update?(value)
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                for child in element.children {
                    if let match = find(child) { return match }
                }
                return nil
            }
            if let found = find(runtime.root) { return found }
            for list in runtime.lazyForEaches {
                for row in 0 ..< list.rowCount { _ = runtime.realize(list, row: row) }
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
            _ = runtime.flush()
        }
    }

    private func data(group: Bool = false, link: String = "https://t.me/example?boost", boosters: [Value] = [], count: Int = 0, loading: Bool = false, more: Bool = false) -> Value {
        .record([
            "status": .record([
                "level": .int(2), "boosts": .int(12), "current": .int(10),
                "next": .int(20), "premiumCount": .int(5), "premiumFraction": .double(0.25),
                "counterWidth": .int(74), "levelLabelWidth": .int(43),
            ]),
            "prepaid": .list(group ? [
                .record(["id": .string("9007199254740993"), "quantity": 3, "months": 6,
                         "art": .string("boostStats:premium:6"), "countArt": .string("boostStats:prepaidCount:3")]),
            ] : []),
            "boosters": .list(boosters), "boosterCount": .int(count), "canLoadMore": .bool(more), "loadingMore": .bool(loading),
            "giftsAvailable": .bool(group), "premiumColors": .list([.string("#6B93FF"), .string("#976FFF"), .string("#E46ACE")]), "link": .string(link),
        ])
    }

    private func booster(_ id: String, peerId: Value, slug: Value) -> Value {
        .record([
            "id": .string(id), "peerId": peerId, "slug": slug, "name": .string(id), "expires": "May 20", "months": peerId.isNull ? 6 : .null,
            "avatar": .string("peer:123"), "multiplier": .int(2), "gift": true,
        ])
    }

    func testLoadingEmptyAndLinkActions() throws {
        let flow = try Flow()
        XCTAssertNotNil(flow.element("loading-level"))
        XCTAssertNotNil(flow.element("loading-overview"))
        XCTAssertNotNil(flow.element("loading-boosters"))
        let loaded = data()
        flow.update(loaded)
        XCTAssertNil(flow.element("loading-level"))
        XCTAssertNotNil(flow.element("overview"))
        XCTAssertNotNil(flow.element("empty-boosters"))
        XCTAssertNil(flow.element("boost"))

        try flow.tap("link")
        try flow.tap("linkCopy")
        try flow.tap("linkShare")
        try flow.tap("linkMore")
        XCTAssertTrue(flow.runtime.handle("linkAction", [.string("copy")]))
        XCTAssertEqual(flow.calls, [
            Call("copyLink"), Call("toast", [.string("Share.Link.Copied")]),
            Call("copyLink"), Call("toast", [.string("Share.Link.Copied")]), Call("shareLink"),
            Call("menu", [.string("linkAction"), .list([.record(["id": .string("copy"), "title": .string("Context.Copy"), "icon": .string("menu_copy")])])]),
            Call("copyLink"), Call("toast", [.string("Share.Link.Copied")]),
        ])
        flow.update(data(link: ""))
        try flow.tap("link")
        XCTAssertEqual(flow.calls.count, 8)
        flow.update(loaded)
        XCTAssertEqual(flow.runtime.value(of: "data"), loaded)
    }

    func testGroupBoostGiveawayAndPrepaidPrize() throws {
        let flow = try Flow(group: true)
        let loaded = data(group: true)
        flow.update(loaded)
        try flow.tap("boost")
        try flow.tap("features")
        try flow.tap("giveaway")
        try flow.tap("gifts")
        try flow.tap("prepaid.9007199254740993")
        XCTAssertTrue(flow.runtime.handle("groupAction", [.string("features")]))
        XCTAssertEqual(flow.calls, [
            Call("boost", [.bool(false)]), Call("boost", [.bool(true)]), Call("giveaway", [.null]),
            Call("giveaway", [.null]), Call("giveaway", [.string("9007199254740993")]), Call("boost", [.bool(true)]),
        ])
        XCTAssertEqual(flow.runtime.value(of: "data"), loaded)
    }

    func testBoosterRoutingAndPagination() throws {
        let flow = try Flow(environment: EnglishFlowEnvironment())
        let boosters = [
            booster("gift", peerId: .string("123"), slug: .string("slug")),
            booster("peer", peerId: .string("456"), slug: .null),
            booster("anonymous", peerId: .null, slug: .null),
        ]
        flow.update(data(boosters: boosters, count: 4, more: true))
        XCTAssertNil(flow.element("empty-boosters"))
        let anonymous = try XCTUnwrap(flow.element("booster.anonymous"))
        XCTAssertEqual(anonymous.style.accessibilityLabel, "Unknown")
        XCTAssertEqual(anonymous.style.accessibilityValue, .string("x2, 🎁 Gift, 6m • May 20"))
        try flow.tap("booster.gift")
        try flow.tap("booster.peer")
        try flow.tap("booster.anonymous")
        try flow.tap("load-more")

        flow.update(data(boosters: boosters, count: 4, loading: true, more: true))
        XCTAssertNil(flow.element("load-more"))
        XCTAssertNotNil(flow.element("loading-more"))

        let finished = data(boosters: boosters + [booster("last", peerId: .string("789"), slug: .null)], count: 4)
        flow.update(finished)
        XCTAssertNil(flow.element("load-more"))
        XCTAssertNil(flow.element("loading-more"))
        XCTAssertNotNil(flow.element("booster.last"))
        XCTAssertEqual(flow.calls, [Call("openGift", [.string("slug")]), Call("openProfile", [.string("456")]), Call("showMore")])
        XCTAssertEqual(flow.runtime.value(of: "data"), finished)
    }
}
