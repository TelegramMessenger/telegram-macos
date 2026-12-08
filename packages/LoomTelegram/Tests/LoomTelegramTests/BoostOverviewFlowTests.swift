import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class BoostOverviewFlowTests: XCTestCase {
    private final class Flow {
        private let fixture = Fixture()
        let runtime: LoomRuntime

        var calls: [String] { fixture.calls }
        var arguments: [[Value]] { fixture.arguments }

        private final class Fixture {
            var updateStatus: ((Value) -> Void)?
            var apply: LoomCall?
            var calls: [String] = []
            var arguments: [[Value]] = []
        }

        init(state: [String: Value] = [:], premium: Bool = false) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("BoostUI/Sources/BoostUI/Loom/boosts.overview.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(doc.meta["presentation"], .string("modal"))
            XCTAssertEqual(doc.meta["width"], .int(380))
            XCTAssertEqual(doc.meta["titleState"], .string("heading"))

            let fixture = self.fixture
            libraries.implementSource("boost.status") { _, _, update in
                fixture.updateStatus = update
                return {}
            }
            libraries.implementSource("account.isPremium") { _, _, update in
                update(.bool(premium))
                return {}
            }
            libraries.implement("boost.levelLabelWidth") { _ in .int(40) }
            libraries.implement("boost.counterWidth") { _ in .int(60) }
            for name in ["boost.apply", "boost.reassign", "boost.giveaway", "boost.openPeer", "boost.premium", "boost.copyLink", "boost.celebrate", "ui.done", "ui.toast", "ui.info"] {
                libraries.implementAction(name) { args, call in
                    fixture.calls.append(name)
                    fixture.arguments.append(args)
                    if name == "boost.apply" { fixture.apply = call }
                }
            }

            let settings: Value = .record([
                "autoTranslation": .int(3), "audioTranscription": .int(7), "emojiPack": .int(8),
                "profileColor": .int(5), "profileIcon": .int(7), "linkIcon": .int(4), "emojiStatus": .int(8),
                "wallpaper": .int(9), "customWallpaper": .int(10), "noAds": .int(50), "nameColors": .list([.int(1), .int(2)]),
            ])
            let catalog = [
                "Boost.GiftToGetMore.Title": "More Boosts Needed",
                "Boost.GiftToGetMore.Info": "Get more boosts for %@.",
                "ChannelBoost.YouBoostedChannel": "You Boosted %@!",
                "ChannelBoost.UnblockSlowmode.Group.Full_other": "Boost the group **%1$@** times to remove slow mode restrictions.",
            ]
            let environment = DefaultEnvironment(strings: catalog)
            let initial = ["peerId": .string("2:42"), "peerTitle": .string("Lab Group"), "compactTitle": .string("Lab Group"), "settings": settings].merging(state) { _, override in override }
            runtime = LoomRuntime(document: doc, environment: environment, initialState: initial, libraries: libraries, trust: .app)
            runtime.activateSources()
            XCTAssertTrue(runtime.handle("appear"))
            _ = runtime.flush()
        }

        func publish(level: Int = 0, count: Int = 0, next: Int? = 5, boosted: Bool = false, slots: [(Int, String?)] = []) throws {
            try XCTUnwrap(fixture.updateStatus)(.record([
                "level": .int(level), "count": .int(count), "floor": .int(0), "next": next.map { .int($0) } ?? .null,
                "boosted": .bool(boosted), "slots": .list(slots.map { id, peerId in
                    .record(["id": .int(id), "peerId": peerId.map(Value.string) ?? .null])
                }),
            ]))
            _ = runtime.flush()
        }

        func reply(success: Bool) throws {
            try XCTUnwrap(fixture.apply).send("applied", [.bool(success)])
            let delivered = XCTestExpectation(description: "Loom delivered the boost reply")
            DispatchQueue.main.async { delivered.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 1), .completed)
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                element.style.id == id ? element : element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = runtime.flush()
        }

        func openLink(_ id: String) throws {
            let row = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(row.style.onLink), on: row, arguments: [.string("")])
            _ = runtime.flush()
        }

        var heading: Value? { runtime.value(of: "heading") }

        var text: [String] {
            func collect(_ element: Element) -> [String] {
                (element.kind == .text ? [element.style.text] : []) + element.children.flatMap(collect)
            }
            return collect(runtime.root)
        }
    }

    func testAppliesOneSlotAndUsesRefreshedStatus() throws {
        let flow = try Flow(state: ["locationPeerId": .string("2:42")])
        try flow.publish(slots: [(1, "2:43"), (5, nil), (3, nil)])
        XCTAssertEqual(flow.heading, .string("ChannelBoost.Title.Channel"))
        XCTAssertNil(flow.element("peer"))
        try flow.tap("accept")
        try flow.tap("accept")
        XCTAssertEqual(flow.calls, ["boost.apply"])
        XCTAssertEqual(flow.arguments, [[.int(5)]])
        XCTAssertEqual(flow.runtime.value(of: "applying"), .bool(true))

        try flow.publish(level: 1, count: 5, next: 10, boosted: true, slots: [(1, "2:43"), (5, "2:42")])
        try flow.reply(success: true)
        XCTAssertEqual(flow.heading, .string("You Boosted Lab Group!"))
        XCTAssertEqual(flow.runtime.value(of: "applying"), .bool(false))
        XCTAssertNil(flow.element("level-1"))
        XCTAssertNotNil(flow.element("level-2"))
        try flow.tap("accept")
        XCTAssertEqual(flow.calls, ["boost.apply", "boost.celebrate", "boost.reassign", "ui.done"])
    }

    func testFailureReenablesBoostWithoutCelebrating() throws {
        let flow = try Flow()
        try flow.publish(slots: [(3, nil)])
        try flow.tap("accept")
        try flow.reply(success: false)
        XCTAssertEqual(flow.calls, ["boost.apply", "ui.info"])
        XCTAssertEqual(flow.arguments.last, [.string("UnknownError")])
        XCTAssertEqual(flow.runtime.value(of: "applying"), .bool(false))
        try flow.tap("accept")
        XCTAssertEqual(flow.calls.last, "boost.apply")
    }

    func testNoSlotsOfferGiftingOrPremium() throws {
        let premium = try Flow(premium: true)
        try premium.publish()
        try premium.tap("accept")
        XCTAssertEqual(premium.calls, ["ui.info"])
        XCTAssertEqual(premium.arguments, [[.string("More Boosts Needed\n\nGet more boosts for Lab Group.")]])

        let free = try Flow()
        try free.publish()
        try free.tap("accept")
        XCTAssertEqual(free.calls, ["boost.premium"])
    }

    func testCreatorGetsCopyAndGiveawayActions() throws {
        let flow = try Flow(state: [
            "group": .bool(true), "infoOnly": .bool(true), "creator": .bool(true),
            "target": .record(["kind": .string("wallpaper"), "amount": .int(9)]),
        ])
        try flow.publish()
        XCTAssertEqual(flow.heading, .string("ChannelBoost.EnableWallpapers"))
        XCTAssertNil(flow.element("accept"))
        try flow.tap("copy")
        try flow.openLink("giveaway")
        XCTAssertEqual(flow.calls, ["boost.copyLink", "ui.toast", "boost.giveaway"])
        XCTAssertEqual(flow.arguments[1], [.string("Share.Link.Copied")])
    }

    func testMaximumClosesAndPeerOpensTheChat() throws {
        let flow = try Flow(state: ["target": .record(["kind": .string("unblockSlowmode"), "amount": .int(4)])])
        try flow.publish(level: 10, count: 25, next: nil, slots: [(1, "2:42")])
        XCTAssertEqual(flow.heading, .string("ChannelBoost.MaxLevelReached"))
        XCTAssertTrue(flow.text.contains("Boost the group **3** times to remove slow mode restrictions."))
        XCTAssertNil(flow.element("level-10"))
        try flow.tap("accept")
        try flow.tap("peer")
        XCTAssertEqual(flow.calls, ["ui.done", "ui.done", "boost.openPeer"])
    }

    func testFeaturesOnlyShowsAllLevelsAndUsesTheEmojiPackThreshold() throws {
        let flow = try Flow(state: ["group": .bool(true), "onlyFeatures": .bool(true)])
        try flow.publish(level: 9)
        XCTAssertNil(flow.element("accept"))
        XCTAssertNil(flow.element("peer"))
        XCTAssertNotNil(flow.element("level-1"))
        XCTAssertNotNil(flow.element("level-10"))
        XCTAssertNil(flow.element("level-50"))
        XCTAssertNotNil(flow.element("perk-7-audioTranscription"))
        XCTAssertNil(flow.element("perk-7-emojiPack"))
        XCTAssertNotNil(flow.element("perk-8-emojiPack"))

        let channel = try Flow(state: ["onlyFeatures": .bool(true)])
        try channel.publish(level: 9)
        XCTAssertNotNil(channel.element("perk-50-noAds"))
        XCTAssertNil(channel.element("perk-10-noAds"))
    }
}
