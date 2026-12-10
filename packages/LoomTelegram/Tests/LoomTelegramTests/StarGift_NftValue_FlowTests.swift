import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class StarGift_NftValue_FlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the header shows the model sticker for a last-sale value and the base sticker for an average value, with the valuation in the gift's currency: testLastSaleUsesModelAndOpensBothMarketplaces, testAverageUsesBaseStickerAndCanDismiss, testMissingFieldsAndMissingModel",
        "the description names the last sale's source (Telegram or Fragment) or says the value is an average: testLastSaleUsesModelAndOpensBothMarketplaces, testAverageUsesBaseStickerAndCanDismiss",
        "rows: initial sale date, initial price in Stars with the currency amount, last sale date, last price with the +% increase only when it rose, average price with its ? badge, minimum price with its ? badge; missing values drop their rows: all four tests",
        "the close button closes the modal: testAverageUsesBaseStickerAndCanDismiss (ui.done)",
        "the Telegram listing link closes every modal in the window and opens the gift marketplace: testLastSaleUsesModelAndOpensBothMarketplaces (ui.closeModals(true), starGiftNftValue.openMarketplace)",
        "the Fragment listing link opens the Fragment URL: testLastSaleUsesModelAndOpensBothMarketplaces (navigate.link)",
        "listings show only when their counts (and the Fragment URL) exist: testMissingFieldsAndMissingModel",
    ]

    private let fragmentURL = "https://fragment.com/gifts"
    private final class ListingEnvironment: LoomEnvironment {
        func localized(_ key: String) -> String {
            switch key {
            case "StarGift.Value.Listing.Telegram": return "%d listed 🤡\u{FE0F} %@ and 🤡"
            case "StarGift.Value.Listing.Fragment": return "View %d on Fragment 🤡\u{FE0F}"
            default: return key
            }
        }
    }

    private let base: [String: Value] = [
        "ready": true, "title": "Desk Calendar", "number": 234,
        "valueIsAverage": false, "isLastSaleOnFragment": false,
        "value": 3280, "currency": "USD", "initialSaleDate": "January 1, 2025", "initialSaleStars": 100,
        "initialSalePrice": 820, "lastSaleDate": "October 1, 2025", "lastSalePrice": 3280,
        "averagePrice": 2800, "floorPrice": 2500, "listedCount": 12, "fragmentListedCount": 3,
        "fragmentListedUrl": "https://fragment.com/gifts", "restrictGiftResaleToStars": false,
        "baseSticker": "sticker:1", "modelSticker": "sticker:2",
    ]

    private func run(_ overrides: [String: Value] = [:], steps: (LoomRuntime) throws -> Void) throws -> [String] {
        let libraries = LoomTelegramLibraries.registry()
        let state = Value.record(base.merging(overrides) { _, new in new })
        var calls: [String] = []
        libraries.implementSource("starGiftNftValue.state") { _, _, update in
            update(state)
            return {}
        }
        libraries.implement("starGiftNftValue.measureLabel") { args in
            args[0] == "StarGift.Value.InitialSale" ? .double(86) : .double(70)
        }
        libraries.implement("format.currency") { args in
            XCTAssertEqual(args[1], "USD")
            return .string(String(format: "$%.2f", (args[0].asDouble ?? 0) / 100))
        }
        libraries.implement("format.percent") { args in
            .string(String(format: "%.0f%%", (args[0].asDouble ?? 0) * 100))
        }
        libraries.implementAction("ui.done") { args, _ in
            XCTAssertTrue(args.isEmpty)
            calls.append("done")
        }
        libraries.implementAction("ui.closeModals") { args, _ in
            XCTAssertEqual(args, [true])
            calls.append("closeModals")
        }
        libraries.implementAction("starGiftNftValue.openMarketplace") { _, _ in calls.append("marketplace") }
        libraries.implementAction("navigate.link") { args, _ in calls.append(args[0].text) }

        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let source = try String(contentsOf: packages.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.nft_value.loom"), encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["header"], false)
        XCTAssertEqual(document.meta["analytics"], "gifts.value")
        let runtime = LoomRuntime(document: document, environment: ListingEnvironment(), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        try steps(runtime)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "data"), state)
        return calls
    }

    private func element(_ id: String, in element: Element) -> Element? {
        if element.style.id == id { return element }
        return element.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func openListing(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(element(id, in: runtime.root), id)
        let span = try XCTUnwrap(row.style.spans.asList?.first)
        guard case let .record(link) = span else { return XCTFail("Missing link span for \(id)") }
        let target = try XCTUnwrap(link["link"])
        runtime.perform(action: try XCTUnwrap(row.style.onLink), on: row, arguments: [target])
    }

    func testLastSaleUsesModelAndOpensBothMarketplaces() throws {
        let calls = try run { runtime in
            XCTAssertEqual(element("gift_sticker", in: runtime.root)?.style.image, "sticker:2")
            XCTAssertEqual(element("valuation", in: runtime.root)?.style.text, "$32.80")
            XCTAssertEqual(element("initial_price_value", in: runtime.root)?.style.text, "100 (~$8.20)")
            XCTAssertEqual(element("last_sale_value", in: runtime.root)?.style.text, "October 1, 2025")
            XCTAssertEqual(element("last_price_badge", in: runtime.root)?.style.text, "+300%")
            XCTAssertEqual(element("minimum_price_value", in: runtime.root)?.style.text, "$25.00")
            XCTAssertNil(element("average_price", in: runtime.root))
            XCTAssertEqual(element("telegram_listing", in: runtime.root)?.style.spans.asList, [
                ["text": "12 listed 🤡\u{FE0F} ", "link": "telegram", "color": "accent"],
                ["text": "🤡", "emoji": "sticker:1", "link": "telegram", "size": 13],
                ["text": " and 🤡", "link": "telegram", "color": "accent"],
            ])
            XCTAssertEqual(element("fragment_listing", in: runtime.root)?.style.spans.asList, [
                ["text": "View 3 on Fragment 🤡\u{FE0F}", "link": .string(fragmentURL), "color": "accent"],
            ])
            try openListing("fragment_listing", in: runtime)
            try openListing("telegram_listing", in: runtime)
        }
        XCTAssertEqual(calls, [fragmentURL, "closeModals", "marketplace"])
    }

    func testAverageUsesBaseStickerAndCanDismiss() throws {
        let calls = try run(["valueIsAverage": true, "value": 2800, "restrictGiftResaleToStars": true]) { runtime in
            XCTAssertEqual(element("gift_sticker", in: runtime.root)?.style.image, "sticker:1")
            XCTAssertEqual(element("valuation", in: runtime.root)?.style.text, "$28.00")
            XCTAssertEqual(element("average_price_badge", in: runtime.root)?.style.text, "?")
            XCTAssertEqual(element("average_price_value", in: runtime.root)?.style.text, "$28.00")
            XCTAssertNotNil(element("last_sale", in: runtime.root))
            XCTAssertNil(element("last_price", in: runtime.root))
            XCTAssertNotNil(element("telegram_listing", in: runtime.root))
            XCTAssertNil(element("fragment_listing", in: runtime.root))
            let close = try XCTUnwrap(element("close", in: runtime.root))
            runtime.perform(action: try XCTUnwrap(close.style.onTap), on: close)
        }
        XCTAssertEqual(calls, ["done"])
    }

    func testMissingFieldsAndMissingModel() throws {
        let calls = try run([
            "modelSticker": .null, "lastSaleDate": .null, "lastSalePrice": .null, "floorPrice": .null,
            "listedCount": .null, "fragmentListedUrl": .null,
        ]) { runtime in
            XCTAssertEqual(element("gift_sticker", in: runtime.root)?.style.image, "sticker:1")
            XCTAssertEqual(element("average_price_value", in: runtime.root)?.style.text, "$28.00")
            for id in ["last_sale", "last_price", "minimum_price", "telegram_listing", "fragment_listing"] {
                XCTAssertNil(element(id, in: runtime.root), id)
            }
        }
        XCTAssertTrue(calls.isEmpty)
    }

    func testZeroOrFallingPriceOmitsIncrease() throws {
        for overrides: [String: Value] in [["initialSalePrice": 0], ["lastSalePrice": 200]] {
            let calls = try run(overrides) { runtime in
                XCTAssertNotNil(element("last_price", in: runtime.root))
                XCTAssertNil(element("last_price_badge", in: runtime.root))
            }
            XCTAssertTrue(calls.isEmpty)
        }
    }
}
