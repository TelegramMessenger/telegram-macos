import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class GiftCardTests: XCTestCase {
    private func gift(_ key: String, price: Bool = true, ribbon: Bool = false, selected: String = "", backdrop: String = "", patternOnly: Bool = false) -> Value {
        var r: [String: Value] = [
            "id": .string("gift." + key), "key": .string(key), "giftId": .string(key), "label": .string("Gift"), "value": .string(""),
            "glass": .bool(false), "surface": .string("#ffffffff"), "dark": .bool(false), "tint": .string("#ffffff80"), "clip": .bool(!ribbon),
            "sticker": .string("frames:" + key + ":still"), "market": .bool(false), "text": .null, "starsLine": .null, "priceBadge": .null,
            "backdrop": .string(backdrop), "patternOnly": .bool(patternOnly), "backdropCenter": .double(0), "avatar": .string(""),
            "pinned": .bool(false), "invisible": .bool(false), "locked": .bool(false), "ton": .null, "premiumBorder": .string(""),
            "toggle": .null, "height": .int(price ? 135 : 130), "payment": .bool(false),
        ]
        r["price"] = price ? .record(["spans": .list([.record(["text": .string("100")])]), "ink": .string("#3e88f7ff"), "fill": .string("#3e88f733"), "glass": .bool(false), "width": .int(40), "height": .int(26), "dark": .bool(false), "tint": .string(""), "effect": .string("")]) : .null
        r["ribbon"] = ribbon ? .record(["colors": .list([.string("#522124"), .string("#653634")]), "text": .string("Rare"), "textColor": .string("#ffffff"), "glass": .bool(false), "outline": .bool(true)]) : .null
        return .record(r)
    }

    private func layout(_ gifts: [Value], width: CGFloat, extra: String = "") throws -> (LoomRustSession, [String: Element]) {
        let source = """
        state gifts = []
        state width = 0
        state picked = ""
        VStack(spacing: 0, alignment: .leading) { GiftRow(gifts: gifts, width: width, selected: picked\(extra)) }.onTap { }
        """
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let rt = LoomRustSession(document: doc, initialState: ["gifts": .list(gifts), "width": .int(Int(width))])
        _ = rt.flush()
        FixedMeasurer().layout(rt, in: CGSize(width: width, height: 600))
        var byId: [String: Element] = [:]
        var media: [String: Element] = [:]
        rt.root.forEachDescendant { e in
            if !e.style.id.isEmpty { byId[e.style.id] = e }
            if e.kind == .media { media[e.style.image] = e }
        }
        return (rt, byId.merging(media) { a, _ in a })
    }

    func testCollectibleBackdropIsInsetInsideTheCardOrFullForPatternOnly() throws {
        let name = "uniqueGiftBackdrop:1,2,3,0,,i,60.0,16.0,0"
        let pattern = "uniqueGiftBackdrop:1,2,3,0,,i,62.0,16.0,1"
        let (rt, e) = try layout([gift("a", backdrop: name), gift("b", backdrop: pattern, patternOnly: true)], width: 501)
        func backdrop(_ card: Element) throws -> Element {
            let layers = card.layoutChildren.filter { $0.style.clip && $0.style.cornerRadius == 16 }
            XCTAssertEqual(layers.count, 1)
            return try XCTUnwrap(layers.first)
        }
        let first = try XCTUnwrap(e["gift.a"]), second = try XCTUnwrap(e["gift.b"])
        let ground = try backdrop(first), overlay = try backdrop(second)
        let inset = absolute(ground).offsetBy(dx: ground.style.offsetX, dy: ground.style.offsetY)
        XCTAssertEqual(inset, absolute(first).insetBy(dx: 1, dy: 1))
        XCTAssertEqual(absolute(overlay), absolute(second))
        XCTAssertTrue(ground.layoutChildren.contains { $0.style.gradient != .null })
        XCTAssertFalse(overlay.layoutChildren.contains { $0.style.gradient != .null })
        var hosted = 0
        rt.root.forEachDescendant { if $0.kind == .media, $0.style.image.hasPrefix("uniqueGiftBackdrop:") { hosted += 1 } }
        XCTAssertEqual(hosted, 0)
    }

    func testTilesFloorTheirWidthAndKeepTheLegacySpacing() throws {
        let (rt, e) = try layout([gift("a"), gift("b"), gift("c")], width: 501)
        defer { withExtendedLifetime(rt) {} }
        let a = absolute(try XCTUnwrap(e["gift.a"])), b = absolute(try XCTUnwrap(e["gift.b"])), c = absolute(try XCTUnwrap(e["gift.c"]))
        XCTAssertEqual(a.width, 147)
        XCTAssertEqual(a.height, 135)
        XCTAssertEqual(a.minX, 20)
        XCTAssertEqual(b.minX, 177)
        XCTAssertEqual(c.minX, 334)
    }

    func testOnchainPriceFitsItsCardWithTheSmallerMeasuredVariants() throws {
        guard case let .record(gift) = gift("price"), let value = gift["price"], case let .record(base) = value else {
            return XCTFail("Expected a priced gift")
        }
        let spans = Value.list([.record(["text": .string("12,345.123456789 Grams")])])
        let fields: [String: Value] = [
            "spans": spans, "width": .int(135), "height": .int(26), "effect": .string("price_pill"),
            "short": .record(["spans": spans, "width": .int(115), "height": .int(25)]),
            "small": .record(["spans": spans, "width": .int(104), "height": .int(24)]),
        ]
        let price = Value.record(base.merging(fields) { _, fitted in fitted })
        let card = Value.record(gift.merging(["price": price]) { _, fitted in fitted })
        for (width, expected) in [(501.0, CGSize(width: 135, height: 26)), (440.0, CGSize(width: 115, height: 25)), (390.0, CGSize(width: 102, height: 24))] {
            let (rt, e) = try layout([card], width: width)
            defer { withExtendedLifetime(rt) {} }
            let frame = absolute(try XCTUnwrap(e["gift.price"]))
            let pill = absolute(try XCTUnwrap(e["price_pill"]))
            XCTAssertEqual(pill.size, expected)
            XCTAssertGreaterThanOrEqual(pill.minX - frame.minX, 4)
            XCTAssertGreaterThanOrEqual(frame.maxX - pill.maxX, 4)
        }
    }

    func testStickerSitsAtFiveAboveAPriceAndCentredWithout() throws {
        let (rt, e) = try layout([gift("a"), gift("b", price: false)], width: 501)
        defer { withExtendedLifetime(rt) {} }
        let card = absolute(try XCTUnwrap(e["gift.a"]))
        let sticker = absolute(try XCTUnwrap(e["frames:a:still"]))
        XCTAssertEqual(sticker.size, CGSize(width: 80, height: 80))
        XCTAssertEqual(sticker.minY - card.minY, 5)
        XCTAssertEqual(sticker.minX - card.minX, 34)
        let plain = absolute(try XCTUnwrap(e["gift.b"]))
        let centred = absolute(try XCTUnwrap(e["frames:b:still"]))
        XCTAssertEqual(plain.height, 135)
        XCTAssertEqual(centred.minY - plain.minY, 28)
    }

    func testRibbonOverhangsTheTopTrailingCorner() throws {
        let (rt, e) = try layout([gift("a", ribbon: true)], width: 500)
        defer { withExtendedLifetime(rt) {} }
        let card = try XCTUnwrap(e["gift.a"])
        let ribbon = try XCTUnwrap(e["gift.ribbon.a"])
        var gradient: LoomRecord?
        ribbon.forEachDescendant { if case let .record(value) = $0.style.gradient { gradient = value } }
        XCTAssertEqual(gradient?["start"], .list([.int(1), .int(1)]))
        XCTAssertEqual(gradient?["end"], .list([.int(0), .int(0)]))
        var art = absolute(ribbon)
        var ancestor: Element? = ribbon
        while let node = ancestor, node !== card {
            art = art.offsetBy(dx: node.style.offsetX, dy: node.style.offsetY)
            ancestor = node.parent
        }
        XCTAssertTrue(ancestor === card)
        let frame = absolute(card)
        XCTAssertEqual(art.size, CGSize(width: 58, height: 58))
        XCTAssertEqual(art.maxX - frame.maxX, 2)
        XCTAssertEqual(art.minY - frame.minY, -2)
        var outline: Element?
        card.forEachDescendant { if $0.kind == .image, $0.style.image == "theme:GiftRibbon" { outline = $0 } }
        let ring = try XCTUnwrap(outline)
        XCTAssertEqual(ring.frame.size, CGSize(width: 66, height: 66))
        XCTAssertEqual(ring.style.padding.leading + ring.style.padding.trailing, 0)
        XCTAssertEqual(absolute(ring).maxX - frame.maxX + (ring.parent?.style.offsetX ?? 0), 6.5)
    }

    func testTapEmitsTheGiftKeyAndSelectionDrawsTheBorder() throws {
        let (rt, _) = try layout([gift("a"), gift("b")], width: 500)
        rt.set("picked", .string("b"))
        _ = rt.flush()
        var borders: [Element] = []
        rt.root.forEachDescendant { if $0.kind == .rect, $0.style.borderWidth == 3 { borders.append($0) } }
        XCTAssertEqual(borders.count, 1)
        final class Sink: LoomRuntimeDelegate {
            var emitted: [(String, [Value])] = []
            func loomRuntime(_ runtime: LoomRustSession, emitted name: String, args: [Value]) { emitted.append((name, args)) }
            func loomRuntimeNeedsFlush(_ runtime: LoomRustSession) {}
        }
        let sink = Sink()
        rt.delegate = sink
        var card: Element?
        rt.root.forEachDescendant { if $0.style.id == "gift.b" { card = $0 } }
        let tap = try XCTUnwrap(card?.style.onTap)
        rt.perform(action: tap, on: try XCTUnwrap(card))
        XCTAssertEqual(sink.emitted.first?.0, "gift")
        XCTAssertEqual(sink.emitted.first?.1, [.string("b")])
    }
}
