import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StarGift_SelfAuction_FlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the preview shows a random model, backdrop and pattern of the gift's upgrade attributes, rotating on a timer (makeNextPattern) and stopping with the screen: testRotationUpdatesArtworkAndSubscriptionsCancel",
        "the auction state follows GiftAuctionContext: early-bid state, then the live round with its countdown, the gifts left and the drop size; the screen stays open across the transition: testEarlyBidTransitionsToLiveCountdownAndKeepsAuctionOpen",
        "the primary button opens the bid sheet (Star_AuctionBidController) for the generic gift: testEarlyBidTransitionsToLiveCountdownAndKeepsAuctionOpen (selfAuction.openBid)",
        "showAuctionInfo opens the auction info modal; learnMore opens the gift guide; dismiss closes: testGuideAvailabilityAndDismissUseTheirOwnActions",
        "a gift without a model or a non-generic gift keeps the preview without those parts and no bid: testMissingModelAndNonGenericGift",
    ]

    private final class Stubs {
        var clock: ((Value) -> Void)?
        var rotation: ((Value) -> Void)?
        var availability: ((Value) -> Void)?
        var rotations: [Int] = []
        var calls: [String] = []
        var cancellations: [String] = []
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.selfauction.loom"), encoding: .utf8)
    }

    private func gift(_ key: String) -> Value {
        .record([
            "id": .string("gift." + key), "key": .string(key), "label": .string(key),
            "glass": .bool(false), "surface": .string("card"), "clip": .bool(false),
            "sticker": .string("giftSticker:" + key), "backdrop": .string(""), "avatar": .string(""),
            "premiumBorder": .string(""), "value": .string(""),
        ])
    }

    private func make(_ stubs: Stubs, validGift: Bool = true, hasModel: Bool = true) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("selfAuction.preview") { args, _, update in
            let rotation = args[0].asInt ?? 0
            stubs.rotations.append(rotation)
            update(.record([
                "ready": .bool(true), "name": .string("Lab User"), "avatar": .string("peer:42"),
                "startDate": .int(100), "timeDifference": .double(0.5),
                "backdrop": .string("uniqueGiftBackdrop:1,2,3,0,\(rotation > 0 ? "f" : ""),h,96.0"), "artworkRevision": .int(rotation), "model": .string(hasModel ? "model:\(rotation)" : ""),
                "limited": validGift ? self.gift("limited") : .null,
                "upgraded": hasModel ? self.gift("upgraded-\(rotation)") : .null,
            ]))
            return { stubs.cancellations.append("preview") }
        }
        libraries.implementSource("selfAuction.auction") { _, _, update in
            stubs.availability = update
            return { stubs.cancellations.append("auction") }
        }
        libraries.implementSource("time.tick") { args, _, update in
            XCTAssertEqual(args[0].asInt, 2500)
            stubs.rotation = update
            return { stubs.cancellations.append("rotation") }
        }
        libraries.implementSource("time.now") { _, _, update in
            stubs.clock = update
            update(.double(90))
            return { stubs.cancellations.append("clock") }
        }
        libraries.implement("calls.countdown") { .string("T\($0[0].text)") }
        for action in ["selfAuction.openBid", "selfAuction.openAuctionInfo", "selfAuction.openGiftGuide", "ui.done"] {
            libraries.implementAction(action) { args, _ in
                stubs.calls.append(([action] + args.map(\.text)).joined(separator: " "))
            }
        }

        let text = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(text, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        let doc = try Document(data: LoomCompiler.compile(text, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["buttonState"], .string("button"))
        let environment = DefaultEnvironment(strings: [
            "Star.Auction.PlaceEarlyBid": "Place an Early Bid",
            "Star.Auction.PlaceBid": "Place a bid",
            "Star.Auction.Preview.Left": "%@ left",
            "Star.Auction.SendPreview.Left_other": "%d left",
            "Star.Auction.SendPreview.Sold_other": "%d sold",
            "Star.Auction.Preview.GiftsDroppedInfo_other": "%1$d gifts go to the %2$@.",
            "Star.Auction.Preview.TopBidders_other": "top %d bidders",
            "Star.Auction.PreviewSend.LearnMore": "Learn more >",
            "StarGift.SelfAuction.LearnMore": "Learn more about wearing Telegram Gifts >",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func absoluteFrame(_ element: Element) -> CGRect {
        var frame = element.frame
        var parent = element.parent
        while let ancestor = parent {
            frame = frame.offsetBy(dx: ancestor.frame.minX, dy: ancestor.frame.minY)
            parent = ancestor.parent
        }
        return frame
    }

    private func field(_ key: String, in slot: String, runtime: LoomRuntime) -> Value? {
        guard case let .record(record)? = runtime.value(of: slot) else { return nil }
        return record[key]
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let target = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(target.style.onTap, id), on: target)
        _ = runtime.flush()
    }

    func testEarlyBidTransitionsToLiveCountdownAndKeepsAuctionOpen() throws {
        let stubs = Stubs()
        let runtime = try make(stubs)
        let value = Value.record(["endDate": .int(150), "dropSize": .int(20), "dropsTotal": .int(5), "giftsLeft": .int(60)])
        stubs.availability?(value)
        _ = runtime.flush()
        XCTAssertEqual(field("title", in: "button", runtime: runtime), .string("Place an Early Bid"))
        XCTAssertNotNil(element(runtime, "availability"))
        XCTAssertNil(element(runtime, "countdown"))
        runtime.handle("primary")
        XCTAssertEqual(stubs.calls, ["selfAuction.openBid"])

        stubs.clock?(.double(99.6))
        _ = runtime.flush()
        XCTAssertEqual(field("title", in: "button", runtime: runtime), .string("Place a bid"))
        XCTAssertEqual(element(runtime, "countdown")?.style.text, "T50 left")
        stubs.clock?(.double(100.6))
        _ = runtime.flush()
        XCTAssertEqual(element(runtime, "countdown")?.style.text, "T49 left")
        runtime.handle("primary")
        XCTAssertEqual(stubs.calls, ["selfAuction.openBid", "selfAuction.openBid"])

        stubs.clock?(.int(151))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "countdown"))
        stubs.availability?(.record(["dropSize": .int(20)]))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "availability"))
        XCTAssertNil(element(runtime, "countdown"))
        XCTAssertEqual(field("enabled", in: "button", runtime: runtime), .bool(true))
    }

    func testGuideAvailabilityAndDismissUseTheirOwnActions() throws {
        let stubs = Stubs()
        let runtime = try make(stubs)
        stubs.availability?(.record(["dropSize": .int(10), "dropsTotal": .int(5), "giftsLeft": .int(0), "endDate": .int(120)]))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 360, height: 540))
        let avatar = try XCTUnwrap(element(runtime, "profile-avatar"))
        let limited = try XCTUnwrap(element(runtime, "gift.limited"))
        let upgraded = try XCTUnwrap(element(runtime, "gift.upgraded-0"))
        XCTAssertEqual(absoluteFrame(avatar).minX, 130)
        XCTAssertEqual(absoluteFrame(limited).minX, 20)
        XCTAssertEqual(absoluteFrame(upgraded).minX, 215)
        XCTAssertEqual(limited.frame.size, CGSize(width: 125, height: 125))
        try tap(runtime, "gift.limited")
        try tap(runtime, "gift.upgraded-0")
        try tap(runtime, "gift-guide")
        let info = try XCTUnwrap(element(runtime, "auction-info"))
        runtime.perform(action: try XCTUnwrap(info.style.onLink), on: info, arguments: [.string("auction-info")])
        try tap(runtime, "dismiss")
        XCTAssertEqual(stubs.calls, ["selfAuction.openGiftGuide gift-guide", "selfAuction.openAuctionInfo", "ui.done"])
    }

    func testRotationUpdatesArtworkAndSubscriptionsCancel() throws {
        let stubs = Stubs()
        let runtime = try make(stubs)
        XCTAssertNotNil(element(runtime, "gift.upgraded-0"))
        stubs.rotation?(.int(1))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "gift.upgraded-0"))
        XCTAssertNotNil(element(runtime, "gift.upgraded-1"))
        XCTAssertNotNil(element(runtime, "gift.limited"))
        XCTAssertEqual(field("model", in: "preview", runtime: runtime), .string("model:1"))
        let backdrop = try XCTUnwrap(element(runtime, "backdrop"))
        XCTAssertEqual(backdrop.kind, .image)
        XCTAssertEqual(backdrop.style.image, "uniqueGiftBackdrop:1,2,3,0,f,h,96.0")
        XCTAssertEqual(stubs.rotations, [0, 1])
        runtime.stopSources()
        XCTAssertEqual(stubs.cancellations.sorted(), ["auction", "clock", "preview", "preview", "rotation"])
    }

    func testMissingModelAndNonGenericGift() throws {
        let available = Stubs()
        let runtime = try make(available, hasModel: false)
        XCTAssertNotNil(element(runtime, "gift.limited"))
        XCTAssertNil(element(runtime, "gift.upgraded-0"))
        XCTAssertNil(element(runtime, "availability"))
        runtime.handle("primary")
        XCTAssertEqual(available.calls, ["selfAuction.openBid"])

        let invalid = Stubs()
        let invalidRuntime = try make(invalid, validGift: false)
        invalidRuntime.handle("primary")
        XCTAssertTrue(invalid.calls.isEmpty)
        XCTAssertEqual(field("enabled", in: "button", runtime: invalidRuntime), .bool(false))
        XCTAssertNil(element(invalidRuntime, "gifts"))
    }
}
