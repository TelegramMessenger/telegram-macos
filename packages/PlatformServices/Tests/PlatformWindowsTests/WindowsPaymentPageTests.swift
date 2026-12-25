import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsPaymentPageTests: XCTestCase {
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

    private final class Page: WindowsWebPage {
        let options: WindowsWebOptions, host: PlatformHost?
        weak var client: WindowsWebPageClient?
        var calls: [String] = []

        init(_ options: WindowsWebOptions, _ client: WindowsWebPageClient, _ host: PlatformHost?) { (self.options, self.client, self.host) = (options, client, host) }

        func navigate(to url: String) { calls.append("navigate \(url)") }
        func reload() {}
        func stop() {}
        func call(_ method: String, _ parameters: String, completion: @escaping (String?) -> Void) { completion(nil) }
        func setBackground(_ color: PlatformColor) {}
        func close() { calls.append("close") }

        func start(_ url: String, isUserInitiated: Bool = false) -> Bool {
            client?.allows(WindowsWebNavigation(id: 1, url: url, isUserInitiated: isUserInitiated)) ?? false
        }
    }

    private final class Browser: WindowsWebHost {
        var pages: [Page] = [], host: PlatformHost? = PageHost()

        func open(_ options: WindowsWebOptions, client: WindowsWebPageClient) -> WindowsWebPage? {
            pages.append(Page(options, client, host))
            return pages.last
        }

        func clearCache() {}
    }

    private let browser = Browser()
    private let form = "https://pay.test/form"

    private func open(_ setup: PlatformPaymentPageSetup) -> PlatformPaymentPage? {
        Platform.headless(webViews: WindowsWebViews(host: browser)).paymentPage(setup)
    }

    func testThePageAsksAboutEveryNavigation() throws {
        var setup = PlatformPaymentPageSetup(), asked: [String] = []
        setup.isInspectable = true
        setup.decide = { navigation, answer in
            asked.append("\(navigation.url?.absoluteString ?? "none")\(navigation.isLinkActivation ? " link" : "")")
            answer(navigation.url?.host == "pay.test")
        }
        let page = try XCTUnwrap(open(setup)), web = try XCTUnwrap(browser.pages.first)
        XCTAssertTrue(page.host === web.host)
        XCTAssertTrue(web.options.isInspectable)
        XCTAssertFalse(web.options.isPrivate)
        page.load(try XCTUnwrap(URL(string: form)))
        XCTAssertEqual(web.calls, ["navigate \(form)"])
        XCTAssertTrue(web.start(form))
        XCTAssertFalse(web.start("https://bank.test/", isUserInitiated: true))
        XCTAssertEqual(asked, [form, "https://bank.test/ link"])
    }

    func testALateAnswerOpensTheAddress() throws {
        var setup = PlatformPaymentPageSetup(), answers: [(Bool) -> Void] = []
        setup.decide = { answers.append($1) }
        let page = try XCTUnwrap(open(setup)), web = try XCTUnwrap(browser.pages.first)
        page.load(try XCTUnwrap(URL(string: form)))
        XCTAssertFalse(web.start(form))
        answers.first?(true)
        XCTAssertEqual(web.calls, ["navigate \(form)", "navigate \(form)"])
        XCTAssertTrue(web.start(form))
        XCTAssertEqual(answers.count, 1)
    }

    func testMessagesArriveOnlyWhenTheyWereAskedFor() throws {
        for name in ["performAction", nil] {
            var setup = PlatformPaymentPageSetup(), received: [([String: String]?, Bool)] = []
            (setup.messageName, setup.script) = (name, "window.probe = 1;")
            setup.received = { received.append(($0 as? [String: String], $1)) }
            let page = try XCTUnwrap(open(setup)), web = try XCTUnwrap(browser.pages.last)
            XCTAssertEqual(web.options.scripts.count, 2)
            XCTAssertEqual(web.options.scripts.last, "window.probe = 1;")
            XCTAssertEqual(web.options.scripts.first?.contains("\"performAction\""), name != nil)
            for isMainFrame in [true, false] {
                web.client?.receive(.message(#"{"origin":"https://pay.test","fields":{"eventName":"payment_form_submit"}}"#, source: form, isMainFrame: isMainFrame))
            }
            XCTAssertEqual(received.map(\.0), name == nil ? [] : [["eventName": "payment_form_submit"], ["eventName": "payment_form_submit"]])
            XCTAssertEqual(received.map(\.1), name == nil ? [] : [true, false])
            page.close()
        }
    }

    func testNothingOpensWithoutAPlaceToShowItOrInLockdown() {
        browser.host = nil
        XCTAssertNil(open(PlatformPaymentPageSetup()))
        XCTAssertEqual(browser.pages.map(\.calls), [["close"]])
        browser.host = PageHost()
        var setup = PlatformPaymentPageSetup()
        setup.configure = { $0.enableLockdown(ephemeral: true) }
        XCTAssertNil(open(setup))
        XCTAssertEqual(browser.pages.count, 1)
        XCTAssertNil(Platform.headless().paymentPage(PlatformPaymentPageSetup()))
    }

    func testAClosedOrDroppedPageAsksNothingMore() throws {
        var setup = PlatformPaymentPageSetup(), asked = 0
        setup.decide = { asked += 1; $1(true) }
        var page = open(setup)
        let first = try XCTUnwrap(browser.pages.first)
        page?.close()
        XCTAssertFalse(first.start(form))
        page = open(setup)
        page = nil
        XCTAssertEqual(browser.pages.map(\.calls), [["close"], ["close"]])
        XCTAssertFalse(browser.pages[1].start(form))
        XCTAssertEqual(asked, 0)
    }
}
