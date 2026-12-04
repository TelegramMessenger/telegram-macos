import CoreGraphics
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StarAuctionInfoFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the gift sticker (round 100 pt), title StarAuction.Info.Title and subtitle",
        "three options with icons: top bidders, bid carryover and missed bidders, sized by the gift's auction drop size",
        "Understood (Monetization.Intro.Understood) closes the modal and calls ok(): ui.done -> onResult",
        "closing otherwise (Escape, the close button) doesn't call ok(); Return doesn't confirm",
        "the gift's auction data subscription is disposed on close",
    ]

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(101, maxWidth), height: 15)
        }

        func imageSize(_ element: Element) -> CGSize {
            CGSize(width: 24, height: 24)
        }
    }

    private func document(_ libraries: LoomLibraries) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = "StarsUI/Sources/StarsUI/Loom/stars.auction.info.loom"
        let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        return try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
    }

    private func element(_ id: String, in runtime: LoomRuntime) throws -> Element {
        var result: Element?
        runtime.root.forEachDescendant {
            if $0.style.id == id { result = $0 }
        }
        return try XCTUnwrap(result, id)
    }

    private func contents(_ kind: NodeKind, of row: Element) -> [Element] {
        var elements: [Element] = []
        row.forEachDescendant {
            if $0.kind == kind { elements.append($0) }
        }
        return elements
    }

    private func frameInScreen(_ element: Element) -> CGRect {
        guard let parent = element.layoutParent else { return element.frame }
        let origin = frameInScreen(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    func testGiftDetailsUseRoundSizeAndOnlyUnderstoodReturnsAResult() throws {
        for roundSize in [Value.int(25), .null] {
            let libraries = LoomTelegramLibraries.registry()
            let gift: Value = .record(["roundSize": roundSize, "sticker": .string("stars:auctionGift")])
            var calls: [String] = []
            var results: [[Value]] = []
            libraries.implementSource("stars.auctionInfo") { args, _, update in
                XCTAssertTrue(args.isEmpty)
                calls.append("auctionInfo")
                update(gift)
                return { calls.append("dispose") }
            }
            libraries.implementAction("ui.done") { args, _ in
                calls.append("done")
                results.append(args)
            }
            let doc = try document(libraries)
            XCTAssertEqual(doc.meta["presentation"], .string("modal"))
            XCTAssertEqual(doc.meta["button"], .string("Monetization.Intro.Understood"))
            XCTAssertNil(doc.meta["closeButton"])
            XCTAssertNil(doc.meta["returnKey"])
            XCTAssertEqual(doc.meta["width"], .int(340))
            XCTAssertEqual(doc.meta["analytics"], .string("gifts.auction.about"))
            let environment = DefaultEnvironment(strings: [
                "Star.Auction.Info.TopBidders": "Top %d bidders",
                "Star.Auction.Info.TopBiddersDescription": "%1$d gifts for %2$d bidders",
                "Star.Auction.Info.BidCarryoverDescription": "The next drop takes the remaining bids outside the top %d",
            ])
            let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "gift"), gift)
            XCTAssertEqual(try element("gift", in: runtime).style.image, "stars:auctionGift")
            let count = roundSize.asInt ?? 50
            let options = try element("options", in: runtime)
            XCTAssertEqual(contents(.image, of: options).map { $0.style.image }, ["icon.auctionTopBidders", "icon.auctionBidCarryover", "icon.auctionMissedBidders"])
            XCTAssertEqual(contents(.text, of: options).map { $0.style.text }, [
                "Top \(count) bidders", "\(count) gifts for \(count) bidders",
                "Star.Auction.Info.BidCarryover", "The next drop takes the remaining bids outside the top \(count)",
                "Star.Auction.Info.MissedBidders", "Star.Auction.Info.MissedBiddersDescription",
            ])
            var tappable = 0
            runtime.root.forEachDescendant { if $0.style.onTap != nil { tappable += 1 } }
            XCTAssertEqual(tappable, 0)
            XCTAssertFalse(runtime.handle("close"))
            XCTAssertFalse(runtime.handle("key", [.string("return")]))
            XCTAssertEqual(calls, ["auctionInfo"])
            XCTAssertTrue(runtime.handle("primary"))
            XCTAssertEqual(results, [[]])
            XCTAssertEqual(runtime.value(of: "gift"), gift)
            runtime.stopSources()
            XCTAssertEqual(calls, ["auctionInfo", "done", "dispose"])
        }
    }

    func testOptionsFollowTheHeadingAndGiftCentersLikeLegacyCenterX() throws {
        let libraries = LoomTelegramLibraries.registry()
        let runtime = LoomRuntime(document: try document(libraries), libraries: libraries, trust: .app)
        let layout = LayoutEngine(measurer: Measurer())
        layout.layout(runtime.root, in: CGSize(width: 339, height: 500))

        let gift = try frameInScreen(element("gift", in: runtime))
        XCTAssertEqual(gift, CGRect(x: 120, y: 20, width: 100, height: 100))
        let heading = try frameInScreen(element("heading", in: runtime))
        XCTAssertEqual(heading.minY, gift.maxY + 20)
        let options = try element("options", in: runtime)
        XCTAssertEqual(frameInScreen(options).minY, heading.maxY + 20)
        let icons = contents(.image, of: options).map(frameInScreen)
        let texts = contents(.text, of: options).map(frameInScreen)
        XCTAssertEqual(icons.map { $0.minX }, [20, 20, 20])
        XCTAssertEqual(icons.first?.minY, heading.maxY + 20)
        XCTAssertEqual(Set(texts.map { $0.minX }), [60])
        for i in 0..<3 {
            XCTAssertEqual(texts[i * 2].minY, icons[i].minY)
            XCTAssertEqual(texts[i * 2 + 1].minY, texts[i * 2].maxY + 5)
        }
        XCTAssertEqual(icons[1].minY, texts[1].maxY + 20)
    }
}
