import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class GiftTransferHeaderLoomTests: XCTestCase {
    private func header(_ overrides: [String: Value] = [:]) -> Value {
        var fields: [String: Value] = [
            "gift": ["name": "Desk Calendar", "number": 234, "sticker": "sticker:7", "backdrop": ["center": 12, "edge": 23, "pattern": 34, "patternId": "7"]],
            "kind": "transfer", "peerId": "42", "peerTitle": "Alice", "isSelf": false,
            "currency": "stars", "restricted": false, "tonOnly": false, "close": false, "glass": false,
        ]
        for (key, value) in overrides {
            fields[key] = value
        }
        return .record(fields)
    }

    private final class Strings: LoomEnvironment {
        func localized(_ key: String) -> String {
            ["Gift.Transfer.Confirmation.Title": "Transfer Gift", "StarGift.Sell.Alert.OnlyTon": "Only TON"][key] ?? key
        }
    }

    private func runtime(_ header: Value, libraries: LoomLibraries = LoomTelegramLibraries.registry()) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("Sources/StarsUI/Loom/stars.gift.transfer.header.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: Strings(), initialState: ["header": header], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, matching match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var found: [Element] = []
        runtime.root.forEachDescendant { if match($0) { found.append($0) } }
        return found
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime, matching: { $0.style.id == id }).first
    }

    func testTransferHeaderDrawsGiftChevronAvatarAndTitle() throws {
        let runtime = try runtime(header())
        let root = try XCTUnwrap(element(runtime, "header"))
        XCTAssertEqual(root.style.accessibilityLabel, "Transfer Gift")
        XCTAssertEqual(root.style.accessibilityValue, .string("Desk Calendar #234, Alice"))
        XCTAssertEqual(element(runtime, "header.title")?.style.text, "Transfer Gift")
        XCTAssertEqual(element(runtime, "header.gift")?.style.corners, .record(["all": .int(10), "curve": "continuous"]))
        XCTAssertEqual(element(runtime, "header.avatar")?.style.image, "peer:42")
        XCTAssertEqual(elements(runtime, matching: { $0.style.image == "theme:Icon_Affiliate_Chevron:grayIcon:0.8" }).count, 1)
        XCTAssertNil(element(runtime, "header.close"))
        XCTAssertNil(element(runtime, "header.ribbon"))
        XCTAssertNil(element(runtime, "buy.stars"))
    }

    func testHeaderDerivesAccessibilityValueFromGiftAndPeer() throws {
        for (peer, expected) in [(Value.string("Alice"), "Desk Calendar #234, Alice"), (.string(""), "Desk Calendar #234, "), (.null, "Desk Calendar #234")] {
            let runtime = try runtime(header(["peerTitle": peer]))
            XCTAssertEqual(element(runtime, "header")?.style.accessibilityValue, .string(expected))
        }
    }

    func testBuyHeaderDrawsBothCurrencyChipsAndTheOnlyTonCaptionOnlyWhenGiven() throws {
        let toggle = try runtime(header(["kind": "buy"]))
        XCTAssertNotNil(element(toggle, "buy.stars")?.style.onTap)
        XCTAssertNotNil(element(toggle, "buy.ton")?.style.onTap)
        XCTAssertNil(element(toggle, "header.onlyTon"))
        XCTAssertEqual(element(toggle, "buy.stars")?.style.accessibilityValue, .bool(true))
        XCTAssertEqual(element(toggle, "buy.ton")?.style.accessibilityValue, .bool(false))
        let switched = try runtime(header(["kind": "buy", "currency": "ton"]))
        XCTAssertEqual(element(switched, "buy.stars")?.style.accessibilityValue, .bool(false))
        XCTAssertEqual(element(switched, "buy.ton")?.style.accessibilityValue, .bool(true))
        let onlyTon = try runtime(header(["kind": "buy", "tonOnly": true]))
        XCTAssertEqual(element(onlyTon, "header.onlyTon")?.style.text, "Only TON")
        XCTAssertNil(element(onlyTon, "buy.stars"))
    }

    func testSwitchingToStarsShowsTheTonTooltip() throws {
        let libraries = LoomTelegramLibraries.registry()
        var tooltips: [[Value]] = []
        libraries.implementAction("ui.tooltip") { args, _ in tooltips.append(args) }
        let runtime = try runtime(header(["kind": "buy", "currency": "ton"]), libraries: libraries)
        runtime.set("header", header(["kind": "buy", "currency": "ton", "peerTitle": "Bob"]))
        _ = runtime.flush()
        XCTAssertTrue(tooltips.isEmpty)
        runtime.set("header", header(["kind": "buy", "currency": "stars"]))
        _ = runtime.flush()
        XCTAssertEqual(tooltips, [["buy.ton", "Star.Sell.Ton.Tooltip"]])
        runtime.set("header", header(["kind": "buy", "currency": "ton"]))
        _ = runtime.flush()
        XCTAssertEqual(tooltips.count, 1)
    }

    func testOnchainHeaderDrawsRibbonOnTheLargeArtworkWithoutAvatarAndChevron() throws {
        let runtime = try runtime(header(["kind": "onchain", "glass": true, "close": true]))
        let ribbon = try XCTUnwrap(element(runtime, "header.ribbon"))
        XCTAssertEqual(ribbon.style.width, 58)
        XCTAssertEqual(element(runtime, "header.gift")?.style.width, 116)
        XCTAssertEqual(element(runtime, "header.gift")?.style.corners, .record(["all": 16, "curve": "continuous"]))
        XCTAssertEqual(elements(runtime, matching: { $0.style.image == "sticker:7" }).first?.style.width, 100)
        XCTAssertEqual(elements(runtime, matching: { $0.style.text == "#234" }).count, 1)
        XCTAssertNil(element(runtime, "header.avatar"))
        XCTAssertEqual(elements(runtime, matching: { $0.style.image == "theme:Icon_Affiliate_Chevron:grayIcon:0.8" }).count, 0)
        XCTAssertNotNil(element(runtime, "header.close")?.style.onTap)
    }
}
