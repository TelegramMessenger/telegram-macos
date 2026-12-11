import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class SimilarBotsFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "recommended bots (engine.peers.recommendedBots) are listed with title, monthly users or 'bot' status and premium marks; nothing shows until they load: testRecommendationAndSubscriptionUpdates, testRecommendedBotAndPremiumLink",
        "a bot row opens its chat with the recommendation analytics (peerInfoRecommendationSelect .peer, PeerInfoAppActions.openSimilarPeerChatObserved): testRecommendedBotAndPremiumLink (similarBots.openChat per row)",
        "for a non-Premium account the Channel.SimilarPremium offer is shown and its link opens Premium boarding (.recommended_channels) with analytics .premium: testRecommendedBotAndPremiumLink (similarBots.showPremium)",
        "the offer hides once the account becomes Premium (live subscription): testRecommendationAndSubscriptionUpdates",
        "in a peer-info profile the rows take the profile's row colours: testRecommendationAndSubscriptionUpdates (palette)",
        "the list empties when recommendations become unavailable: testRecommendationAndSubscriptionUpdates",
    ]

    private final class Screen {
        let runtime: LoomRuntime
        var update: ((Value) -> Void)?
        var calls: [String] = []

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let path = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.similarbots.loom")
            let libraries = LoomTelegramLibraries.registry()
            let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
            let binary = try XCTUnwrap(LoomScreenBuild.compile(file: path, prelude: prelude, libraries: libraries).binary)
            let document = try Document(data: binary)
            let environment = DefaultEnvironment(strings: [
                "Presence.bot": "bot",
                "Channel.Similar.Premium": "Unlock up to %d similar channels",
            ])
            runtime = LoomRuntime(document: document, environment: environment, lazy: false, libraries: libraries, trust: .app)
            libraries.implementSource("similarBots.state") { [weak self] _, _, update in
                self?.update = update
                return {}
            }
            libraries.implement("similarBots.markdownRuns") { args in
                .list([.record(["text": args[0], "linked": .bool(true)])])
            }
            libraries.implementAction("similarBots.openChat") { [weak self] args, _ in self?.calls.append("chat \(args[0].text)") }
            libraries.implementAction("similarBots.showPremium") { [weak self] _, _ in self?.calls.append("premium") }
            runtime.libraries = libraries
            runtime.activateSources()
            _ = runtime.flush()
        }

        func set(_ state: Value) throws {
            try XCTUnwrap(update)(state)
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }
    }

    private func bot(_ id: String, title: String, status: String? = nil) -> Value {
        .record([
            "user": .bool(true), "id": .string(id), "title": .string(title), "avatar": .string("peer:" + id),
            "status": status.map(Value.string) ?? .null, "markWidth": .null,
            "verificationIcon": .bool(false), "trust": .string(""),
        ])
    }

    private func state(bots: Value, premium: Bool, palette: Value = .null) -> Value {
        .record([
            "ready": .bool(true), "bots": bots, "isPremium": .bool(premium), "plain": .bool(false),
            "palette": palette, "limit": .int(24),
        ])
    }

    func testRecommendedBotAndPremiumLink() throws {
        let screen = try Screen()
        let bots = Value.list([
            bot("93501", title: "Recipe Finder", status: "123,456 monthly users"),
            bot("93502", title: "Travel Helper"),
        ])
        let snapshot = state(bots: bots, premium: false)
        try screen.set(snapshot)

        for id in ["93502", "93501"] {
            let row = try XCTUnwrap(screen.element(id))
            screen.runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
        let offer = try XCTUnwrap(screen.element("premium"))
        guard case let .record(link)? = offer.style.spans.asList?.first else {
            return XCTFail("The offer has no Premium link span")
        }
        XCTAssertEqual(link["link"], .string("premium"))
        XCTAssertEqual(link["text"], .string("Unlock up to 24 similar channels"))
        XCTAssertNil(offer.style.onTap)
        screen.runtime.perform(action: try XCTUnwrap(offer.style.onLink), on: offer, arguments: [.string("premium")])
        _ = screen.runtime.flush()

        XCTAssertEqual(screen.calls, ["chat 93502", "chat 93501", "premium"])
        XCTAssertEqual(screen.runtime.value(of: "data"), snapshot)
    }

    func testRecommendationAndSubscriptionUpdates() throws {
        let screen = try Screen()
        XCTAssertNil(screen.element("premium"))
        try screen.set(state(bots: .null, premium: false))
        XCTAssertNil(screen.element("premium"))

        try screen.set(state(bots: .list([]), premium: false))
        XCTAssertNotNil(screen.element("premium"))

        let id = "93501"
        let bots = Value.list([bot(id, title: "Recipe Finder")])
        let palette = Value.record([
            "background": .string("#324472"), "text": .string("#ffffff"),
            "status": .string("#c3d3f8"), "separator": .string("#ffffff26"),
        ])
        let snapshot = state(bots: bots, premium: true, palette: palette)
        try screen.set(snapshot)
        XCTAssertNil(screen.element("premium"))
        let row = try XCTUnwrap(screen.element(id))
        screen.runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(screen.calls, ["chat 93501"])
        XCTAssertEqual(screen.runtime.value(of: "data"), snapshot)

        let unavailable = state(bots: .null, premium: true)
        try screen.set(unavailable)
        XCTAssertNil(screen.element(id))
        XCTAssertEqual(screen.runtime.value(of: "data"), unavailable)
    }
}
