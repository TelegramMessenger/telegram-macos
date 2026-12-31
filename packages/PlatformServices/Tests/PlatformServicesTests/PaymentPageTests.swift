import Foundation
import PlatformServices
import XCTest

final class PaymentPageTests: XCTestCase {
    private let browser = HeadlessWebViews()
    private let form = URL(string: "https://pay.test/form")!

    override func setUp() { browser.host = HeadlessHost() }

    private func open(_ setup: PlatformPaymentPageSetup) -> PlatformPaymentPage? {
        Platform.headless(webViews: browser).paymentPage(setup)
    }

    func testThePageAsksAboutEveryNavigation() throws {
        var setup = PlatformPaymentPageSetup(), asked: [String] = []
        setup.isInspectable = true
        setup.decide = { navigation, answer in
            asked.append("\(navigation.url?.absoluteString ?? "none")\(navigation.isLink ? " link" : "")")
            answer(navigation.url?.host == "pay.test")
        }
        let page = try XCTUnwrap(open(setup)), web = try XCTUnwrap(browser.views.first)
        XCTAssertTrue(page.host === web.host)
        XCTAssertTrue(web.setup.isInspectable)
        XCTAssertEqual(web.setup.store, .shared)
        page.load(form)
        XCTAssertEqual(web.actions, [.load(PlatformWebRequest(form))])
        web.serve()
        web.serve(URL(string: "https://bank.test/"), isLink: true)
        XCTAssertEqual(web.url, form)
        XCTAssertEqual(asked, [form.absoluteString, "https://bank.test/ link"])
    }

    func testALateAnswerOpensTheAddress() throws {
        var setup = PlatformPaymentPageSetup(), answers: [(Bool) -> Void] = []
        setup.decide = { answers.append($1) }
        let page = try XCTUnwrap(open(setup)), web = try XCTUnwrap(browser.views.first)
        let answer = web.ask(false) { .decide(PlatformWebNavigationRequest(url: form, isLink: false, isFromMainFrame: true, target: .mainFrame), $0) }
        XCTAssertNil(answer.value)
        answers.first?(true)
        XCTAssertEqual(answer.value, true)
        XCTAssertEqual(answers.count, 1)
        page.close()
    }

    func testMessagesArriveOnlyWhenTheyWereAskedFor() throws {
        for name in ["performAction", nil] {
            var setup = PlatformPaymentPageSetup(), received: [([String: String]?, Bool)] = []
            (setup.messageName, setup.script) = (name, "window.probe = 1;")
            setup.received = { received.append(($0 as? [String: String], $1)) }
            let page = try XCTUnwrap(open(setup)), web = try XCTUnwrap(browser.views.last)
            XCTAssertEqual(web.setup.scripts.map(\.source), ["window.probe = 1;"])
            XCTAssertEqual(web.setup.messageName, name ?? "")
            for isMainFrame in [true, false] {
                web.send(.message(PlatformWebMessage(body: ["eventName": "payment_form_submit"], isMainFrame: isMainFrame, origin: nil)))
            }
            XCTAssertEqual(received.map(\.0), name == nil ? [] : [["eventName": "payment_form_submit"], ["eventName": "payment_form_submit"]])
            XCTAssertEqual(received.map(\.1), name == nil ? [] : [true, false])
            page.close()
        }
    }

    func testNothingOpensWithoutAPlaceToShowItOrInLockdown() {
        var setup = PlatformPaymentPageSetup()
        setup.configure = { $0.enableLockdown(ephemeral: true) }
        browser.opensLockedDownPages = false
        XCTAssertNil(open(setup))
        browser.host = nil
        XCTAssertNil(open(PlatformPaymentPageSetup()))
        XCTAssertEqual(browser.views.map(\.actions), [[.close], [.close]])
        XCTAssertNil(Platform.headless().paymentPage(PlatformPaymentPageSetup()))
    }

    func testAClosedOrDroppedPageAsksNothingMore() throws {
        var setup = PlatformPaymentPageSetup(), asked = 0
        setup.decide = { asked += 1; $1(true) }
        var page = open(setup)
        let first = try XCTUnwrap(browser.views.first)
        page?.close()
        first.serve(form)
        page = open(setup)
        page = nil
        XCTAssertEqual(browser.views.map(\.actions), [[.close], [.close]])
        browser.views[1].serve(form)
        XCTAssertEqual(asked, 0)
    }
}
