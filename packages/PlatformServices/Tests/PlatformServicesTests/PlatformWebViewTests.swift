import Foundation
@testable import PlatformServices
import XCTest

final class PlatformWebViewTests: XCTestCase {
    func testAReplyCountsOnceAndFallsBackWhenItIsDropped() {
        var answers: [Int] = []
        var reply: PlatformReply<Int>? = PlatformReply(fallback: 0) { answers.append($0) }
        reply?(1)
        reply?(2)
        reply = nil
        XCTAssertEqual(answers, [1])
        reply = PlatformReply(fallback: 3) { answers.append($0) }
        reply = nil
        XCTAssertEqual(answers, [1, 3])
    }

    func testAReplyMayComeFromAnyThreadAndArrivesOnceOnTheMainThread() {
        let count = 20_000, sent = expectation(description: "every reply was answered twice at once")
        var answers = 0, strays = 0
        DispatchQueue.global().async {
            for _ in 0 ..< count {
                let reply = PlatformReply(fallback: 0) { answer in
                    answers += 1
                    if !Thread.isMainThread || answer == 0 { strays += 1 }
                }
                DispatchQueue.concurrentPerform(iterations: 2) { reply($0 + 1) }
            }
            DispatchQueue.main.async { sent.fulfill() }
        }
        wait(for: [sent], timeout: 60)
        XCTAssertEqual(answers, count)
        XCTAssertEqual(strays, 0)
    }

    func testOnlyTheTextFieldsOfARecordAreAMessage() {
        let record: [String: Any] = ["eventName": "text", "eventData": "{}", "number": 1, "flag": true, "list": ["a"], "nested": ["eventName": "inner"], "nothing": NSNull()]
        let table: [(body: Any?, fields: [String: String])] = [
            (record, ["eventName": "text", "eventData": "{}"]), (["eventName": 7, "eventData": ["a"]] as [String: Any], [:]), ([String: Any](), [:]),
            (nil, [:]), (NSNull(), [:]), (7, [:]), (1.5, [:]), (true, [:]), ("eventName", [:]), (Date(), [:]), (["eventName"], [:]), ([["eventName": "text"]], [:]), ([1: "eventName"], [:]),
        ]
        for (body, fields) in table {
            let message = PlatformWebMessage(body: body, isMainFrame: false, origin: nil)
            XCTAssertEqual(message.fields, fields, "\(body ?? "nil")")
            XCTAssertFalse(message.isMainFrame)
            XCTAssertNil(message.origin)
        }
    }

    func testAnOriginNeedsASchemeAndAHost() {
        XCTAssertNil(PlatformWebOrigin(scheme: "", host: "", port: 0))
        XCTAssertNil(PlatformWebOrigin(scheme: "file", host: "", port: nil))
        XCTAssertNil(PlatformWebOrigin(scheme: "https", host: "example.com", port: 0)?.port)
        XCTAssertEqual(PlatformWebOrigin(scheme: "https", host: "example.com", port: 8443)?.port, 8443)
        let upper = PlatformWebOrigin(scheme: "HTTPS", host: "Example.COM", port: 8443)
        XCTAssertEqual(upper, PlatformWebOrigin(scheme: "https", host: "example.com", port: 8443))
        XCTAssertEqual(upper?.scheme, "https")
        XCTAssertEqual(upper?.host, "example.com")
        XCTAssertEqual(DesktopWebView.origin("HTTPS://A.TEST/page"), PlatformWebOrigin(scheme: "https", host: "a.test", port: nil))
    }

    func testLockdownCanOnlyMakeTheStoreOfASetupPrivate() {
        for store in [PlatformWebStore.shared, .profile(UUID()), .ephemeral] {
            let setup = PlatformWebViewSetup(messageName: "test", store: store), configuration: PlatformWebViewConfiguration = setup
            XCTAssertFalse(setup.isLockedDown)
            configuration.enableLockdown(ephemeral: false)
            XCTAssertTrue(setup.isLockedDown)
            XCTAssertEqual(setup.store, store)
            configuration.enableLockdown(ephemeral: true)
            configuration.enableLockdown(ephemeral: false)
            XCTAssertEqual(setup.store, .ephemeral)
        }
    }

