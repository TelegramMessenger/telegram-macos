import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PremiumGiftingFlowTests: XCTestCase {
    private final class Calls {
        var events: [String] = []
        var publish: ((Value) -> Void)?
        var settle: ((String) -> Void)?
        var closePerk: (() -> Void)?
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/premium.gifting.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("premiumGifting.catalog") { _, _, update in
            calls.publish = update
            return { calls.publish = nil }
        }
        libraries.implementAction("premiumGifting.purchase") { args, call in
            calls.events.append("purchase \(args[1].text)")
            calls.settle = { status in call.send(args[0].text, [.string(status)]) }
        }
        libraries.implementAction("premiumGifting.openPerk") { args, call in
            calls.events.append("perk \(args[0].text)")
            calls.closePerk = { call.send("perkClosed", []) }
        }
        libraries.implementAction("premiumGifting.celebrate") { _, _ in calls.events.append("celebrate") }
        libraries.implementAction("navigate.link") { args, _ in calls.events.append("link \(args[0].text)") }
        libraries.implementAction("ui.toast") { args, _ in calls.events.append("toast \(args[0].text)") }
        libraries.implementAction("ui.done") { _, _ in calls.events.append("done") }

        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        XCTAssertEqual(document.meta["width"], .int(380))
        XCTAssertEqual(document.meta["headerContentInset"], .int(56))
        XCTAssertEqual(document.meta["analytics"], .string("premium.gift"))
        XCTAssertEqual(document.meta["titleState"], .string("headerTitle"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        let environment = DefaultEnvironment(strings: [
            "Premium.Gift.GetAccess.OneToThree": "Get **%@** access",
            "Premium.Gift.GetAccess.MoreThanThree": "Get **%@** and **%@** more access",
            "Premium.Gift.Sent.One.Text": "Notified **%@**",
            "Premium.Gift.Sent.Multiple.MoreThanThree": "Notified **%@** and %@ more",
            "Premium.Gift.ReceiveBoost": "You will receive %@ boosts",
        ])
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func offer(_ months: Int, _ amount: Int, total: Value = .null) -> Value {
        .record(["months": .int(months), "amount": .int(amount), "currency": .string("USD"), "storeTotal": total])
    }

    private func catalog(_ names: [String], products: [Value]) -> Value {
        .record([
            "ready": .bool(true),
            "recipients": .list(names.map { .record(["id": .string($0), "name": .string($0), "title": .string($0), "avatar": .string("peer:\($0)")]) }),
            "products": .list(products),
            "monthlyAmount": .int(500),
            "boostsPerGift": .int(4),
            "perks": .list([.record(["id": .string("business"), "title": .string("Business"), "detail": .string("Tools"), "icon": .string("premium-perk:business")])]),
        ])
    }

    private func elements(_ root: Element) -> [Element] {
        [root] + root.children.flatMap(elements)
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        _ = runtime.flush()
        let element = try XCTUnwrap(elements(runtime.root).first { $0.style.id == id })
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
    }

    private func waitForReply() {
        let delivered = expectation(description: "Purchase result reached the screen")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
    }

    private func button(_ title: String, enabled: Bool) -> Value {
        .record(["title": .string(title), "enabled": .bool(enabled)])
    }

    func testSelectsFirstOfferPerDurationAndFinishesMultipleGifts() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.events, [])

        try XCTUnwrap(calls.publish)(catalog(["Ada", "Grace", "Lin", "Noor"], products: [
            offer(12, 4_000), offer(6, 2_000, total: .string("Store total")), offer(6, 9_999),
        ]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "selectedMonths"), .int(12))
        let initial = elements(runtime.root)
        XCTAssertEqual(initial.filter { $0.style.id == "duration-6" }.count, 1)
        XCTAssertTrue(initial.contains { $0.style.text == "$20.00 x 4" })
        XCTAssertTrue(initial.contains { $0.style.text == "$160.00" })
        XCTAssertTrue(initial.contains { $0.style.text == "Store total" })
        XCTAssertTrue(initial.contains { $0.style.text == "-33%" })
        let hero = try XCTUnwrap(initial.first { $0.style.image == "premiumGifting:scene" })
        XCTAssertFalse(hero.style.aboveNatives)
        XCTAssertEqual(hero.style.value, 0)
        XCTAssertEqual(hero.parent?.style.accessibilityLabel, "Ada, Grace, Lin")
        XCTAssertEqual(hero.parent?.style.accessibilityValue, .string("+1"))
        XCTAssertEqual(initial.filter { $0.style.image.hasPrefix("peer:") }.map(\.style.image), ["peer:Ada", "peer:Grace", "peer:Lin"])
        XCTAssertTrue(initial.contains { $0.style.text == "+1" })
        XCTAssertTrue(try XCTUnwrap(initial.first { $0.style.id == "hero-portraits" }).style.aboveNatives)
        XCTAssertEqual(try XCTUnwrap(initial.first { $0.style.id == "hero-portraits" }).style.opacity, 1)
        let recipientMessage = try XCTUnwrap(initial.first { $0.style.id == "recipient-message" })
        XCTAssertTrue(recipientMessage.style.text.contains("Ada, Grace, Lin"))
        XCTAssertTrue(recipientMessage.style.aboveNatives)
        XCTAssertTrue(try XCTUnwrap(initial.first { $0.style.id == "gift-boosts" }).style.aboveNatives)

        try tap("business", in: runtime)
        try tap("duration-6", in: runtime)
        XCTAssertEqual(runtime.value(of: "selectedMonths"), .int(6))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        try tap("duration-12", in: runtime)
        XCTAssertEqual(runtime.value(of: "selectedMonths"), .int(6))
        XCTAssertEqual(runtime.value(of: "button"), button("Premium.Gift.Title", enabled: false))
        XCTAssertEqual(calls.events, ["perk business", "purchase 6"])

        try XCTUnwrap(calls.settle)("paid")
        try XCTUnwrap(calls.settle)("paid")
        waitForReply()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "buying"), .bool(false))
        XCTAssertEqual(runtime.value(of: "gifted"), .bool(true))
        XCTAssertEqual(runtime.value(of: "headerTitle"), .string("Premium.Gift.Sent.Multiple.Title"))
        XCTAssertEqual(runtime.value(of: "button"), button("Premium.Gift.Sent.Close", enabled: true))
        let giftedHero = try XCTUnwrap(elements(runtime.root).first { $0.style.image == "premiumGifting:scene" })
        XCTAssertTrue(giftedHero === hero)
        XCTAssertEqual(giftedHero.style.value, 1)
        XCTAssertEqual(giftedHero.parent?.style.accessibilityLabel, "VoiceOver.Common.Premium")
        XCTAssertEqual(try XCTUnwrap(elements(runtime.root).first { $0.style.id == "hero-portraits" }).style.opacity, 0)
        XCTAssertTrue(try XCTUnwrap(elements(runtime.root).first { $0.style.id == "recipient-message" }).style.aboveNatives)
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "gift-boosts" })
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id.hasPrefix("duration-") })
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.events, ["perk business", "purchase 6", "celebrate", "done"])
        runtime.stopSources()
        XCTAssertNil(calls.publish)
    }

    func testPerkSheetSlidesOverADimBackdropThatClosesIt() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try XCTUnwrap(calls.publish)(catalog(["Ada"], products: [offer(12, 4_000)]))
        _ = runtime.flush()
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "perk-dim" })

        try tap("business", in: runtime)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "openedPerk"), .string("business"))
        XCTAssertEqual(calls.events, ["perk business"])
        let dim = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "perk-dim" })
        XCTAssertEqual(dim.style.transition, "fade/0.2/easeOut|fade/0.2/easeOut")
        XCTAssertEqual(dim.style.opacity, 0.7, accuracy: 0.0001)
        XCTAssertEqual(dim.style.accessibilityLabel, "VoiceOver.Common.Close")
        XCTAssertNotNil(dim.style.onTap)
        let sheet = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "perk-sheet" })
        XCTAssertEqual(sheet.kind, .media)
        XCTAssertEqual(sheet.style.image, "premiumGifting:perk:business")
        XCTAssertTrue(sheet.style.transition.hasPrefix("slideBottomFade@"))
        XCTAssertTrue(sheet.style.transition.contains("/0.2/spring|slideBottom@"))
        XCTAssertTrue(sheet.style.transition.hasSuffix("/0.2/easeInOut"))
        XCTAssertEqual(sheet.style.margin?.top, 100)
        XCTAssertTrue(try XCTUnwrap(sheet.parent).style.aboveNatives)

        try tap("perk-dim", in: runtime)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "openedPerk"), .string(""))
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "perk-sheet" })

        try tap("business", in: runtime)
        _ = runtime.flush()
        XCTAssertNotNil(elements(runtime.root).first { $0.style.id == "perk-sheet" })
        try XCTUnwrap(calls.closePerk)()
        waitForReply()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "openedPerk"), .string(""))
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "perk-sheet" })
    }

    func testRetriesAfterAllPurchaseFailuresAndOpensBothLegalLinks() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let publish = try XCTUnwrap(calls.publish)
        publish(catalog([], products: [offer(12, 4_000)]))
        XCTAssertTrue(runtime.handle("primary"))
        publish(catalog(["Ada"], products: [offer(3, 1_000)]))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.events, [])
        try tap("duration-3", in: runtime)

        let failures = [
            ("cancelled", nil),
            ("invoiceMissing", "Payments.Invoice.NotExists"),
            ("unknown", "Premium.Purchase.ErrorUnknown"),
            ("network", "Premium.Purchase.ErrorNetwork"),
            ("notAllowed", "Premium.Purchase.ErrorNotAllowed"),
            ("cantMakePayments", "Premium.Purchase.ErrorCantMakePayments"),
            ("storeCancelled", "Premium.Boarding.AppStore.Cancelled"),
        ]
        for (status, message) in failures {
            calls.events.removeAll()
            XCTAssertTrue(runtime.handle("primary"))
            try XCTUnwrap(calls.settle)(status)
            waitForReply()
            XCTAssertEqual(calls.events, ["purchase 3"] + (message.map { ["toast \($0)"] } ?? []))
            XCTAssertEqual(runtime.value(of: "button"), button("Premium.Gift.Title", enabled: true))
            XCTAssertEqual(runtime.value(of: "gifted"), .bool(false))
        }

        calls.events.removeAll()
        XCTAssertTrue(runtime.handle("link", [.string("terms")]))
        XCTAssertTrue(runtime.handle("link", [.string("privacy")]))
        XCTAssertTrue(runtime.handle("link", [.string("other")]))
        XCTAssertTrue(runtime.handle("primary"))
        try XCTUnwrap(calls.settle)("paid")
        waitForReply()
        XCTAssertEqual(runtime.value(of: "headerTitle"), .string("Premium.Gift.Sent.One.Title"))
        XCTAssertEqual(calls.events, ["link https://telegram.org/tos", "link https://telegram.org/privacy", "purchase 3", "celebrate"])
    }
}
