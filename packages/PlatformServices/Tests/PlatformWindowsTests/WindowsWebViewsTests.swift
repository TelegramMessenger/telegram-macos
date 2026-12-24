import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsWebViewsTests: XCTestCase {
    private final class FakePage: WindowsWebPage {
        let options: WindowsWebOptions
        weak var client: WindowsWebPageClient?
        var host: PlatformHost?
        var calls: [String] = [], answers: [String: String] = [:]

        init(_ options: WindowsWebOptions, _ client: WindowsWebPageClient) { (self.options, self.client) = (options, client) }

        func navigate(to url: String) { calls.append("navigate \(url)") }
        func reload() { calls.append("reload") }
        func stop() { calls.append("stop") }
        func setBackground(_ color: PlatformColor) { calls.append("background") }
        func close() { calls.append("close") }

        func call(_ method: String, _ parameters: String, completion: @escaping (String?) -> Void) {
            calls.append("\(method) \(parameters)")
            completion(answers[method])
        }

        func start(_ id: UInt64, _ url: String, _ kind: WindowsWebNavigation.Kind = .newDocument, isRedirect: Bool = false, hasBody: Bool = false) -> Bool {
            client?.allows(WindowsWebNavigation(id: id, url: url, kind: kind, isUserInitiated: kind == .newDocument, isRedirect: isRedirect, hasBody: hasBody)) ?? false
        }

        func send(_ event: WindowsWebEvent) { client?.receive(event) }

        func show(_ id: UInt64, _ url: String) {
            _ = start(id, url)
            send(.committed(id))
            send(.completed(id, status: nil))
        }
    }

    private final class FakeHost: WindowsWebHost {
        var pages: [FakePage] = [], refuses = false, clears = 0

        func open(_ options: WindowsWebOptions, client: WindowsWebPageClient) -> WindowsWebPage? {
            guard !refuses else { return nil }
            pages.append(FakePage(options, client))
            return pages.last
        }

        func clearCache() { clears += 1 }
    }

    private final class Browser {
        let host = FakeHost()
        var view: PlatformWebView!
        var log: [String] = [], loads: [PlatformWebLoad?] = [], messages: [PlatformWebMessage] = []
        var answer: (PlatformWebNavigationRequest) -> Bool? = { _ in true }
        var questions: [PlatformReply<Bool>] = []
        var confirms: [PlatformReply<Bool>] = [], captures: [(PlatformWebCapture, PlatformReply<PlatformWebCaptureAnswer>)] = []
        var page: FakePage { host.pages[0] }

        init(_ setup: PlatformWebViewSetup = PlatformWebViewSetup(messageName: "app"), refuses: Bool = false) {
            host.refuses = refuses
            view = WindowsWebViews(host: host).makeView(setup) { [unowned self] in receive($0) }
        }

        private func receive(_ event: PlatformWebEvent) {
            switch event {
            case let .decide(request, reply):
                log.append("decide \(request.url?.absoluteString ?? "none") \(request.target)\(request.isLink ? " link" : "")")
                if let answer = answer(request) { reply(answer) } else { questions.append(reply) }
            case .started: log.append("started")
            case let .redirected(load): log.append("redirected"); loads.append(load)
            case let .committed(load): log.append("committed"); loads.append(load)
            case .finished: log.append("finished")
            case let .failed(error, isCommitted): log.append("failed \(error)\(isCommitted ? " shown" : "")")
            case let .message(message): messages.append(message)
            case let .title(title): log.append("title \(title)")
            case let .address(url): log.append("address \(url.absoluteString)")
            case let .canGoBack(isPossible): log.append("back \(isPossible)")
            case let .newWindow(url): log.append("window \(url.absoluteString)")
            case .closed: log.append("closed")
            case let .alert(text, reply): log.append("alert \(text)"); reply(())
            case let .confirm(text, reply): log.append("confirm \(text)"); confirms.append(reply)
            case let .capture(kind, reply): captures.append((kind, reply))
            case .progress, .window, .resized, .chooseFiles: break
            }
        }

        func load(_ address: String) -> PlatformWebLoad? { view.load(PlatformWebRequest(URL(string: address)!)) }
        func take() -> [String] { defer { log = [] }; return log }
    }

    private let one = "https://a.test/one", two = "https://a.test/two", three = "https://b.test/three"

    private func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4)) }

    func testALoadFollowsTheOrderOfTheContractAndBringsItsOwnToken() {
        let browser = Browser()
        let load = browser.load(one)
        XCTAssertEqual(browser.take(), ["address \(one)"])
        XCTAssertEqual(browser.page.calls, ["navigate \(one)"])
        XCTAssertTrue(browser.page.start(1, one))
        XCTAssertEqual(browser.take(), ["decide \(one) mainFrame", "started"])
        browser.page.send(.committed(1))
        browser.page.send(.title("One"))
        browser.page.send(.completed(1, status: nil))
        XCTAssertEqual(browser.take(), ["committed", "title One", "finished"])
        XCTAssertTrue(browser.loads.last! === load)
    }

    func testTheRootSlashComesBeforeTheQueryAndFragment() throws {
        for (requested, actual) in [("https://a.test", "https://a.test/"), ("http://a.test?q=1", "http://a.test/?q=1"),
                                    ("https://a.test:8443#part", "https://a.test:8443/#part"),
                                    ("https://a.test?start=x%2Fy#section", "https://a.test/?start=x%2Fy#section"),
                                    ("site://a.test/page", "site://a.test/page/")] {
            let browser = Browser()
            let load = try XCTUnwrap(browser.load(requested))
            XCTAssertTrue(browser.page.start(1, actual))
            XCTAssertEqual(browser.take(), ["address \(requested)", "decide \(actual) mainFrame", "address \(actual)", "started"])
            XCTAssertEqual(browser.view.url?.absoluteString, actual)
            XCTAssertTrue(browser.page.start(1, three, isRedirect: true))
            browser.page.send(.committed(1))
            XCTAssertEqual(browser.take(), ["address \(three)", "decide \(three) mainFrame", "redirected", "committed"])
            XCTAssertEqual(browser.loads.count, 2)
            XCTAssertTrue(browser.loads.allSatisfy { $0 === load })
        }
    }

    func testAChangedAddressDoesNotTakeTheRequestedLoad() throws {
        for (requested, actual) in [(one, one + "/"), (one + "?q", one + "/?q"),
                                    ("https://a.test/?q=x", "https://a.test/?q=x/"), ("https://a.test/#x", "https://a.test/#x/"),
                                    ("https://a.test?x=%2F", "https://a.test/?x=/"), ("https://a.test?x", "https://b.test/?x"),
                                    ("https://a.test?x", "http://a.test/?x"), ("https://a.test:8443#x", "https://a.test:8444/#x")] {
            let browser = Browser()
            let load = try XCTUnwrap(browser.load(requested))
            browser.page.show(1, actual)
            XCTAssertTrue(browser.take().contains("decide \(actual) mainFrame link"))
            XCTAssertEqual(browser.loads.count, 1)
            let other = try XCTUnwrap(browser.loads.first ?? nil)
            XCTAssertFalse(other === load)
        }
    }

    func testARefusedRootAddressDoesNotCommit() {
        let browser = Browser()
        browser.page.show(1, one)
        _ = browser.take()
        browser.answer = { _ in false }
        _ = browser.load("https://a.test?q")
        XCTAssertFalse(browser.page.start(2, "https://a.test/?q"))
        browser.page.send(.committed(2))
        XCTAssertEqual(browser.take(), ["address https://a.test?q", "decide https://a.test/?q mainFrame", "address \(one)"])
        XCTAssertEqual(browser.view.url?.absoluteString, one)
    }

    func testAFragmentAtTheRootClearsOnlyItsOwnRequest() {
        let browser = Browser()
        browser.page.show(1, "https://a.test/")
        _ = browser.load("https://a.test#next")
        _ = browser.take()
        browser.page.send(.address("https://a.test/#other"))
        XCTAssertEqual(browser.take(), [])
        XCTAssertEqual(browser.view.url?.absoluteString, "https://a.test#next")
        browser.page.send(.address("https://a.test/#next"))
        browser.page.send(.address("https://a.test/#last"))
        XCTAssertEqual(browser.take(), ["address https://a.test/#next", "address https://a.test/#last"])
    }

    func testAnAnswerWithAnErrorStatusStillFinishes() {
        let browser = Browser()
        _ = browser.load(one)
        XCTAssertTrue(browser.page.start(1, one))
        browser.page.send(.committed(1))
        browser.page.send(.completed(1, status: 0))
        XCTAssertEqual(browser.take().suffix(2), ["committed", "finished"])
    }

    func testAClickedLinkIsAskedAboutWhileTheOldAddressStands() {
        let browser = Browser()
        browser.page.show(1, one)
        browser.page.send(.title("One"))
        _ = browser.take()
        var asked: URL?
        browser.answer = { _ in asked = browser.view.url; return true }
        XCTAssertTrue(browser.page.start(2, two))
        XCTAssertEqual(asked?.absoluteString, one)
        browser.page.send(.committed(2))
        XCTAssertEqual(browser.take(), ["decide \(two) mainFrame link", "address \(two)", "started", "title ", "committed"])
    }

    func testReloadAndHistoryAreNotLinks() {
        let browser = Browser()
        browser.page.show(1, one)
        _ = browser.take()
        XCTAssertTrue(browser.page.start(2, one, .reload))
        browser.page.send(.committed(2))
        browser.page.send(.completed(2, status: nil))
        XCTAssertEqual(browser.take(), ["decide \(one) mainFrame", "started", "committed", "finished"])
        XCTAssertTrue(browser.page.start(3, two, .history))
        XCTAssertEqual(browser.take(), ["address \(two)", "decide \(two) mainFrame", "started"])
    }

    func testARefusedFirstHopBringsTheOldAddressBack() {
        let browser = Browser()
        browser.page.show(1, one)
        _ = browser.take()
        browser.answer = { _ in false }
        _ = browser.load(two)
        XCTAssertFalse(browser.page.start(2, two))
        browser.page.send(.completed(2, status: 14))
        XCTAssertEqual(browser.take(), ["address \(two)", "decide \(two) mainFrame", "address \(one)"])
        XCTAssertEqual(browser.view.url?.absoluteString, one)
    }

    func testARedirectIsAskedAboutAndKeepsTheToken() {
        let browser = Browser()
        let load = browser.load(one)
        XCTAssertTrue(browser.page.start(1, one))
        _ = browser.take()
        XCTAssertTrue(browser.page.start(1, three, isRedirect: true))
        browser.page.send(.committed(1))
        XCTAssertEqual(browser.take(), ["address \(three)", "decide \(three) mainFrame", "redirected", "committed"])
        XCTAssertEqual(browser.loads.count, 2)
        XCTAssertTrue(browser.loads.allSatisfy { $0 === load })
    }

    func testARefusedRedirectIsInterruptedOnce() {
        let browser = Browser()
        browser.page.show(1, one)
        _ = browser.load(two)
        XCTAssertTrue(browser.page.start(2, two))
        _ = browser.take()
        browser.answer = { _ in false }
        XCTAssertFalse(browser.page.start(2, three, isRedirect: true))
        browser.page.send(.completed(2, status: 14))
        settle()
        XCTAssertEqual(browser.take(), ["address \(three)", "decide \(three) mainFrame", "address \(one)", "failed interrupted"])
    }

    func testALateYesStartsTheNavigationAgainWithoutASecondQuestion() {
        let browser = Browser()
        browser.answer = { _ in nil }
        let load = browser.load(one)
        XCTAssertFalse(browser.page.start(1, one))
        browser.page.send(.completed(1, status: 14))
        browser.questions[0](true)
        XCTAssertEqual(browser.page.calls, ["navigate \(one)", "navigate \(one)"])
        XCTAssertTrue(browser.page.start(2, one))
        browser.page.send(.committed(2))
        browser.page.send(.completed(2, status: nil))
        XCTAssertEqual(browser.take(), ["address \(one)", "decide \(one) mainFrame", "started", "committed", "finished"])
        XCTAssertTrue(browser.loads.last! === load)
    }

    func testAnApprovalCountsForItsAddressOnly() {
        let browser = Browser()
        browser.page.show(1, one)
        browser.answer = { _ in nil }
        XCTAssertFalse(browser.page.start(2, two))
        browser.questions[0](true)
        _ = browser.take()
        XCTAssertFalse(browser.page.start(3, three))
        XCTAssertEqual(browser.take(), ["decide \(three) mainFrame link"])
        XCTAssertFalse(browser.page.start(4, two))
        XCTAssertEqual(browser.questions.count, 3)
    }

    func testALateYesCantRepeatASentForm() {
        let browser = Browser()
        browser.page.show(1, one)
        browser.answer = { _ in nil }
        XCTAssertFalse(browser.page.start(2, two, hasBody: true))
        browser.questions[0](true)
        XCTAssertEqual(browser.page.calls, [])
        XCTAssertEqual(browser.view.url?.absoluteString, one)
    }

    func testADroppedOrOutdatedQuestionLoadsNothing() {
        let browser = Browser()
        browser.page.show(1, one)
        browser.answer = { _ in nil }
        XCTAssertFalse(browser.page.start(2, two))
        browser.questions.removeAll()
        XCTAssertFalse(browser.page.start(3, two))
        browser.view.stopLoading()
        browser.questions[0](true)
        XCTAssertEqual(browser.page.calls, ["stop"])
    }

    func testStoppingAnOpenRedirectQuestionCancelsTheLoad() {
        let browser = Browser()
        browser.page.show(1, one)
        _ = browser.load(two)
        XCTAssertTrue(browser.page.start(2, two))
        browser.answer = { _ in nil }
        XCTAssertFalse(browser.page.start(2, three, isRedirect: true))
        _ = browser.take()
        browser.view.stopLoading()
        browser.page.send(.completed(2, status: 14))
        XCTAssertEqual(browser.take(), ["address \(one)", "failed cancelled"])
    }

    func testStopBringsTheOldAddressBackAndCancels() {
        let browser = Browser()
        browser.page.show(1, one)
        _ = browser.load(two)
        XCTAssertTrue(browser.page.start(2, two))
        _ = browser.take()
        browser.view.stopLoading()
        browser.page.send(.completed(2, status: 9))
        XCTAssertEqual(browser.take(), ["address \(one)", "failed cancelled"])
    }

    func testStoppingAShownPageKeepsItsAddress() {
        let browser = Browser()
        _ = browser.load(one)
        XCTAssertTrue(browser.page.start(1, one))
        browser.page.send(.committed(1))
        _ = browser.take()
        browser.view.stopLoading()
        browser.page.send(.completed(1, status: 9))
        XCTAssertEqual(browser.take(), ["failed cancelled shown"])
        XCTAssertEqual(browser.view.url?.absoluteString, one)
    }

    func testASecondLoadCancelsTheFirst() {
        let browser = Browser()
        _ = browser.load(one)
        XCTAssertTrue(browser.page.start(1, one))
        _ = browser.take()
        let second = browser.load(two)
        browser.page.send(.completed(1, status: 9))
        XCTAssertTrue(browser.page.start(2, two))
        browser.page.send(.committed(2))
        settle()
        XCTAssertEqual(browser.take(), ["address \(two)", "failed cancelled", "decide \(two) mainFrame", "started", "committed"])
        XCTAssertTrue(browser.loads.last! === second)
    }

    func testADownloadIsInterruptedAndALostConnectionIsNot() {
        let browser = Browser()
        browser.page.show(1, one)
        XCTAssertTrue(browser.page.start(2, two))
        _ = browser.take()
        browser.page.send(.completed(2, status: 9))
        browser.page.send(.download(nil))
        settle()
        XCTAssertEqual(browser.take(), ["address \(one)", "failed interrupted"])
        XCTAssertTrue(browser.page.start(3, two))
        _ = browser.take()
        browser.page.send(.completed(3, status: 9))
        settle()
        XCTAssertEqual(browser.take(), ["address \(one)", "failed other"])
    }

    func testAnUnknownHostIsReportedAsSuch() {
        let browser = Browser()
        _ = browser.load(one)
        XCTAssertTrue(browser.page.start(1, one))
        browser.page.send(.completed(1, status: 13))
        XCTAssertEqual(browser.take().last, "failed hostNotFound")
    }

    func testAPageMayChangeItsOwnAddress() {
        let browser = Browser()
        browser.page.show(1, one)
        _ = browser.take()
        browser.page.send(.address("\(one)#part"))
        XCTAssertEqual(browser.take(), ["address \(one)#part"])
        _ = browser.load("\(one)#next")
        browser.page.send(.address("\(one)#next"))
        browser.page.send(.address("\(one)#last"))
        XCTAssertEqual(browser.take(), ["address \(one)#next", "address \(one)#last"])
    }

    func testAMessageNamesTheOriginOnlyWhenEngineAndPageAgree() {
        let browser = Browser()
        let text = #"{"origin": "https://a.test", "fields": {"event": "ready", "count": 3}}"#
        browser.page.send(.message(text, source: one, isMainFrame: true))
        browser.page.send(.message(text, source: three, isMainFrame: true))
        browser.page.send(.message(#"{"origin": "null", "fields": {}}"#, source: one, isMainFrame: true))
        browser.page.send(.message(text, source: one, isMainFrame: false))
        browser.page.send(.message("[1]", source: one, isMainFrame: true))
        let origin = PlatformWebOrigin(scheme: "https", host: "a.test", port: nil)
        XCTAssertEqual(browser.messages.map(\.origin), [origin, nil, nil, nil, nil])
        XCTAssertEqual(browser.messages.map(\.isMainFrame), [true, true, true, false, true])
        XCTAssertEqual(browser.messages.map(\.fields), [["event": "ready"], ["event": "ready"], [:], ["event": "ready"], [:]])
    }

    func testFramesAndNewWindowsNeedAnAnswerAtOnce() {
        let browser = Browser()
        browser.answer = { $0.url?.host == "a.test" }
        XCTAssertTrue(browser.page.client!.allowsFrame(WindowsWebNavigation(id: 1, url: "about:blank")))
        XCTAssertEqual(browser.take(), [])
        XCTAssertTrue(browser.page.client!.allowsFrame(WindowsWebNavigation(id: 2, url: one)))
        XCTAssertFalse(browser.page.client!.allowsFrame(WindowsWebNavigation(id: 3, url: three)))
        browser.page.send(.newWindow(two, isUserInitiated: true))
        browser.page.send(.newWindow(three, isUserInitiated: false))
        XCTAssertEqual(browser.take(), ["decide \(one) subframe", "decide \(three) subframe", "decide \(two) newWindow link", "window \(two)", "decide \(three) newWindow"])
        browser.answer = { _ in nil }
        XCTAssertFalse(browser.page.client!.allowsFrame(WindowsWebNavigation(id: 4, url: one)))
        browser.questions[0](true)
    }

    func testDialogsAndPermissions() {
        let browser = Browser()
        var answers: [Bool] = [], permissions: [PlatformWebCaptureAnswer] = []
        for kind in [WindowsWebDialog.alert, .confirm, .prompt, .leave] { browser.page.send(.dialog(kind, "Hi") { answers.append($0) }) }
        XCTAssertEqual(answers, [true, false, true])
        browser.confirms.removeAll()
        XCTAssertEqual(answers, [true, false, true, false])
        for kind in [WindowsWebPermission.camera, .microphone, .other] { browser.page.send(.permission(kind) { permissions.append($0) }) }
        XCTAssertEqual(permissions, [.deny])
        XCTAssertEqual(browser.captures.map(\.0), [.camera, .microphone])
        browser.captures[0].1(.allow)
        browser.captures.removeAll()
        XCTAssertEqual(permissions, [.deny, .allow, .ask])
    }

    func testScriptsAnswerWithValuesAndErrors() throws {
        let browser = Browser()
        var results: [Result<Any?, PlatformWebScriptError>] = []
        browser.page.answers["Runtime.evaluate"] = #"{"result": {"type": "number", "value": 5}}"#
        browser.view.call("return a + b", arguments: ["b": 2, "a": "x\"</script>"], isolated: false) { results.append($0) }
        XCTAssertEqual(try results[0].get() as? Int, 5)
        browser.page.answers["Runtime.evaluate"] = #"{"result": {}, "exceptionDetails": {"text": "Uncaught", "exception": {"description": "Error: no\n    at <anonymous>:1:1"}}}"#
        browser.view.call("throw 1", arguments: [:], isolated: false) { results.append($0) }
        browser.view.call("return 1", arguments: ["date": Date()], isolated: false) { results.append($0) }
        browser.view.call("return 1", arguments: [:], isolated: true) { results.append($0) }
        let errors = results.dropFirst().map { result -> String in if case let .failure(error) = result { return error.message } else { return "" } }
        XCTAssertEqual(errors, ["Error: no", "The arguments can't be sent to the page.", "The page has no separate world."])
    }

    func testAnIsolatedCallRunsInItsOwnWorld() {
        let browser = Browser()
        browser.page.answers = ["Page.getFrameTree": #"{"frameTree": {"frame": {"id": "F"}}}"#, "Page.createIsolatedWorld": #"{"executionContextId": 7}"#,
                                "Runtime.evaluate": #"{"result": {"value": true}}"#]
        var isFound = false
        browser.view.find("text", backwards: false) { isFound = $0 }
        XCTAssertTrue(isFound)
        XCTAssertEqual(browser.page.calls.count, 3)
        XCTAssertTrue(browser.page.calls[2].contains(#""contextId":7"#))
    }

    func testHistoryItemsKeepTheirIdentity() {
        let browser = Browser()
        browser.page.answers["Page.getNavigationHistory"] = #"{"currentIndex": 1, "entries": [{"id": 4}, {"id": 5}, {"id": 9}]}"#
        browser.page.send(.history(canGoBack: true))
        let first = browser.view.history
        XCTAssertEqual([first.back.count, first.forward.count], [1, 1])
        browser.page.send(.history(canGoBack: true))
        XCTAssertTrue(browser.view.history.back[0] === first.back[0])
        XCTAssertEqual(browser.take(), ["back true"])
        browser.view.goForward()
        XCTAssertEqual(browser.page.calls.last, #"Page.navigateToHistoryEntry {"entryId":9}"#)
        browser.page.answers["Page.getNavigationHistory"] = #"{"currentIndex": 0, "entries": [{"id": 4}]}"#
        browser.page.send(.history(canGoBack: false))
        browser.view.go(to: first.forward[0])
        XCTAssertEqual(browser.page.calls.last, "Page.getNavigationHistory {}")
    }

    func testAnOwnSchemeIsServedByItsLoader() {
        let setup = PlatformWebViewSetup(messageName: "app")
        var replies: [PlatformReply<Result<PlatformWebResponse, Error>>] = []
        setup.loaders = ["Site": { url, reply in replies.append(reply); return nil }]
        let browser = Browser(setup)
        XCTAssertEqual(browser.page.options.schemes, ["site"])
        var statuses: [Int?] = []
        browser.page.send(.resource("site://a/b") { statuses.append($0?.status) })
        browser.page.send(.resource("site://a/c") { statuses.append($0?.status) })
        browser.page.send(.resource("https://a.test") { statuses.append($0?.status) })
        replies[0](.success(PlatformWebResponse(status: 201, headers: [:], body: Data())))
        replies.removeAll()
        XCTAssertEqual(statuses, [nil, 201, nil])
    }

    func testTheStoreAndTheScriptsReachTheEngine() {
        let id = UUID(), setup = PlatformWebViewSetup(messageName: "a\"b", store: .profile(id))
        setup.scripts = [PlatformWebScript("one()"), PlatformWebScript("two()", at: .documentEnd, mainFrameOnly: true)]
        let options = Browser(setup).page.options
        XCTAssertEqual(options.profile, id.uuidString.lowercased())
        XCTAssertFalse(options.isPrivate)
        XCTAssertEqual(options.scripts.count, 3)
        XCTAssertTrue(options.scripts[0].contains(#"["a\"b"]"#))
        XCTAssertTrue(options.scripts[0].contains("delete window.chrome.webview"))
        XCTAssertEqual(options.scripts[1], "one()")
        XCTAssertTrue(options.scripts[2].hasPrefix("if (window === window.top)") && options.scripts[2].contains("DOMContentLoaded"))
        let secret = Browser(PlatformWebViewSetup(messageName: "a", store: .ephemeral)).page.options
        XCTAssertTrue(secret.isPrivate && secret.profile == nil)
    }

    func testLockdownAndAMissingEngineLoadNothing() {
        let setup = PlatformWebViewSetup(messageName: "app")
        setup.enableLockdown(ephemeral: false)
        for browser in [Browser(setup), Browser(refuses: true)] {
            XCTAssertNotNil(browser.load(one))
            XCTAssertEqual(browser.take(), [])
            settle()
            XCTAssertEqual(browser.take(), ["failed other"])
            XCTAssertTrue(browser.host.pages.isEmpty)
            XCTAssertFalse(browser.view.canFind)
        }
    }

    func testAScriptAddressIsNeverLoaded() {
        let browser = Browser()
        _ = browser.load("javascript:alert(1)")
        settle()
        XCTAssertEqual(browser.take(), ["failed other"])
        XCTAssertEqual(browser.page.calls, [])
    }

    func testACrashEndsTheLoad() {
        let browser = Browser()
        _ = browser.load(one)
        XCTAssertTrue(browser.page.start(1, one))
        browser.page.send(.crashed)
        browser.page.send(.completed(1, status: 9))
        settle()
        XCTAssertEqual(browser.take().suffix(1), ["failed other"])
    }

    func testACrashTellsWhetherAPageWasShown() {
        let browser = Browser()
        _ = browser.load(one)
        browser.page.send(.crashed)
        XCTAssertEqual(browser.take(), ["address \(one)", "failed other"])
        XCTAssertNil(browser.view.url)
        browser.page.show(1, one)
        browser.answer = { _ in nil }
        XCTAssertFalse(browser.page.start(2, two))
        _ = browser.take()
        browser.page.send(.crashed)
        browser.questions[0](true)
        XCTAssertEqual(browser.take(), ["failed other"])
        XCTAssertEqual(browser.page.calls, ["navigate \(one)"])
        browser.answer = { _ in true }
        browser.page.show(3, two)
        _ = browser.take()
        browser.page.send(.crashed)
        XCTAssertEqual(browser.take(), ["failed other shown"])
    }

    func testAClosedViewSendsNothingAndRefusesEverything() {
        let browser = Browser()
        browser.page.show(1, one)
        browser.answer = { _ in nil }
        XCTAssertFalse(browser.page.start(2, two))
        _ = browser.take()
        browser.view.close()
        browser.questions[0](true)
        XCTAssertFalse(browser.page.start(3, one))
        XCTAssertFalse(browser.page.client!.allowsFrame(WindowsWebNavigation(id: 4, url: "about:blank")))
        var answers: [Bool] = [], permission: PlatformWebCaptureAnswer?
        browser.page.send(.dialog(.confirm, "") { answers.append($0) })
        browser.page.send(.permission(.camera) { permission = $0 })
        browser.view.reload()
        browser.view.close()
        XCTAssertNil(browser.view.load(PlatformWebRequest(URL(string: one)!)))
        XCTAssertEqual(answers, [false])
        XCTAssertEqual(permission, .deny)
        XCTAssertNil(browser.view.url)
        XCTAssertEqual(browser.page.calls, ["close"])
        XCTAssertEqual(browser.take(), [])
    }

    func testClosingInTheMiddleOfAQuestionIsSafe() {
        let browser = Browser()
        browser.answer = { _ in browser.view.close(); return true }
        _ = browser.load(one)
        XCTAssertFalse(browser.page.start(1, one))
        XCTAssertEqual(browser.take(), ["address \(one)", "decide \(one) mainFrame"])
    }

    func testTheCacheIsClearedByTheHost() {
        let host = FakeHost(), views = WindowsWebViews(host: host)
        views.clearCache()
        XCTAssertEqual(host.clears, 1)
        XCTAssertTrue(views.canLoad(scheme: "HTTPS"))
        XCTAssertFalse(views.canLoad(scheme: "tonsite"))
    }
}
