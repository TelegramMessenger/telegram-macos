import Foundation
import XCTest
import AppAnalytics; import InputDataUI
@testable import LockdownMode
import LoomCore
import LoomUI
import PlatformServices
@testable import StarsUI
final class PaymentWebLockdownTests: XCTestCase {
    private let suite = "PaymentWebLockdownTests-\(UUID().uuidString)", previous = LockdownMode.defaults

    override func setUp() { LockdownMode.defaults = UserDefaults(suiteName: suite)! }

    override func tearDown() {
        LockdownMode.defaults.removePersistentDomain(forName: suite)
        LockdownMode.defaults = previous
    }

    func testTheFormTokenIsTakenOnceFromTheMainFrame() throws {
        let harness = try PaymentPageHarness(verification: false)
        let form: (String) -> [String: Any] = { ["eventName": "payment_form_submit", "eventData": $0] }
        let valid = "{\"title\":\"Card\",\"credentials\":{\"id\":\"tok\"}}"
        XCTAssertEqual(harness.page.setup.messageName, "performAction")
        XCTAssertEqual(harness.page.setup.script?.contains("TelegramWebviewProxy"), true)
        XCTAssertEqual(harness.page.loaded.map(\.absoluteString), ["https://pay.example/form"])
        harness.page.setup.received(form(valid), false)
        harness.page.setup.received("payment_form_submit", true)
        harness.page.setup.received(["eventName": "other", "eventData": valid], true)
        harness.page.setup.received(form(""), true)
        harness.page.setup.received(form(String(repeating: " ", count: 256 * 1024) + valid), true)
        harness.settle(0.3)
        XCTAssertEqual(harness.changes, [])
        harness.page.setup.received(form(valid), true)
        harness.page.setup.received(form(valid), true)
        harness.wait { !harness.changes.isEmpty }
        harness.settle(0.1)
        XCTAssertEqual(harness.changes, ["done"])
        XCTAssertEqual(harness.session.token?.title, "Card")
        XCTAssertEqual(harness.session.token?.data, "{\"id\":\"tok\"}")
        XCTAssertEqual(harness.page.closed, 1)
        XCTAssertEqual(harness.decision("https://pay.example/next"), [false])
    }

    func testVerificationEndsOnTheTelegramHost() throws {
        let harness = try PaymentPageHarness(verification: true, meUrlHost: "t.me")
        XCTAssertNil(harness.page.setup.script)
        XCTAssertNil(harness.page.setup.messageName)
        XCTAssertEqual(harness.decision("https://bank.example/3ds"), [true])
        XCTAssertFalse(harness.session.verified)
        XCTAssertEqual(harness.decision("https://telegram.me/bot"), [false])
        XCTAssertTrue(harness.session.verified)
        XCTAssertEqual(harness.changes, ["done"])
        XCTAssertEqual(harness.page.closed, 1)
        XCTAssertEqual(harness.decision("https://bank.example/3ds"), [false])

        let meHost = try PaymentPageHarness(verification: true, meUrlHost: "t.me")
        XCTAssertEqual(meHost.decision("https://t.me/bot"), [false])
        XCTAssertTrue(meHost.session.verified)
        XCTAssertEqual(meHost.changes, ["done"])
    }

    func testLockdownStopsUnconfirmedLinks() throws {
        let harness = try PaymentPageHarness(verification: false)
        LockdownMode.isEnabled = true
        LockdownMode.setRule(.ask, for: .webPayments)
        LockdownMode.setRule(.never, for: .links)
        XCTAssertEqual(harness.decision("https://pay.example/link", link: true), [false])
        XCTAssertEqual(harness.decision("https://pay.example/form"), [true])
        XCTAssertEqual(harness.changes, [])
    }

    func testNoPageWithoutAPlatformPage() {
        let session = PaymentWebSession("https://pay.example/form", analytics: Analytics.shared.unresolvedContext())
        XCTAssertNil(PaymentWebPage(session: session, verification: false, makePage: { Platform.headless().paymentPage($0) }, changed: { _ in }))
    }
}

private final class FakePaymentPage: PlatformPaymentPage {
    let setup: PlatformPaymentPageSetup
    let host: PlatformHost = PageHost()
    private(set) var loaded: [URL] = []
    private(set) var closed = 0

    init(_ setup: PlatformPaymentPageSetup) { self.setup = setup }
    func load(_ url: URL) { loaded.append(url) }
    func close() { closed += 1 }
}

private final class PageHost: PlatformHost {
    var frame = CGRect.zero, isHidden = false, alphaValue: CGFloat = 1
    var bounds: CGRect { frame }
    var exposedBounds: CGRect { frame }
    let isConcealed = false, isFlipped = true, hostWindow: PlatformWindow? = nil, parentHost: PlatformHost? = nil, subhosts: [PlatformHost] = []
    func isWithin(_ ancestor: PlatformHost) -> Bool { false }
    func point(_ point: CGPoint, toHost target: PlatformHost?) -> CGPoint { point }
    func point(_ point: CGPoint, fromHost source: PlatformHost?) -> CGPoint { point }
    func rect(_ rect: CGRect, toHost target: PlatformHost?) -> CGRect { rect }
    func rect(_ rect: CGRect, fromHost source: PlatformHost?) -> CGRect { rect }
    func attachSlot(_ slot: PlatformHost, below sibling: PlatformHost?) {}
    func removeFromSuperview() {}
    func deliver(_ event: PlatformInputEvent) {}
    func host(at point: CGPoint) -> PlatformHost? { nil }
    func observeLayout(_ changed: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func observeHostWindow(_ changed: @escaping (PlatformWindow?) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}

private final class PaymentPageHarness {
    let session: PaymentWebSession
    private(set) var page: FakePaymentPage!
    private(set) var changes: [Value] = []
    private var control: PaymentWebPage?

    init(verification: Bool, meUrlHost: String? = nil) throws {
        session = PaymentWebSession("https://pay.example/form", analytics: Analytics.shared.unresolvedContext(), verification: verification, meUrlHost: meUrlHost)
        control = PaymentWebPage(session: session, verification: verification, makePage: { [unowned self] setup in
            page = FakePaymentPage(setup)
            return page
        }, changed: { [unowned self] in changes.append($0) })
        try XCTUnwrap(control).readEvent = { try? JSONSerialization.jsonObject(with: $0) }
    }

    func decision(_ url: String, link: Bool = false) -> [Bool] {
        var answers: [Bool] = []
        page.setup.decide(PlatformPaymentNavigation(url: URL(string: url), isLinkActivation: link)) { answers.append($0) }
        return answers
    }

    func settle(_ seconds: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    func wait(_ ready: () -> Bool) {
        let end = Date(timeIntervalSinceNow: 5)
        while !ready(), Date() < end { settle(0.02) }
    }
}
