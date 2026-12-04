import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class GiveawayFlowTests: XCTestCase {
    func testPremiumGiveawayConfiguresAndSubmitsOnePurchase() throws {
        let flow = try Flow()
        try flow.tap("add-channel")
        XCTAssertEqual(flow.calls.last, Call("giveaway.pickChannel", [.string("channelPicked"), .list([.string("1")])]))
        flow.send("channelPicked", [Flow.channel])
        XCTAssertEqual(flow.calls.last?.name, "ui.confirm")
        flow.send("channelConfirmed")
        try flow.tap("2")
        XCTAssertEqual(flow.calls.last?.name, "ui.menu")
        flow.send("removeChannel", [.string("2")])
        XCTAssertEqual(flow["channels"], .list([Flow.sponsor]))
        flow.send("channelPicked", [Flow.channel])
        flow.send("channelConfirmed")

        try flow.tap("new")
        try flow.tap("new")
        XCTAssertEqual(flow.calls.last, Call("giveaway.pickCountries", [.string("countriesPicked"), .list([])]))
        flow.send("countriesPicked", [.list([.string("CA")])])
        try flow.tap("date")
        XCTAssertEqual(flow.calls.last?.name, "ui.pickDate")
        flow.send("datePicked", [.int(3000)])
        XCTAssertEqual(flow.calls.last, Call("ui.alert", [.string("Giveaway.TooLongDate")]))
        XCTAssertEqual(flow["endDate"], .int(2000))
        flow.send("link", [.string("premium")])
        XCTAssertEqual(flow.calls.last?.name, "navigate.premium")
        try flow.tap("show-winners")
        try flow.tap("additional-prizes")
        flow.send("primary")
        XCTAssertEqual(flow.calls.last, Call("ui.shake", [.string("prize")]))
        let prize = try XCTUnwrap(flow.element("prize"))
        flow.runtime.writeBinding(prize, .string("A signed postcard"))
        flow.send("select", [.string("premium-quantity"), .int(2)])
        try flow.tap("duration-6")
        flow.send("primary")
        flow.send("primary")
        let purchases = flow.calls.filter { $0.name == "giveaway.purchase" }
        XCTAssertEqual(purchases, [Call("giveaway.purchase", [.string("purchaseResult"), .record([
            "mode": .string("random"), "quantity": .int(5), "months": .int(6), "starId": .string("500"),
            "recipients": .list([]), "channels": .list([.string("1"), .string("2")]), "countries": .list([.string("CA")]),
            "newSubscribers": .bool(true), "showWinners": .bool(true), "prize": .string("A signed postcard"), "date": .int(2000),
        ])])])
        XCTAssertEqual(flow["canSubmit"], .bool(false))
        flow.send("purchaseResult", [.string("invoiceMissing")])
        XCTAssertEqual(flow.calls.last, Call("ui.alert", [.string("Payments.Invoice.NotExists")]))
        XCTAssertEqual(flow["canSubmit"], .bool(true))
        flow.send("primary")
        flow.send("purchaseResult", [.string("paid")])
        XCTAssertEqual(flow.calls.suffix(3).map(\.name), ["giveaway.celebrate", "ui.alert", "ui.done"])
    }

    func testStarsUsesTheSelectedPackagesWinnerChoices() throws {
        let flow = try Flow()
        try flow.tap("stars")
        XCTAssertEqual(flow["selectedStars"], .string("500"))
        XCTAssertEqual(flow["selectedWinners"], .int(5))
        XCTAssertNil(flow.element("star-1000"))
        try flow.tap("star-more")
        try flow.tap("star-1000")
        XCTAssertEqual(flow["selectedWinners"], .int(2))
        flow.send("select", [.string("star-winners"), .int(1)])
        flow.send("primary")
        let draft = try XCTUnwrap(flow.calls.last?.args.last)
        guard case let .record(values) = draft else { return XCTFail("Expected the Stars draft") }
        XCTAssertEqual(values["mode"], .string("stars"))
        XCTAssertEqual(values["starId"], .string("1000"))
        XCTAssertEqual(values["quantity"], .int(10))
        flow.send("purchaseResult", [.string("cancelled")])
        XCTAssertEqual(flow["buying"], .bool(false))
    }

    func testPrepaidRequiresConfirmationAndUsesThePrepaidQuantity() throws {
        let flow = try Flow(prepaid: .record([
            "kind": .string("premium"), "months": .int(6), "quantity": .int(7), "stars": .int(0), "boosts": .int(0),
            "icon": .string("giveaway:prepaid"), "badge": .string("giveaway:badge"), "badgeWidth": .int(35), "badgeHeight": .int(20),
        ]))
        XCTAssertNotNil(flow.element("prepaid"))
        XCTAssertNil(flow.element("premium"))
        flow.send("primary")
        XCTAssertEqual(flow.calls.last?.name, "ui.confirm")
        XCTAssertFalse(flow.calls.contains { $0.name == "giveaway.purchase" })
        flow.send("launch")
        let draft = try XCTUnwrap(flow.calls.last?.args.last)
        guard case let .record(values) = draft else { return XCTFail("Expected the prepaid draft") }
        XCTAssertEqual(values["mode"], .string("prepaid"))
        XCTAssertEqual(values["quantity"], .int(7))
        XCTAssertEqual(values["months"], .int(6))
        flow.send("purchaseResult", [.string("failed")])
        XCTAssertEqual(flow.calls.last, Call("ui.alert", [.string("Premium.Purchase.ErrorUnknown")]))
        XCTAssertEqual(flow["canSubmit"], .bool(true))
    }

    func testDirectRecipientsAndChooseRandomly() throws {
        let flow = try Flow()
        try flow.tap("premium")
        XCTAssertEqual(flow.calls.last, Call("giveaway.pickRecipients", [.string("recipientsPicked"), .list([])]))
        let users: [Value] = [
            .record(["id": .string("20"), "title": .string("Taylor")]),
            .record(["id": .string("21"), "title": .string("Morgan")]),
        ]
        flow.send("recipientsPicked", [.list(users)])
        XCTAssertEqual(flow["mode"], .string("specific"))
        XCTAssertNil(flow.element("add-channel"))
        flow.send("primary")
        let draft = try XCTUnwrap(flow.calls.last?.args.last)
        guard case let .record(values) = draft else { return XCTFail("Expected the direct gift draft") }
        XCTAssertEqual(values["recipients"], .list([.string("20"), .string("21")]))
        XCTAssertEqual(values["quantity"], .int(2))
        flow.send("purchaseResult", [.string("cancelled")])
        try flow.tap("premium")
        XCTAssertEqual(flow.calls.last, Call("giveaway.pickRecipients", [.string("recipientsPicked"), .list([.string("20"), .string("21")])]))
        flow.send("recipientsPicked", [.list([])])
        XCTAssertEqual(flow["mode"], .string("random"))
        XCTAssertNotNil(flow.element("add-channel"))
    }

    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: [Value]) {
            self.name = name
            self.args = args
        }
    }

    private final class Recorder {
        var calls: [Call] = []
    }

    private struct Flow {
        static let sponsor: Value = .record(["id": .string("1"), "title": .string("Sponsor"), "avatar": .string("peer:1"), "private": .bool(false), "group": .bool(false)])
        static let channel: Value = .record(["id": .string("2"), "title": .string("Private"), "avatar": .string("peer:2"), "private": .bool(true), "group": .bool(false)])

        let runtime: LoomRuntime
        let recorder: Recorder
        var calls: [Call] { recorder.calls }
        subscript(_ slot: String) -> Value? { runtime.value(of: slot) }

        init(prepaid: Value = .null) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("BoostUI/Sources/BoostUI/Loom/boost.giveaway.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let recorder = Recorder()
            self.recorder = recorder
            for name in ["giveaway.pickRecipients", "giveaway.pickChannel", "giveaway.pickCountries", "giveaway.purchase", "giveaway.celebrate", "navigate.premium", "ui.confirm", "ui.alert", "ui.done", "ui.menu", "ui.pickDate", "ui.shake"] {
                libraries.implementAction(name) { args, _ in recorder.calls.append(Call(name, args)) }
            }
            libraries.implement("giveaway.fullDate") { .string("Date \($0[0].text)") }
            libraries.implement("giveaway.prizeSubscriptions") { _ in .string("subscriptions") }
            libraries.implementSource("giveaway.setup") { _, _, update in
                update(.record([
                    "ready": .bool(true), "peer": Self.sponsor, "group": .bool(false), "peerLimit": .int(3),
                    "boostsPerGift": .int(4), "date": .int(1000), "maximumDate": .int(2000), "prepaid": prepaid, "appStore": .bool(false),
                ]))
                return {}
            }
            libraries.implementSource("giveaway.premiumOptions") { _, _, update in
                let options: [Value] = [(12, 10), (12, 1), (6, 5)].map { months, users in
                    .record(["months": .int(months), "users": .int(users), "amount": .int(100), "currency": .string("USD"), "storeTotals": .record([:])])
                }
                update(.record(["monthly": .int(100), "options": .list(options)]))
                return {}
            }
            libraries.implementSource("giveaway.starOptions") { _, _, update in
                let extended = Self.stars(1000, extended: true, isDefault: false, winners: [(2, 500, true), (10, 100, false)])
                let standard = Self.stars(500, extended: false, isDefault: true, winners: [(1, 500, false), (5, 100, true)])
                update(.list([extended, standard]))
                return {}
            }
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.meta["analytics"], .string("boosts.giveaway_create"))
            runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func send(_ event: String, _ values: [Value] = []) {
            XCTAssertTrue(runtime.handle(event, values))
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            func find(_ node: Element) -> Element? {
                node.style.id == id ? node : node.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let node = try XCTUnwrap(element(id), "Missing \(id)")
            runtime.perform(action: try XCTUnwrap(node.style.onTap), on: node)
            _ = runtime.flush()
        }

        private static func stars(_ count: Int, extended: Bool, isDefault: Bool, winners: [(Int, Int, Bool)]) -> Value {
            .record([
                "id": .string(String(count)), "stars": .int(count), "amount": .int(100), "currency": .string("USD"),
                "boosts": .int(10), "default": .bool(isDefault), "extended": .bool(extended),
                "winners": .list(winners.map { .record(["users": .int($0.0), "perUser": .int($0.1), "default": .bool($0.2)]) }),
            ])
        }
    }
}
