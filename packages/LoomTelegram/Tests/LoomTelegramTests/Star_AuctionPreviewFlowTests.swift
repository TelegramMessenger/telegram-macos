import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

// Legacy behaviour (S-173):
// - Header shows gift title (fallback Star.Auction.Preview.Auction), animated gift and radial backdrop from gift.background
// - Backdrop: RadialGradientView with [centerColor, edgeColor] through theme.contentFilter (centre 0.5/0.5, end at the corner), filling the header; nothing drawn without a background
// - Upcoming auction (start > now): "Upcoming" badge and intro "Learn more about gifts" link opening the Star Gifts guide (openLearn)
// - Finished auction: "Ended" badge and the same "Learn more about gifts" link
// - Active auction: intro "Top N bidders ... Learn more >" whose empty link opens auction rules (openAbout)
// - Details table only when auction state is loaded and gift has auctionGiftsPerRound: Starts/Started, Ends
// - Upcoming rows: Quantity (rounds x drop size), Rounds, one row per schedule round with duration / "each" / late-bid extension
// - Active rows: Current round "X of Y", Availability "dropSize*(total-current) of dropSize*total"
// - Finished rows (when gift.availability exists): Average price with star icon, Availability "remains of total"
// - Footer link: acquired items count opens getGiftAuctionAcquiredGifts with modal progress then Star_AuctionAcquiredController (openAcquired)
// - Otherwise footer link: View N variants opens StarGift_ModelBuilderController (openVariants)
// - More menu: About (openAbout), Share (StarsHooks.shareLink), Copy Link (copyToClipboard + "Link copied" toast)
// - Close button dismisses without joining
// - Primary button: Join, or Place Early Bid when auctionStartDate > now, or OK once the end date passed
// - Button subtext (afterTransaction updateDone set(subtext:)): "Starts in X" for an early bid, "X left" otherwise, updated every tick; removed once the end date passed
// - Primary press calls the join callback (caller opens bid/self-auction/preview) unless the auction is over, then closes
// - Live auction state subscription (auctionContext.state) and repeating timer, stopped when the screen goes away
// - Analytics screen gifts.auction