    func testAClosedHeadlessViewTakesNothingMore() throws {
        let views = HeadlessWebViews(), request = PlatformWebRequest(URL(string: "https://example.com")!)
        var messages = 0, taken = false
        let view = views.makeView(PlatformWebViewSetup(messageName: "test")) { event in
            if case .message = event { messages += 1 }
            if case let .decide(_, reply) = event, taken { reply(true) }
        }
        let headless = try XCTUnwrap(views.views.first), message = PlatformWebEvent.message(PlatformWebMessage(body: nil, isMainFrame: true, origin: nil))
        let navigation = PlatformWebNavigationRequest(url: request.url, isLink: false, isFromMainFrame: true, target: .mainFrame)
        view.load(request)
        XCTAssertTrue(headless.send(message))
        XCTAssertEqual(headless.ask(false) { .decide(navigation, $0) }.value, false)
        taken = true
        XCTAssertEqual(headless.ask(false) { .decide(navigation, $0) }.value, true)
        view.close()
        view.close()
        view.load(request)
        view.reload()
        XCTAssertFalse(headless.send(message))
        XCTAssertEqual(headless.ask(false) { .decide(navigation, $0) }.value, false)
        XCTAssertEqual(messages, 1)
        XCTAssertEqual(headless.actions, [.load(request), .close])
    }

    func testAServedLoadFollowsTheOrderOfARealEngine() throws {
        var log: [String] = [], refused: Set<String> = []
        let views = HeadlessWebViews(), page = views.makeView(PlatformWebViewSetup(messageName: "test")) { event in
            switch event {
            case let .decide(request, reply): log.append("decide \(request.url?.path ?? "")"); reply(!refused.contains(request.url?.path ?? ""))
            case .started: log.append("started")
            case .redirected: log.append("redirected")
            case .committed: log.append("committed")
            case .finished: log.append("finished")
            case let .failed(error, isCommitted): log.append("failed \(error) \(isCommitted)")
            case let .address(url): log.append("address \(url.path)")
            default: break
            }
        }
        func url(_ path: String) -> URL { URL(string: "https://example.com\(path)")! }
        func take() -> [String] { defer { log = [] }; return log }
        let view = try XCTUnwrap(views.views.first)
        page.load(PlatformWebRequest(url("/a")))
        XCTAssertEqual(page.url, url("/a"))
        view.serve(redirects: [url("/b")])
        XCTAssertEqual(take(), ["address /a", "decide /a", "started", "address /b", "decide /b", "redirected", "committed", "finished"])
        refused = ["/c", "/e"]
        page.load(PlatformWebRequest(url("/c")))
        view.serve()
        XCTAssertEqual(take(), ["address /c", "decide /c", "address /b"])
        page.load(PlatformWebRequest(url("/d")))
        view.serve(redirects: [url("/e")])
        XCTAssertEqual(take(), ["address /d", "decide /d", "started", "address /e", "decide /e", "address /b", "failed interrupted false"])
        view.serve(url("/f"), isLink: true, error: .other)
        XCTAssertEqual(take(), ["decide /f", "address /f", "started", "address /b", "failed other false"])
        view.serve(url("/f"), error: .other, isCommitted: true)
        XCTAssertEqual(take(), ["decide /f", "address /f", "started", "committed", "failed other true"])
    }

    func testOnlyTheLoadItselfBringsItsTokenBack() throws {
        var committed: [PlatformWebLoad?] = []
        let views = HeadlessWebViews(), page = views.makeView(PlatformWebViewSetup(messageName: "test")) { event in
            if case let .decide(_, reply) = event { reply(true) }
            if case let .committed(load) = event { committed.append(load) }
        }
        let view = try XCTUnwrap(views.views.first), url = try XCTUnwrap(URL(string: "https://example.com")), load = page.load(PlatformWebRequest(url))
        view.serve()
        page.reload()
        view.serve()
        XCTAssertTrue(committed.count == 2 && committed[0] === load && committed[1] !== load)
    }

    func testAPlatformWithoutAnEngineOffersNoWebViews() {
        XCTAssertNil(Platform.headless().webViews)
        XCTAssertNil(HeadlessPlatform().webViews)
        let views = HeadlessWebViews()
        XCTAssertTrue(Platform.headless(webViews: views).webViews === views)
    }
}
