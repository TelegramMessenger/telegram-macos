import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PremiumBoardingFlowTests: XCTestCase {
    private final class Calls {
        var events: [String] = []
        var publish: ((Value) -> Void)?
        var replies: [String: () -> Void] = [:]
        var featureOpen = false
    }

    private func screen(_ calls: Calls, state: [String: Value] = [:]) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("PremiumUI/Sources/PremiumUI/Loom/premium.boarding.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("premiumBoarding.state") { _, _, update in
            calls.publish = update
            return { calls.publish = nil }
        }
        libraries.implementAction("premiumBoarding.appeared") { args, call in
            calls.events.append("appeared")
            calls.replies["loaded"] = { call.send(args[0].text, []) }
            calls.replies["close"] = { call.send(args[1].text, []) }
        }
        libraries.implementAction("premiumBoarding.openFeature") { args, _ in
            calls.featureOpen = true
            calls.events.append("feature \(args[0].text) \(args[1].text)")
        }
        libraries.implementAction("premiumBoarding.back") { args, call in
            calls.events.append("back")
            if calls.featureOpen { calls.featureOpen = false } else { call.send(args[0].text, []) }
        }
        libraries.implementAction("premiumBoarding.accept") { args, call in
            calls.events.append("accept \(args[1].text)")
            calls.replies["accept"] = { call.send(args[0].text, []) }
        }
        libraries.implementAction("premiumBoarding.copyLink") { _, _ in calls.events.append("copy") }
        libraries.implementAction("premiumBoarding.link") { args, call in
            calls.events.append("link \(args[1].text)")
            if args[1].text == "link:0" { call.send(args[0].text, []) }
        }
        libraries.implementAction("premiumBoarding.restore") { _, _ in calls.events.append("restore") }
        libraries.implementAction("premiumBoarding.toggleAds") { args, _ in calls.events.append("ads \(args[0].isTruthy)") }
        libraries.implementAction("navigate.link") { args, _ in calls.events.append("open \(args[0].text)") }
        libraries.implementAction("ui.toast") { args, _ in calls.events.append("toast \(args[0].text)") }
        libraries.implementAction("ui.reveal") { args, _ in calls.events.append("reveal \(args[0].text)") }
        libraries.implementAction("ui.done") { _, _ in calls.events.append("done") }

        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        XCTAssertEqual(document.meta["width"], .int(380))
        XCTAssertEqual(document.meta["header"], .bool(false))
        XCTAssertEqual(document.meta["fixedHeight"], .int(523))
        XCTAssertEqual(document.meta["analytics"], .string("premium.promo"))
        XCTAssertEqual(document.meta["scrollState"], .string("offset"))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), environment: DefaultEnvironment(strings: [:]), libraries: libraries, trust: .app)
        for (name, value) in state { runtime.set(name, value) }
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func perk(_ id: String, isNew: Bool = false) -> Value {
        .record(["id": .string(id), "title": .string(id.uppercased()), "detail": .string("About \(id)"), "icon": .string("premium-boarding-perk:0:0:\(id)"), "isNew": .bool(isNew)])
    }

    private func period(_ months: Int, discount: Int) -> Value {
        .record(["months": .int(months), "title": .string("\(months) months"), "price": .string("$\(months)"), "discount": .int(discount), "button": .string("Subscribe for \(months)")])
    }

    private func page(premium: Bool = false, source: String = "other", canPay: Bool = true, activate: Bool = false, giftLink: Value = .null, revision: Int = 1, featurePage: Value = .null) -> Value {
        let business = source == "business" || source == "business_standalone"
        return .record([
            "page": featurePage,
            "dim": .string("#00000066"),
            "ready": .bool(true),
            "revision": .int(revision),
            "source": .string(source),
            "isPremium": .bool(premium),
            "activateForFree": .bool(activate),
            "canPay": .bool(canPay),
            "premiumColor": .string("#7b61ffff"),
            "header": .record([
                "media": .string(business ? "premiumBoarding:scene:coin" : "premiumBoarding:scene:star"),
                "sticker": .bool(false), "lift": .bool(false),
                "title": .list([.record(["text": .string(business ? "Telegram Business" : "Telegram Premium")])]),
                "info": .list([.record(["text": .string("Go beyond the limits")])]),
                "label": .string(business ? "Telegram Business" : "Telegram Premium"), "detail": .string("Go beyond the limits"),
            ]),
            "giftLink": giftLink,
            "periods": .list([period(12, discount: 40), period(1, discount: 0)]),
            "business": .list([perk("business_location"), perk("business_hours")]),
            "perks": .list([perk("double_limits", isNew: true), perk("stories")]),
            "moreBusiness": .string("MORE"),
            "status": .list([.record(["text": .string("Read "), "link": .string("link:0")]), .record(["text": .string("terms")])]),
            "adsEnabled": .bool(false),
        ])
    }

    private func elements(_ root: Element) -> [Element] {
        [root] + root.children.flatMap(elements)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        return elements(runtime.root).first { $0.style.id == id }
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let element = try XCTUnwrap(element(id, in: runtime))
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        return elements(runtime.root).map { $0.style.text }
    }

    private func flushReplies() {
        let delivered = expectation(description: "replies reached the screen")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
    }

    func testSubscribeFlowSelectsPeriodsOpensFeaturesAndCloses() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertNil(element("accept", in: runtime))
        XCTAssertTrue(runtime.handle("appear"))
        try XCTUnwrap(calls.publish)(page())
        _ = runtime.flush()

        XCTAssertNotNil(element("period-12", in: runtime))
        XCTAssertNotNil(element("period-1", in: runtime))
        XCTAssertTrue(texts(runtime).contains("-40%"))
        XCTAssertFalse(texts(runtime).contains("-0%"))
        XCTAssertTrue(texts(runtime).contains("Subscribe for 12"))
        XCTAssertNil(element("toggle_ads", in: runtime))
        XCTAssertNil(element("about", in: runtime))
        XCTAssertNotNil(element("status", in: runtime))
        XCTAssertNotNil(element("dismiss", in: runtime))
        XCTAssertNil(element("business_location", in: runtime))

        try tap("period-1", in: runtime)
        XCTAssertEqual(runtime.value(of: "months"), .int(1))
        XCTAssertTrue(texts(runtime).contains("Subscribe for 1"))

        try tap("stories", in: runtime)
        XCTAssertEqual(calls.events, ["appeared", "feature stories 1"])
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(calls.events.last, "back")
        XCTAssertFalse(calls.events.contains("done"))

        try tap("accept", in: runtime)
        XCTAssertEqual(calls.events.last, "accept 1")
        try XCTUnwrap(calls.replies["accept"])()
        flushReplies()
        _ = runtime.flush()
        XCTAssertEqual(calls.events.last, "done")
    }

    func testFeaturePageSlidesInOverTheDimmedContentLikeTheLegacyStack() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("appear"))
        let publish = try XCTUnwrap(calls.publish)
        publish(page())
        XCTAssertNil(element("page", in: runtime))
        XCTAssertNil(element("page-dim", in: runtime))
        XCTAssertEqual(try XCTUnwrap(element("boarding-content", in: runtime)).style.offsetX, 0)

        publish(page(featurePage: .record(["id": .string("stories"), "animated": .bool(true)])))
        let content = try XCTUnwrap(element("boarding-content", in: runtime))
        XCTAssertEqual(content.style.offsetX, -30)
        XCTAssertEqual(content.style.animationCurve?.duration, 0.4)
        let bar = try XCTUnwrap(element("boarding-topbar", in: runtime))
        XCTAssertEqual(bar.style.offsetX, -30)
        XCTAssertEqual(bar.style.animationCurve?.duration, 0.4)
        XCTAssertTrue(bar.style.aboveNatives)
        var holder = bar.parent
        while let x = holder {
            XCTAssertNotEqual(x.style.id, "boarding-content")
            holder = x.parent
        }
        let dim = try XCTUnwrap(element("page-dim", in: runtime))
        XCTAssertEqual(dim.style.transition, "fade/0.35/easeOut|fade/0.35/easeOut")
        XCTAssertNotNil(dim.style.background)
        let sheet = try XCTUnwrap(element("page", in: runtime))
        XCTAssertEqual(sheet.kind, .media)
        XCTAssertEqual(sheet.style.image, "premiumBoarding:page")
        XCTAssertEqual(sheet.style.transition, "slideRight/0.4/spring|slideRight/0.4/spring")
        var ancestor = sheet.parent
        var raised = false
        while let x = ancestor {
            raised = raised || x.style.aboveNatives
            ancestor = x.parent
        }
        XCTAssertTrue(raised)

        publish(page())
        XCTAssertNil(element("page", in: runtime))
        XCTAssertEqual(try XCTUnwrap(element("boarding-content", in: runtime)).style.offsetX, 0)
        XCTAssertEqual(try XCTUnwrap(element("boarding-topbar", in: runtime)).style.offsetX, 0)
    }

    func testInitialFeaturePageAppearsWithoutMotionButLeavesSliding() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("appear"))
        try XCTUnwrap(calls.publish)(page(featurePage: .record(["id": .string("stories"), "animated": .bool(false)])))
        XCTAssertEqual(try XCTUnwrap(element("page", in: runtime)).style.transition, "none|slideRight/0.4/spring")
        XCTAssertEqual(try XCTUnwrap(element("page-dim", in: runtime)).style.transition, "none|fade/0.35/easeOut")
    }

    func testDismissButtonClosesWhenNoFeatureIsOpenAndBuyLinkAccepts() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publish)(page())
        XCTAssertTrue(runtime.handle("buy"))
        XCTAssertEqual(calls.events, ["accept 12"])
        XCTAssertTrue(runtime.handle("restore"))
        XCTAssertEqual(calls.events.last, "restore")
        try tap("dismiss", in: runtime)
        flushReplies()
        _ = runtime.flush()
        XCTAssertEqual(Array(calls.events.suffix(2)), ["back", "done"])
    }

    func testPaymentUnavailableDisablesAccept() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publish)(page(canPay: false))
        XCTAssertEqual(element("accept", in: runtime)?.style.disabled, true)
        XCTAssertTrue(runtime.handle("buy"))
        XCTAssertEqual(calls.events, [])

        try XCTUnwrap(calls.publish)(page(canPay: false, activate: true))
        XCTAssertEqual(element("accept", in: runtime)?.style.disabled, false)
        XCTAssertTrue(runtime.handle("buy"))
        XCTAssertEqual(calls.events, ["accept 12"])
    }

    func testPremiumShowsAboutAndNoAcceptBar() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publish)(page(premium: true))
        XCTAssertNil(element("accept", in: runtime))
        XCTAssertNil(element("period-12", in: runtime))
        XCTAssertNil(element("status", in: runtime))
        XCTAssertNotNil(element("about", in: runtime))
        XCTAssertTrue(runtime.handle("link", [.string("terms")]))
        XCTAssertTrue(runtime.handle("link", [.string("privacy")]))
        XCTAssertEqual(calls.events, ["open https://telegram.org/tos", "open https://telegram.org/privacy"])
    }

    func testGiftLinkCopies() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publish)(page(giftLink: .string("t.me/giftcode/abc")))
        XCTAssertTrue(texts(runtime).contains("t.me/giftcode/abc"))
        try tap("copy", in: runtime)
        XCTAssertEqual(calls.events, ["copy", "toast Share.Link.Copied"])
    }

    func testBusinessShowsBusinessPerksFirst() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publish)(page(source: "business"))
        XCTAssertNotNil(element("business_location", in: runtime))
        XCTAssertNotNil(element("double_limits", in: runtime))
        XCTAssertTrue(texts(runtime).contains("MORE"))
    }

    func testBusinessAndPremiumMountTheLegacyHeaderScene() throws {
        for (source, name, width) in [("business", "coin", 380.0), ("business_standalone", "coin", 960.0), ("other", "star", 380.0)] {
            let calls = Calls()
            let runtime = try screen(calls)
            try XCTUnwrap(calls.publish)(page(source: source))
            let scene = try XCTUnwrap(element("header-scene", in: runtime))
            LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: 523))
            XCTAssertEqual(scene.kind, .media)
            XCTAssertEqual(scene.style.image, "premiumBoarding:scene:\(name)")
            XCTAssertEqual(scene.frame, CGRect(x: 0, y: 5, width: width, height: 150))
        }
    }

    func testBusinessPeriodTapUpdatesBothAnimatedRadioMarks() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publish)(page(source: "business"))

        func radio(_ months: Int) throws -> Element {
            let row = try XCTUnwrap(element("period-\(months)", in: runtime))
            return try XCTUnwrap(elements(row).first { $0.style.checkmark == "premium-boarding:radio-on" })
        }

        let annual = try radio(12)
        let monthly = try radio(1)
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 523))
        XCTAssertEqual(annual.style.image, "premium-boarding:radio-off")
        XCTAssertEqual(annual.frame, CGRect(x: 15, y: 10, width: 20, height: 20))
        XCTAssertEqual(annual.style.value, 1)
        XCTAssertEqual(monthly.style.value, 0)

        try tap("period-1", in: runtime)
        XCTAssertTrue(try radio(12) === annual)
        XCTAssertTrue(try radio(1) === monthly)
        XCTAssertEqual(annual.style.value, 0)
        XCTAssertEqual(monthly.style.value, 1)
        XCTAssertTrue(texts(runtime).contains("Subscribe for 1"))
    }

    func testBusinessSettingsToggleAdsAndRevealFocus() throws {
        let calls = Calls()
        let runtime = try screen(calls, state: ["focus": .string("toggle_ads")])
        XCTAssertTrue(runtime.handle("appear"))
        try XCTUnwrap(calls.publish)(page(premium: true, source: "business_standalone"))
        XCTAssertNil(element("dismiss", in: runtime))
        XCTAssertNil(element("double_limits", in: runtime))
        let perk = try XCTUnwrap(element("business_location", in: runtime))
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 960, height: 550))
        XCTAssertEqual(element("header", in: runtime)?.frame.width, 960)
        XCTAssertEqual(perk.frame.width, 600)
        var leading = perk.frame.minX
        var parent = perk.parent
        while let current = parent {
            leading += current.frame.minX
            parent = current.parent
        }
        XCTAssertEqual(leading, 180)
        try XCTUnwrap(calls.replies["loaded"])()
        flushReplies()
        _ = runtime.flush()
        XCTAssertEqual(calls.events.last, "reveal toggle_ads")
        try tap("toggle_ads", in: runtime)
        XCTAssertEqual(calls.events.last, "ads true")
        XCTAssertTrue(runtime.handle("link", [.string("")]))
        XCTAssertEqual(calls.events.last, "open https://telegram.org/tos")
    }

    func testTitleBarFollowsScrollAndBottomBarFollowsEnd() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publish)(page())
        XCTAssertEqual(element("titlebar", in: runtime)?.style.opacity, 0)
        runtime.set("offset", .double(127))
        XCTAssertEqual(element("titlebar", in: runtime)?.style.opacity, 0)
        runtime.set("offset", .double(128))
        XCTAssertEqual(element("titlebar", in: runtime)?.style.opacity, 1)

        XCTAssertEqual(element("acceptbar", in: runtime)?.style.background, .token("card"))
        runtime.set("offset", .double(400))
        XCTAssertTrue(runtime.handle("scrollEnd"))
        XCTAssertEqual(element("acceptbar", in: runtime)?.style.background, .token("background"))
        runtime.set("offset", .double(399))
        XCTAssertEqual(element("acceptbar", in: runtime)?.style.background, .token("card"))
        runtime.set("offset", .double(400))
        XCTAssertEqual(element("acceptbar", in: runtime)?.style.background, .token("background"))
        try XCTUnwrap(calls.publish)(page(revision: 2))
        XCTAssertEqual(element("acceptbar", in: runtime)?.style.background, .token("card"))
    }

    func testAcceptButtonSitsInsideTheBottomBarLikeLegacy() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publish)(page(source: "business"))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 523))
        let bar = try XCTUnwrap(element("acceptbar", in: runtime))
        XCTAssertEqual(bar.frame.size, CGSize(width: 380, height: 60))
        let accept = try XCTUnwrap(element("accept", in: runtime))
        XCTAssertEqual(accept.frame, CGRect(x: 20, y: 10, width: 340, height: 40))
    }

    func testHeaderSceneIsNotCoveredByAScrollBackground() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publish)(page(source: "business"))
        _ = runtime.flush()
        let scrolls = elements(runtime.root).filter { $0.kind == .scroll }
        XCTAssertFalse(scrolls.isEmpty)
        for scroll in scrolls {
            XCTAssertNil(scroll.style.background)
        }
    }

    func testStatusLinkThatOpensAChatCloses() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publish)(page())
        let status = try XCTUnwrap(element("status", in: runtime))
        runtime.perform(action: try XCTUnwrap(status.style.onLink), on: status, arguments: [.string("link:0")])
        flushReplies()
        _ = runtime.flush()
        XCTAssertEqual(calls.events, ["link link:0", "done"])
    }
}