final class Star_AuctionPreviewFlowTests: XCTestCase {
    private final class Calls {
        var publish: ((Value) -> Void)?
        var stops = 0
        var clock: ((Value) -> Void)?
        var clockStops = 0
        var actions: [String] = []
        var menuItems: [Value] = []
        var results: [Value] = []
        var rows: [Value] = []
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.auctionpreview.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("StarAuctionPreview.state") { _, _, update in
            calls.publish = update
            return { calls.stops += 1 }
        }
        libraries.implementSource("time.now") { _, _, update in
            calls.clock = update
            update(.double(1_000))
            return { calls.clockStops += 1 }
        }
        libraries.implement("StarAuctionPreview.countdown") { args in
            let seconds = args[0].asInt ?? 0
            return .string("\(seconds / 3600)h \((seconds % 3600) / 60)m")
        }
        libraries.implement("StarAuctionPreview.tableLayout") { args in
            XCTAssertEqual(args.first, .int(340))
            calls.rows = args[1].asList ?? []
            return .record(["left": .int(110), "heights": .list(calls.rows.map { _ in .int(40) }), "hairline": .double(0.5)])
        }
        libraries.implement("format.number") { .string($0[0].text) }
        for action in ["openAbout", "openLearn", "share", "copyLink", "openAcquired", "openVariants"] {
            libraries.implementAction("StarAuctionPreview." + action) { _, _ in calls.actions.append(action) }
        }
        libraries.implementAction("ui.menu") { args, _ in
            calls.actions.append(args[0].text)
            calls.menuItems = args[1].asList ?? []
        }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        libraries.implementAction("ui.toast") { args, _ in calls.actions.append(args[0].text) }

        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["analytics"], .string("gifts.auction"))
        let strings = DefaultEnvironment(strings: ["Star.Auction.Preview.AuctionStartsIn": "Starts in %@", "Star.Auction.Preview.Left": "%@ left"])
        let runtime = LoomRuntime(document: document, environment: strings, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func button(_ title: String, _ subtitle: String) -> Value {
        .record(["title": .string(title), "subtitle": .string(subtitle)])
    }

    private func spans(_ label: String, _ target: String) -> Value {
        .list([.record(["text": .string(label), "link": .string(target)])])
    }

    private func data(_ overrides: [String: Value] = [:]) -> Value {
        let initial: [String: Value] = [
            "ready": .bool(true), "hasGift": .bool(true), "title": .string("Crystal Heart"), "backdrop": .list([.string("#876ab4"), .string("#463565")]),
            "intro": spans("Learn more", "about"), "introMore": spans("Learn about gifts", "learn"),
            "hasDetails": .bool(true), "finished": .bool(false),
            "startDate": .int(500), "endDate": .int(4_600), "auctionStart": .int(0), "timeDifference": .double(0.5),
            "start": .string("Start date"), "end": .string("End date"),
            "dropSize": .int(50), "currentRound": .int(2), "totalRounds": .int(10),
            "rounds": .list([
                .record(["id": .int(0), "from": .int(1), "to": .int(1), "duration": .string("2 hours + 5 minutes for late bids in top 5")]),
                .record(["id": .int(1), "from": .int(2), "to": .int(10), "duration": .string("1 hour each")]),
            ]),
            "averagePrice": .int(4125), "availability": .record(["remains": .int(80), "total": .int(500)]),
            "acquired": .null, "variants": .null,
        ]
        return .record(initial.merging(overrides) { _, value in value })
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func search(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(search).first
        }
        return search(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    private func link(_ runtime: LoomRuntime, _ id: String, target: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onLink, id), on: element, arguments: [.string(target)])
        _ = runtime.flush()
    }

    private func ids(_ rows: [Value]) -> [String] {
        rows.compactMap { value in
            guard case let .record(record) = value else { return nil }
            return record["id"]?.asString
        }
    }

    func testUpcomingShowsScheduleAndRoutesHeaderAndFooterActions() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.publish?(data(["startDate": .int(5_000), "auctionStart": .int(4_600), "endDate": .int(9_000), "variants": spans("View variants", "variants")]))
        XCTAssertNotNil(find(runtime, "round-1"))
        XCTAssertNil(find(runtime, "countdown"))
        XCTAssertEqual(ids(calls.rows), ["start", "end", "quantity", "rounds", "round-0", "round-1"])
        XCTAssertEqual(runtime.value(of: "button"), button("Star.Auction.Preview.PlaceEarlyBid", "Starts in 1h 0m"))
        try link(runtime, "intro", target: "learn")
        try link(runtime, "gift-link", target: "variants")
        XCTAssertEqual(find(runtime, "title")?.style.text, "Crystal Heart")
        XCTAssertEqual(find(runtime, "status")?.style.text, "ChatList.UpcomingAuction")
        calls.clock?(.double(1_060))
        XCTAssertEqual(runtime.value(of: "button"), button("Star.Auction.Preview.PlaceEarlyBid", "Starts in 0h 59m"))
        try tap(runtime, "more")
        XCTAssertEqual(ids(calls.menuItems), ["about", "share", "copy"])
        for action in ["about", "share", "copy"] {
            XCTAssertTrue(runtime.handle("picked", [.string(action)]))
        }
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["openLearn", "openVariants", "picked", "openAbout", "share", "copyLink", "Share.Link.Copied"])
        XCTAssertEqual(calls.results, [.string("join")])
    }

    func testActiveUpdatesToFinishedAndOnlyJoinsBeforeTheEnd() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.publish?(data(["acquired": spans("2 items bought", "acquired"), "variants": spans("View variants", "variants")]))
        XCTAssertNotNil(find(runtime, "current"))
        XCTAssertEqual(ids(calls.rows), ["start", "end", "current", "availability"])
        XCTAssertEqual(runtime.value(of: "button"), button("Star.Auction.Preview.Join", "1h 0m left"))
        XCTAssertNil(find(runtime, "status"))
        XCTAssertNil(find(runtime, "countdown"))
        calls.clock?(.double(1_060))
        XCTAssertEqual(runtime.value(of: "button"), button("Star.Auction.Preview.Join", "0h 59m left"))
        try link(runtime, "intro", target: "about")
        try link(runtime, "gift-link", target: "acquired")
        XCTAssertTrue(runtime.handle("primary"))

        calls.clock?(.double(4_600))
        XCTAssertNotNil(find(runtime, "current"))
        XCTAssertEqual(runtime.value(of: "button"), button("Modal.OK", ""))
        XCTAssertTrue(runtime.handle("primary"))

        let finished = data(["finished": .bool(true)])
        calls.publish?(finished)
        XCTAssertNil(find(runtime, "current"))
        XCTAssertNotNil(find(runtime, "price"))
        XCTAssertEqual(ids(calls.rows), ["start", "end", "price", "availability"])
        XCTAssertEqual(runtime.value(of: "button"), button("Modal.OK", ""))
        XCTAssertEqual(find(runtime, "status")?.style.text, "Star.Auction.Preview.Ended")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions, ["openAbout", "openAcquired"])
        XCTAssertEqual(calls.results, [.string("join"), .null, .null])
        XCTAssertEqual(runtime.value(of: "data"), finished)
    }

    func testHeaderBackdropIsTheGiftsRadialGradientAndFollowsItsColours() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.publish?(data())
        let backdrop = try XCTUnwrap(find(runtime, "backdrop"))
        guard case let .record(gradient) = backdrop.style.gradient else { return XCTFail("no gradient") }
        XCTAssertEqual(gradient["type"], .string("radial"))
        XCTAssertEqual(gradient["colors"], .list([.string("#876ab4"), .string("#463565")]))
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 340, height: 600))
        let header = try XCTUnwrap(find(runtime, "header"))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "backdrop")).frame.size, header.frame.size)
        XCTAssertGreaterThan(header.frame.height, 100)

        calls.publish?(data(["backdrop": .list([.string("#4c4c4c"), .string("#262626")])]))
        guard case let .record(filtered) = find(runtime, "backdrop")?.style.gradient else { return XCTFail("no gradient") }
        XCTAssertEqual(filtered["colors"], .list([.string("#4c4c4c"), .string("#262626")]))

        calls.publish?(data(["backdrop": .null]))
        XCTAssertNil(find(runtime, "backdrop"))
        XCTAssertNotNil(find(runtime, "title"))
    }

    func testUnloadedPreviewCanCloseWithoutJoiningAndStopsItsSource() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.publish?(data(["hasDetails": .bool(false)]))
        XCTAssertNotNil(find(runtime, "header"))
        XCTAssertNil(find(runtime, "details"))
        XCTAssertNil(find(runtime, "gift-link"))
        XCTAssertEqual(runtime.value(of: "button"), button("Star.Auction.Preview.Join", ""))
        try tap(runtime, "dismiss")
        XCTAssertEqual(calls.results, [.null])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.results, [.null, .string("join")])
        XCTAssertTrue(calls.actions.isEmpty)
        runtime.stopSources()
        XCTAssertEqual(calls.stops, 1)
        XCTAssertEqual(calls.clockStops, 1)
    }

    func testEarlyBidOpensAndTheAuctionEndsWithTheEngineClockAndServerOffset() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        calls.publish?(data(["startDate": .int(1_100), "auctionStart": .int(1_050), "endDate": .int(1_300)]))
        XCTAssertEqual(runtime.value(of: "button"), button("Star.Auction.Preview.PlaceEarlyBid", "Starts in 0h 0m"))
        XCTAssertEqual(find(runtime, "status")?.style.text, "ChatList.UpcomingAuction")
        calls.clock?(.double(1_049.4))
        XCTAssertEqual(runtime.value(of: "button"), button("Star.Auction.Preview.PlaceEarlyBid", "Starts in 0h 0m"))
        calls.clock?(.double(1_049.5))
        XCTAssertEqual(runtime.value(of: "button"), button("Star.Auction.Preview.Join", "0h 4m left"))
        XCTAssertEqual(find(runtime, "status")?.style.text, "ChatList.UpcomingAuction")
        calls.clock?(.double(1_099.5))
        XCTAssertNil(find(runtime, "status"))
        calls.clock?(.double(1_299.5))
        XCTAssertEqual(runtime.value(of: "button"), button("Modal.OK", ""))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.results, [.null])
    }
}
