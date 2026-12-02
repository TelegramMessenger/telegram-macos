import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class GiftTransferHeaderLoomTests: XCTestCase {
    private func header(_ overrides: [String: Value] = [:]) -> Value {
        var fields: [String: Value] = [
            "title": .string("Transfer Gift"), "bold": .bool(false), "label": .string("Desk Calendar #234, Alice"), "height": .double(120),
            "artwork": .double(60), "stickerSize": .double(50), "radius": .double(10), "rowHeight": .double(70), "rowWidth": .double(165), "giftOnly": .bool(false),
            "backdrop": .string("uniqueGiftBackdrop:363738,e0f0f,6c6868,7,30.0,10.0,0"), "sticker": .string("giftTransferHeader:sticker"),
            "ribbon": .bool(false), "ribbonArt": .string(""), "ribbonText": .string(""), "ribbonGlass": .bool(false), "chevron": .string("icon.giftTransferChevron"), "avatar": .string("peer:42"),
            "onlyTon": .string(""), "buy": .bool(false), "buyTon": .string(""), "buyStars": .string(""), "starsSelected": .bool(true), "close": .bool(false),
        ]
        for (key, value) in overrides {
            fields[key] = value
        }
        return .record(fields)
    }

    private func runtime(_ header: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("Sources/StarsUI/Loom/stars.gift.transfer.header.loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, initialState: ["header": header], libraries: libraries, trust: .app)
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
        XCTAssertEqual(element(runtime, "header.avatar")?.style.image, "peer:42")
        XCTAssertEqual(elements(runtime, matching: { $0.style.image == "icon.giftTransferChevron" }).count, 1)
        XCTAssertNil(element(runtime, "header.close"))
        XCTAssertNil(element(runtime, "header.ribbon"))
        XCTAssertNil(element(runtime, "buy.stars"))
    }

    func testBuyHeaderDrawsBothCurrencyChipsAndTheOnlyTonCaptionOnlyWhenGiven() throws {
        let toggle = try runtime(header(["buy": .bool(true), "buyTon": .string("Pay in TON"), "buyStars": .string("Pay in Stars"), "height": .double(140)]))
        XCTAssertNotNil(element(toggle, "buy.stars")?.style.onTap)
        XCTAssertNotNil(element(toggle, "buy.ton")?.style.onTap)
        XCTAssertNil(element(toggle, "header.onlyTon"))
        XCTAssertEqual(element(toggle, "buy.stars")?.style.accessibilityValue, .bool(true))
        XCTAssertEqual(element(toggle, "buy.ton")?.style.accessibilityValue, .bool(false))
        let switched = try runtime(header(["buy": .bool(true), "buyTon": .string("Pay in TON"), "buyStars": .string("Pay in Stars"), "starsSelected": .bool(false), "height": .double(140)]))
        XCTAssertEqual(element(switched, "buy.stars")?.style.accessibilityValue, .bool(false))
        XCTAssertEqual(element(switched, "buy.ton")?.style.accessibilityValue, .bool(true))
        let onlyTon = try runtime(header(["onlyTon": .string("Only TON"), "height": .double(137)]))
        XCTAssertEqual(element(onlyTon, "header.onlyTon")?.style.text, "Only TON")
        XCTAssertNil(element(onlyTon, "buy.stars"))
    }

    func testOnchainHeaderDrawsRibbonOnTheLargeArtworkWithoutAvatarAndChevron() throws {
        let runtime = try runtime(header(["giftOnly": .bool(true), "bold": .bool(true), "ribbon": .bool(true), "ribbonArt": .string("giftTransferHeader:ribbonArt:g#ff0000ff"), "ribbonText": .string("giftTransferHeader:ribbonText:#234"), "artwork": .double(116), "stickerSize": .double(100), "radius": .double(16), "rowHeight": .double(126), "rowWidth": .double(116), "height": .double(176), "chevron": .string(""), "avatar": .string(""), "close": .bool(true)]))
        XCTAssertNotNil(element(runtime, "header.ribbon"))
        XCTAssertEqual(elements(runtime, matching: { $0.style.image.hasPrefix("giftTransferHeader:ribbon") }).map(\.style.image), ["giftTransferHeader:ribbonArt:g#ff0000ff", "giftTransferHeader:ribbonText:#234"])
        XCTAssertNil(element(runtime, "header.avatar"))
        XCTAssertEqual(elements(runtime, matching: { $0.style.image == "icon.giftTransferChevron" }).count, 0)
        XCTAssertNotNil(element(runtime, "header.close")?.style.onTap)
    }
}
