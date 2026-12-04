import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import WalletUI

final class WalletGiftReviewHeaderTests: WalletUITestCase {
    private final class Sink: LoomRuntimeDelegate {
        var events: [(name: String, args: [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { events.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func header(_ overrides: [String: Value] = [:]) -> Value {
        var fields: [String: Value] = [
            "title": .string("Confirm Sale"), "bold": .bool(true), "label": .string("Desk Calendar #234"), "height": .double(176),
            "artwork": .double(116), "stickerSize": .double(100), "radius": .double(16), "rowHeight": .double(126), "rowWidth": .double(116), "giftOnly": .bool(true),
            "backdrop": .string("uniqueGiftBackdrop:363738"), "sticker": .string("giftTransferHeader:sticker"),
            "ribbon": .bool(true), "ribbonArt": .string("giftTransferHeader:ribbonArt:g#ff0000ff"), "ribbonText": .string("giftTransferHeader:ribbonText:#234"), "ribbonGlass": .bool(false),
            "chevron": .string(""), "avatar": .string(""),
            "onlyTon": .string(""), "buy": .bool(false), "buyTon": .string(""), "buyStars": .string(""), "starsSelected": .bool(true), "close": .bool(true),
        ]
        for (key, value) in overrides {
            fields[key] = value
        }
        return .record(fields)
    }

    private func runtime(giftHeader: Value?) throws -> (LoomRuntime, Sink) {
        var state: [String: Value] = ["compact": .bool(false), "summary": .string("Sell the gift")]
        state["giftHeader"] = giftHeader
        return try runtime(state: state)
    }

    private func runtime(state: [String: Value]) throws -> (LoomRuntime, Sink) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("Sources/WalletUI/Loom/wallet.giftReview.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let sink = Sink()
        let runtime = LoomRuntime(document: document, initialState: state, libraries: libraries, trust: .app)
        runtime.delegate = sink
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, sink)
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

    func testReviewDrawsTheGiftHeaderInsideTheWalletDocument() throws {
        let (runtime, _) = try runtime(giftHeader: header())
        let root = try XCTUnwrap(element(runtime, "header"))
        XCTAssertEqual(root.style.accessibilityLabel, "Confirm Sale")
        XCTAssertEqual(root.style.accessibilityValue, .string("Desk Calendar #234"))
        XCTAssertEqual(element(runtime, "header.title")?.style.text, "Confirm Sale")
        XCTAssertNotNil(element(runtime, "header.gift"))
        XCTAssertNotNil(element(runtime, "header.ribbon"))
        XCTAssertNil(element(runtime, "header.avatar"))
        XCTAssertNotNil(element(runtime, "header.close")?.style.onTap)
        XCTAssertTrue(elements(runtime, matching: { $0.style.image.hasPrefix("walletGiftReview:header") }).isEmpty)
    }

    func testRegionHeaderRecordFeedsTheWalletGiftHeaderSlot() throws {
        let region = WalletGiftReviewHeaderRegion(state: ["header": header()], images: nil, layers: nil, onEvent: nil)
        var state: [String: Value] = ["compact": .bool(false), "summary": .string("Sell the gift")]
        walletGiftReviewApplyHeader(region, to: &state)
        XCTAssertNotNil(state["giftHeader"])
        let (runtime, _) = try runtime(state: state)
        XCTAssertNotNil(element(runtime, "header"))
        XCTAssertEqual(element(runtime, "header.title")?.style.text, "Confirm Sale")
        var empty: [String: Value] = [:]
        walletGiftReviewApplyHeader(nil, to: &empty)
        XCTAssertNil(empty["giftHeader"])
    }

    func testReviewWithoutAGiftHeaderDrawsNone() throws {
        let (runtime, _) = try runtime(giftHeader: nil)
        XCTAssertNil(element(runtime, "header"))
        XCTAssertNil(element(runtime, "header.gift"))
        XCTAssertNil(element(runtime, "header.close"))
    }

    func testCloseVariantDropsTheCloseButtonWhenTheReviewHasNone() throws {
        let (runtime, _) = try runtime(giftHeader: header(["close": .bool(false)]))
        XCTAssertNotNil(element(runtime, "header.gift"))
        XCTAssertNil(element(runtime, "header.close"))
    }

    func testCloseAndBuyReachTheHostAsEvents() throws {
        let (runtime, sink) = try runtime(giftHeader: header(["buy": .bool(true), "buyTon": .string("Pay in TON"), "buyStars": .string("Pay in Stars")]))
        let close = try XCTUnwrap(element(runtime, "header.close"))
        runtime.perform(action: try XCTUnwrap(close.style.onTap), on: close)
        let ton = try XCTUnwrap(element(runtime, "buy.ton"))
        runtime.perform(action: try XCTUnwrap(ton.style.onTap), on: ton)
        XCTAssertEqual(sink.events.map(\.name), ["close", "buy"])
        XCTAssertEqual(sink.events.last?.args.first?.asString, "ton")
    }
}
