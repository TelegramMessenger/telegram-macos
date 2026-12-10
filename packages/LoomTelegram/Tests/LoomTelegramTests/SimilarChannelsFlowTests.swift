import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class SimilarChannelsFlowTests: XCTestCase {
    private final class Fixture {
        var publish: ((Value) -> Void)?
        var opened: [String] = []
        var premiumVisits = 0

        func runtime() throws -> LoomRuntime {
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("similarChannels.state") { [weak self] _, _, update in
                self?.publish = update
                return { [weak self] in self?.publish = nil }
            }
            libraries.implementAction("similarChannels.open") { [weak self] args, _ in
                self?.opened.append(args[0].text)
            }
            libraries.implementAction("similarChannels.premium") { [weak self] _, _ in
                self?.premiumVisits += 1
            }
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let path = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/channel.similar.loom")
            let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
            let binary = try XCTUnwrap(LoomScreenBuild.compile(file: path, prelude: prelude, libraries: libraries).binary)
            let document = try Document(data: binary)
            let runtime = LoomRuntime(document: document, lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            return runtime
        }

        func show(_ runtime: LoomRuntime, channels: [Value], premium: Bool = false, themed: Bool = false) {
            publish?(.record([
                "channels": .list(channels),
                "isPremium": .bool(premium),
                "limit": .int(100),
                "hasProfileTheme": .bool(themed),
                "plain": .bool(false),
            ]))
            _ = runtime.flush()
        }
    }

    private func channel(_ id: String, title: String, status: String) -> Value {
        .record([
            "id": .string(id),
            "title": .string(title),
            "status": .string(status),
            "avatar": .string("peer:" + id),
            "trust": .string(""),
            "verificationIcon": .bool(false),
        ])
    }

    private func elements(_ root: Element) -> [Element] {
        [root] + root.children.flatMap(elements)
    }

    func testChannelRowsFollowRecommendationsAndOpenTheSelectedChat() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        XCTAssertEqual(runtime.document.meta["analytics"], .string("peer_info.media.similar_channels"))
        XCTAssertFalse(elements(runtime.root).contains { !$0.style.id.isEmpty })

        let first = channel("1001", title: "Science Desk", status: "156.4K Subscribers")
        let second = channel("1002", title: "Sunday Books", status: "42 Subscribers")
        fixture.show(runtime, channels: [first, second])
        XCTAssertEqual(elements(runtime.root).map(\.style.id).filter { !$0.isEmpty }, ["1001", "1002", "premium"])
        let row = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "1002" })
        XCTAssertTrue(elements(runtime.root).contains { $0.style.text == "156.4K Subscribers" })
        XCTAssertTrue(elements(row).contains { $0.style.text == "42 Subscribers" })
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        XCTAssertEqual(fixture.opened, ["1002"])

        fixture.show(runtime, channels: [second], premium: true, themed: true)
        XCTAssertEqual(elements(runtime.root).map(\.style.id).filter { !$0.isEmpty }, ["1002"])
        guard case let .record(data)? = runtime.value(of: "data") else { return XCTFail("Missing recommendation state") }
        XCTAssertEqual(data["channels"]?.asList, [second])
        XCTAssertEqual(fixture.premiumVisits, 0)
    }

    func testOnlyThePremiumLinkOpensTheUpsellAndPremiumChangesRemoveIt() throws {
        let fixture = Fixture()
        let runtime = try fixture.runtime()
        fixture.show(runtime, channels: [])
        let upsell = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "premium" })
        XCTAssertNil(upsell.style.onTap)
        runtime.perform(action: try XCTUnwrap(upsell.style.onLink), on: upsell, arguments: [.string("")])
        XCTAssertEqual(fixture.premiumVisits, 1)
        XCTAssertTrue(fixture.opened.isEmpty)

        fixture.show(runtime, channels: [], premium: true)
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "premium" })
        guard case let .record(data)? = runtime.value(of: "data") else { return XCTFail("Missing recommendation state") }
        XCTAssertEqual(data["isPremium"], .bool(true))
    }
}
