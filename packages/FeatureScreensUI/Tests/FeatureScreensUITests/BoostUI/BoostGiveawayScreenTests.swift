import AppKit
import InputDataUI
import LoomAppKit
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import XCTest
@testable import FeatureScreensUI

final class BoostGiveawayScreenTests: XCTestCase {
    private var calls: [(String, [Value])] = []

    private lazy var environment = LoomUIEnvironment { [unowned self] in
        var context = LoomUIContext(theme: .light, localize: { $0 })
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let setup: Value = .record(["ready": true, "peer": .record(["id": "7", "title": "Design Weekly", "avatar": "", "private": false, "group": false]), "group": false,
                                    "peerLimit": 10, "boostsPerGift": 4, "date": 100, "maximumDate": 200, "prepaid": .null, "appStore": false])
        let premium: Value = .record(["monthly": 100, "options": .list([.record(["months": 12, "users": 10, "currency": "USD", "amount": 900, "storeTotals": .record([:])]),
                                                                       .record(["months": 12, "users": 1, "currency": "USD", "amount": 90, "storeTotals": .record([:])])])])
        libraries.implementSource("giveaway.setup") { _, _, emit in emit(setup); return {} }
        libraries.implementSource("giveaway.premiumOptions") { _, _, emit in emit(premium); return {} }
        libraries.implementSource("giveaway.starOptions") { _, _, emit in emit(.list([])); return {} }
        for name in ["ui.modal", "giveaway.pickRecipients", "giveaway.pickChannel", "giveaway.purchase"] {
            libraries.implementAction(name) { [unowned self] args, _ in self.calls.append((name, args)) }
        }
        context.libraries = libraries
        return context
    }

    override func setUp() {
        super.setUp()
        FeatureScreensTestTheme.install()
        BoostLoomScreens.register()
        calls = []
    }

    private func open() throws -> LoomScreenController {
        let presented = LoomScreens.controller("boost.giveaway", environment: environment, account: FeatureTestAccountContext(), native: ["peerId": PeerId(7)])
        let screen = try XCTUnwrap((presented as? LoomScreenModal)?.screen)
        _ = screen.view
        return screen
    }

    private func value(_ screen: LoomScreenController, _ slot: String) -> Value? { screen.loomView?.runtime.value(of: slot) }
    private func args(_ name: String) -> [[Value]] { calls.filter { $0.0 == name }.map(\.1) }
    private func country(_ id: String) -> Value { .record(["id": .string(id), "name": .string(id), "title": .string(id)]) }

    func testTheDocumentOpensTheCountryPickerWithItsSelection() throws {
        let screen = try open()
        XCTAssertTrue(screen.handle("open", ["all"]))
        let first = try XCTUnwrap(args("ui.modal").first)
        XCTAssertEqual(first.first, .string("app.country_picker"))
        XCTAssertEqual(first.dropFirst().first, .record(["selected": .list([]), "limit": 10]))
        XCTAssertEqual(first.last, .string("countriesPicked"))

        XCTAssertTrue(screen.handle("countriesPicked", [.list([country("US"), country("DE")])]))
        XCTAssertTrue(screen.handle("open", ["all"]))
        XCTAssertEqual(args("ui.modal").last?.dropFirst().first, .record(["selected": .list([country("US"), country("DE")]), "limit": 10]))
    }

    func testADismissedCountryPickerKeepsTheSelectionAndLaunchesWithItsCodes() throws {
        let screen = try open()
        XCTAssertTrue(screen.handle("countriesPicked", [.list([country("US")])]))
        XCTAssertTrue(screen.handle("open", ["all"]))
        XCTAssertEqual(value(screen, "countries"), .list([country("US")]))

        XCTAssertTrue(screen.handle("primary"))
        let draft = try XCTUnwrap(args("giveaway.purchase").first?.last)
        guard case let .record(fields) = draft else { return XCTFail("draft is not a record") }
        XCTAssertEqual(fields["countries"], .list(["US"]))
        XCTAssertEqual(fields["mode"], .string("random"))
    }

    func testChooseRandomlyIsOfferedOnlyOnceRecipientsArePicked() throws {
        let screen = try open()
        XCTAssertTrue(screen.handle("open", ["premium"]))
        XCTAssertEqual(args("giveaway.pickRecipients").last, ["recipientsPicked", .list([]), false])

        XCTAssertTrue(screen.handle("recipientsPicked", [.list([.record(["id": "5", "title": "Anna"])])]))
        XCTAssertEqual(value(screen, "mode"), .string("specific"))
        XCTAssertTrue(screen.handle("open", ["premium"]))
        XCTAssertEqual(args("giveaway.pickRecipients").last, ["recipientsPicked", .list(["5"]), true])

        XCTAssertTrue(screen.handle("recipientsPicked", [.list([])]))
        XCTAssertEqual(value(screen, "mode"), .string("random"))
        XCTAssertEqual(value(screen, "recipients"), .list([]))
    }

    func testTheHostOffersChooseRandomlyOnlyWhenTheDocumentAsks() {
        var offered: [Bool] = []
        var hooks = BoostHooks()
        hooks.selectGiveawayRecipients = { _, _, _, _, _, chooseRandomly in
            offered.append(chooseRandomly != nil)
            chooseRandomly?()
            return .complete()
        }
        let previous = BoostHooks.placeholder
        BoostHooks.install(hooks)
        defer { BoostHooks.install(previous) }
        let host = BoostLoomScreens.giveawayHost(FeatureTestAccountContext())
        var picked: [[PeerId]] = []
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: true)
        let origin = NSView()
        window.contentView = origin
        let call = LoomCall(origin: origin) { _, _ in }
        _ = host.pickRecipients(PeerId(7), [], false, call) { picked.append($0) }
        _ = host.pickRecipients(PeerId(7), [PeerId(5)], true, call) { picked.append($0) }
        XCTAssertEqual(offered, [false, true])
        XCTAssertEqual(picked, [[]])
    }
}
