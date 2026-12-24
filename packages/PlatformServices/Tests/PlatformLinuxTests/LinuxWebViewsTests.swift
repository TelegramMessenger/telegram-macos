import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxWebViewsTests: XCTestCase {
    private final class Item: PlatformWebHistoryItem {}

    private final class FakePage: LinuxWebPage {
        let setup: PlatformWebViewSetup
        weak var client: LinuxWebPageClient?
        var host: PlatformHost?
        var history: (back: [PlatformWebHistoryItem], forward: [PlatformWebHistoryItem]) = ([], [])
        var calls: [String] = [], answer: Result<Any?, PlatformWebScriptError> = .success(nil)

        init(_ setup: PlatformWebViewSetup, _ client: LinuxWebPageClient) { (self.setup, self.client) = (setup, client) }

        func load(_ url: URL, prefersCache: Bool) {
            calls.append("load \(url.absoluteString)\(prefersCache ? " cached" : "")")
            send(.address(url.absoluteString))
        }

        func reload() { calls.append("reload") }
        func stop() { calls.append("stop") }
        func go(to item: PlatformWebHistoryItem) { calls.append("go") }
        func setBackground(_ color: PlatformColor) { calls.append("background") }
        func close() { calls.append("close") }
        func run(_ script: String, completion: @escaping (Any?) -> Void) { calls.append("run \(script)"); completion((try? answer.get()) ?? nil) }
        func find(_ text: String, backwards: Bool, completion: @escaping (Bool) -> Void) { calls.append("find \(text) \(backwards)"); completion(true) }

        func call(_ function: String, arguments: [String: Any], isolated: Bool, completion: @escaping (Result<Any?, PlatformWebScriptError>) -> Void) {
            calls.append("call \(function) \(arguments.keys.sorted()) \(isolated)")
            completion(answer)
        }

        func send(_ event: LinuxWebEvent) { client?.receive(event) }

        func reach(_ stage: LinuxWebStage, _ url: String) {
            send(.address(url))
            send(.load(stage))
        }

        func ask(_ url: String, isLink: Bool = false, isNewWindow: Bool = false) -> Answer {
            let answer = Answer()
            send(.navigation(LinuxWebNavigation(url: url, isLink: isLink, isNewWindow: isNewWindow)) { answer.values.append($0) })
            return answer
        }

        func show(_ url: String) {
            send(.address(url))
            _ = ask(url)
            reach(.started, url)
            reach(.committed, url)
            reach(.finished, url)
        }
    }

    private final class Answer { var values: [Bool] = [] }

    private final class FakeHost: LinuxWebHost {
        var pages: [FakePage] = [], refuses = false, clears = 0

        func open(_ setup: PlatformWebViewSetup, client: LinuxWebPageClient) -> LinuxWebPage? {
            guard !refuses else { return nil }
            pages.append(FakePage(setup, client))
            return pages.last
        }

        func clearCache() { clears += 1 }
    }

    private final class Browser {
        let host = FakeHost()
        var view: PlatformWebView!
        var log: [String] = [], loads: [PlatformWebLoad?] = [], messages: [PlatformWebMessage] = []
        var answer: (PlatformWebNavigationRequest) -> Bool? = { _ in true }
        var questions: [PlatformReply<Bool>] = [], confirms: [PlatformReply<Bool>] = [], files: [PlatformReply<[URL]?>] = []
        var captures: [(PlatformWebCapture, PlatformReply<PlatformWebCaptureAnswer>)] = []
        var page: FakePage { host.pages[0] }
        var later: [() -> Void] = []

        init(_ setup: PlatformWebViewSetup = PlatformWebViewSetup(messageName: "app"), refuses: Bool = false) {
            host.refuses = refuses
            view = LinuxWebViews(host: host, deliver: { [unowned self] in later.append($0) }).makeView(setup) { [unowned self] in receive($0) }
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
            case let .chooseFiles(multiple, folders, reply): log.append("files \(multiple) \(folders)"); files.append(reply)
            case let .capture(kind, reply): captures.append((kind, reply))
            case .resized: log.append("resized")
            case .progress, .window: break
            }
        }

        func load(_ address: String) -> PlatformWebLoad? { view.load(PlatformWebRequest(URL(string: address)!)) }
        func take() -> [String] { defer { log = [] }; return log }
    }

    private let one = "https://a.test/one", two = "https://a.test/two", three = "https://b.test/three"
    private let cancelled = LinuxWebEvent.failed(.cancelled)
    private let interrupted = LinuxWebEvent.failed(.interrupted)

    private func browser(showing address: String) -> Browser {
        let browser = Browser()
        browser.page.show(address)
        _ = browser.take()
        return browser
    }

    func testALoadFollowsTheOrderOfTheContractAndBringsItsOwnToken() {
        let browser = Browser()
        let load = browser.load(one)
        XCTAssertEqual(browser.take(), ["address \(one)"])
        XCTAssertEqual(browser.page.calls, ["load \(one)"])
        XCTAssertEqual(browser.page.ask(one).values, [true])
        browser.page.reach(.started, one)
        XCTAssertEqual(browser.take(), ["decide \(one) mainFrame", "started"])
        browser.page.reach(.committed, one)
        browser.page.reach(.finished, one)
        browser.page.send(.title("One"))
        XCTAssertEqual(browser.take(), ["committed", "resized", "finished", "title One"])
        XCTAssertTrue(browser.loads.last! === load)
    }

    private let forms = [
        "https://bot.test#data=1": "https://bot.test/#data=1", "https://bot.test?user=1": "https://bot.test/?user=1", "https://BOT.Test/a": "https://bot.test/a",
        "HTTPS://bot.test:443/a": "https://bot.test/a", "https://bot.test/a/../b": "https://bot.test/b",
    ]

    func testALoadKeepsItsTokenWhenThePageWritesItsAddressAnotherWay() {
        for (asked, address) in forms {
            let browser = browser(showing: one)
            let load = browser.load(asked)
            browser.page.show(address)
            XCTAssertTrue(browser.loads.last! === load, asked)
            XCTAssertEqual(browser.view.url?.absoluteString, address)
            _ = browser.page.ask(three, isLink: true)
            browser.page.reach(.started, address)
            browser.page.reach(.committed, three)
            XCTAssertFalse(browser.loads.last! === load, asked)
            XCTAssertEqual(browser.view.url?.absoluteString, three, asked)
        }
    }

    func testARefusedLoadGoesBackWhenThePageWritesItsAddressAnotherWay() {
        for (asked, address) in forms {
            let browser = browser(showing: one)
            browser.answer = { _ in false }
            _ = browser.load(asked)
            browser.page.send(.address(address))
            XCTAssertEqual(browser.page.ask(address).values, [false])
            browser.page.send(.address(one))
            XCTAssertEqual(browser.view.url?.absoluteString, one, asked)
            browser.page.send(.address(two))
            XCTAssertEqual(browser.view.url?.absoluteString, two, asked)
        }
    }

    func testAnUnknownWayToWriteAnAddressNeverHoldsTheAddressBack() {
        let browser = browser(showing: one)
        let load = browser.load("https://bot.test/~a")
        browser.page.show("https://bot.test/%7Ea")
        XCTAssertFalse(browser.loads.last! === load)
        XCTAssertEqual(browser.view.url?.absoluteString, "https://bot.test/%7Ea")
        browser.page.show(three)
        XCTAssertEqual(browser.view.url?.absoluteString, three)
    }

    func testARedirectToAnotherHostKeepsTheTokenOfABareAddress() {
        let browser = Browser(), target = "https://www.bot.test/?user=1"
        let load = browser.load("https://bot.test?user=1")
        browser.page.send(.address("https://bot.test/?user=1"))
        _ = browser.page.ask("https://bot.test/?user=1")
        browser.page.reach(.started, "https://bot.test/?user=1")
        browser.page.send(.address(target))
        _ = browser.page.ask(target)
        browser.page.reach(.redirected, target)
        browser.page.reach(.committed, target)
        XCTAssertEqual(browser.loads.count, 2)
        XCTAssertTrue(browser.loads.allSatisfy { $0 === load })
        XCTAssertEqual(browser.view.url?.absoluteString, target)
    }

    func testAClickedLinkMovesTheAddressBeforeItStarts() {
        let browser = browser(showing: one)
        browser.page.send(.title("One"))
        _ = browser.take()
        var asked: URL?
        browser.answer = { _ in asked = browser.view.url; return true }
        XCTAssertEqual(browser.page.ask(two, isLink: true).values, [true])
        XCTAssertEqual(asked?.absoluteString, one)
        browser.page.reach(.started, one)
        browser.page.send(.address(two))
        browser.page.reach(.committed, two)
        XCTAssertEqual(browser.take(), ["decide \(two) mainFrame link", "address \(two)", "started", "title ", "committed", "resized"])
    }

    func testAFailedLinkBringsTheOldAddressBack() {
        let browser = browser(showing: one)
        _ = browser.page.ask(two, isLink: true)
        browser.page.reach(.started, one)
        _ = browser.take()
        browser.page.send(.failed(.hostNotFound))
        browser.page.reach(.finished, one)
        XCTAssertEqual(browser.take(), ["address \(one)", "failed hostNotFound"])
    }

    func testAFrameThatNavigatesDoesntTakeTheTokenOfALoad() {
        let browser = browser(showing: one)
        let load = browser.load(two)
        _ = browser.page.ask(three)
        _ = browser.page.ask(two)
        _ = browser.page.ask(three)
        browser.page.reach(.started, two)
        XCTAssertEqual(browser.view.url?.absoluteString, two)
        browser.page.reach(.committed, two)
        XCTAssertTrue(browser.loads.last! === load)
        _ = browser.page.ask(three)
        browser.page.reach(.started, three)
        browser.page.reach(.committed, three)
        XCTAssertFalse(browser.loads.last! === load)
    }

    func testARefusedFrameLeavesThePageAlone() {
        let browser = browser(showing: one)
        _ = browser.load(two)
        browser.answer = { $0.url?.host == "a.test" }
        XCTAssertEqual(browser.page.ask(three).values, [false])
        XCTAssertEqual(browser.view.url?.absoluteString, two)
        XCTAssertEqual(browser.take(), ["address \(two)", "decide \(three) mainFrame"])
    }

    func testHistoryIsLikeALoad() {
        let browser = browser(showing: one), item = Item()
        browser.page.history = ([item], [])
        browser.view.goBack()
        browser.view.goForward()
        browser.view.go(to: Item())
        XCTAssertEqual(browser.page.calls, ["go"])
        XCTAssertTrue(browser.view.history.back[0] === item)
        browser.page.send(.address(two))
        browser.page.send(.history)
        browser.page.send(.history)
        _ = browser.page.ask(two)
        browser.page.reach(.started, two)
        XCTAssertEqual(browser.take(), ["address \(two)", "back true", "decide \(two) mainFrame", "started"])
    }

    func testABackThatFailsOrStopsLeavesTheOldPageShown() {
        for (back, origin) in [(three, "https://a.test"), (two, "https://a.test")] {
            for end in ["fail", "stop", "early stop"] {
                let browser = browser(showing: one), item = Item()
                func post(_ origin: String) -> PlatformWebOrigin? {
                    browser.page.send(.message(body: ["event": "ready"], isMainFrame: true, origin: origin))
                    return browser.messages.last?.origin
                }
                let shown = PlatformWebOrigin(scheme: "https", host: "a.test", port: nil)
                browser.page.history = ([item], [])
                browser.view.goBack()
                browser.page.send(.address(back))
                XCTAssertEqual(post(origin), shown, "\(back) \(end)")
                XCTAssertNil(post("https://b.test"))
                if end != "early stop" {
                    _ = browser.page.ask(back)
                    browser.page.reach(.started, back)
                    XCTAssertNil(post("https://b.test"))
                }
                if end != "fail" { browser.view.stopLoading() }
                browser.page.send(.address(one))
                if end != "early stop" { browser.page.send(end == "fail" ? .failed(.hostNotFound) : cancelled) }
                XCTAssertEqual(post(origin), shown, "\(back) \(end)")
                XCTAssertNil(post("https://b.test"))
                browser.answer = { _ in false }
                _ = browser.load("https://c.test/")
                _ = browser.page.ask("https://c.test/")
                XCTAssertEqual(browser.view.url?.absoluteString, one, "\(back) \(end)")
            }
        }
    }

    func testABackThatArrivesShowsItsPage() {
        let browser = browser(showing: one), item = Item()
        browser.page.history = ([item], [])
        browser.view.goBack()
        browser.page.show(three)
        for origin in ["https://a.test", "https://b.test"] { browser.page.send(.message(body: ["event": "ready"], isMainFrame: true, origin: origin)) }
        XCTAssertEqual(browser.messages.map(\.origin), [nil, PlatformWebOrigin(scheme: "https", host: "b.test", port: nil)])
    }

    func testAScriptIsAnsweredWithoutAPage() {
        let browser = Browser(refuses: true)
        var answers: [String] = []
        browser.view.run("1") { answers.append($0 == nil ? "nothing" : "value") }
        XCTAssertEqual(answers, ["nothing"])
    }

    func testARefusedFirstHopBringsTheOldAddressBackOnce() {
        for address in [two, "\(one)#part"] {
            let browser = browser(showing: one)
            browser.answer = { _ in false }
            _ = browser.load(address)
            XCTAssertEqual(browser.page.ask(address).values, [false])
            browser.page.send(.address(address))
            if address == two { browser.page.send(.address(one)) }
            XCTAssertEqual(browser.take(), ["address \(address)", "decide \(address) mainFrame", "address \(one)"])
            XCTAssertEqual(browser.view.url?.absoluteString, one)
        }
    }

    func testARedirectIsAskedAboutAndKeepsTheToken() {
        let browser = Browser()
        let load = browser.load(one)
        _ = browser.page.ask(one)
        browser.page.reach(.started, one)
        _ = browser.take()
        browser.page.send(.address(three))
        XCTAssertEqual(browser.page.ask(three).values, [true])
        browser.page.reach(.redirected, three)
        browser.page.reach(.committed, three)
        XCTAssertEqual(browser.take(), ["address \(three)", "decide \(three) mainFrame", "redirected", "committed", "resized"])
        XCTAssertEqual(browser.loads.count, 2)
        XCTAssertTrue(browser.loads.allSatisfy { $0 === load })
    }

    func testARefusedRedirectIsInterruptedOnce() {
        let browser = browser(showing: one)
        _ = browser.load(two)
        _ = browser.page.ask(two)
        browser.page.reach(.started, two)
        browser.page.send(.address(three))
        _ = browser.take()
        browser.answer = { _ in false }
        XCTAssertEqual(browser.page.ask(three).values, [false])
        browser.page.send(.address(one))
        browser.page.send(interrupted)
        browser.page.reach(.finished, one)
        XCTAssertEqual(browser.take(), ["decide \(three) mainFrame", "address \(one)", "failed interrupted"])
    }

    func testALateAnswerCountsOnce() {
        let browser = Browser()
        browser.answer = { _ in nil }
        let load = browser.load(one), answer = browser.page.ask(one)
        XCTAssertEqual(answer.values, [])
        browser.questions[0](true)
        browser.questions[0](false)
        XCTAssertEqual(answer.values, [true])
        browser.page.reach(.started, one)
        browser.page.reach(.committed, one)
        XCTAssertEqual(browser.take(), ["address \(one)", "decide \(one) mainFrame", "started", "committed", "resized"])
        XCTAssertTrue(browser.loads.last! === load)
    }

    func testADroppedQuestionIsRefused() {
        let browser = browser(showing: one)
        browser.answer = { _ in nil }
        let answer = browser.page.ask(two)
        browser.questions.removeAll()
        XCTAssertEqual(answer.values, [false])
    }

    func testStoppingAnswersAnOpenQuestionWithNo() {
        let browser = browser(showing: one)
        browser.answer = { _ in nil }
        _ = browser.load(two)
        let answer = browser.page.ask(two)
        browser.view.stopLoading()
        browser.questions[0](true)
        XCTAssertEqual(answer.values, [false])
        XCTAssertEqual(browser.take(), ["address \(two)", "decide \(two) mainFrame", "address \(one)"])
    }

    func testANewLoadEndsTheQuestionOfTheOldOne() {
        for next in ["load", "reload", "back"] {
            let browser = browser(showing: one), item = Item()
            browser.page.history = ([item], [])
            browser.answer = { _ in nil }
            let answer = browser.page.ask(two)
            if next == "load" { _ = browser.load(three) } else if next == "back" { browser.view.goBack() } else { browser.view.reload() }
            browser.questions[0](true)
            XCTAssertEqual(answer.values, [false], next)
        }
    }

    func testStopBringsTheOldAddressBackAndCancels() {
        let browser = browser(showing: one)
        _ = browser.load(two)
        _ = browser.page.ask(two)
        browser.page.reach(.started, two)
        _ = browser.take()
        browser.view.stopLoading()
        browser.page.send(.address(one))
        browser.page.send(cancelled)
        browser.page.reach(.finished, one)
        XCTAssertEqual(browser.take(), ["address \(one)", "failed cancelled"])
    }

    func testStoppingAnOpenRedirectQuestionCancelsTheLoad() {
        let browser = browser(showing: one)
        _ = browser.load(two)
        _ = browser.page.ask(two)
        browser.page.reach(.started, two)
        browser.answer = { _ in nil }
        browser.page.send(.address(three))
        let answer = browser.page.ask(three)
        _ = browser.take()
        browser.view.stopLoading()
        XCTAssertEqual(answer.values, [false])
        browser.page.send(.address(one))
        browser.page.send(interrupted)
        browser.page.reach(.finished, one)
        XCTAssertEqual(browser.take(), ["address \(one)", "failed cancelled"])
    }

    func testStoppingAShownPageKeepsItsAddress() {
        let browser = Browser()
        _ = browser.load(one)
        _ = browser.page.ask(one)
        browser.page.reach(.started, one)
        browser.page.reach(.committed, one)
        _ = browser.take()
        browser.view.stopLoading()
        browser.page.send(cancelled)
        browser.page.reach(.finished, one)
        XCTAssertEqual(browser.take(), ["failed cancelled shown"])
        XCTAssertEqual(browser.view.url?.absoluteString, one)
    }

    func testASecondLoadCancelsTheFirst() {
        let browser = browser(showing: three)
        _ = browser.load(one)
        _ = browser.page.ask(one)
        browser.page.reach(.started, one)
        _ = browser.take()
        let second = browser.load(two)
        browser.page.send(cancelled)
        browser.page.reach(.finished, two)
        _ = browser.page.ask(two)
        browser.page.reach(.started, two)
        browser.page.reach(.committed, two)
        XCTAssertEqual(browser.take(), ["address \(two)", "failed cancelled", "decide \(two) mainFrame", "started", "committed", "resized"])
        XCTAssertTrue(browser.loads.last! === second)
    }

    func testTwoLoadsAtOnceKeepTheAddressOfTheSecond() {
        let browser = browser(showing: three)
        _ = browser.load(one)
        let second = browser.load(two)
        browser.page.send(.address(three))
        _ = browser.page.ask(one)
        _ = browser.page.ask(two)
        browser.page.reach(.started, three)
        browser.page.send(.address(two))
        browser.page.reach(.committed, two)
        XCTAssertEqual(browser.take(), ["address \(one)", "address \(two)", "decide \(one) mainFrame", "decide \(two) mainFrame", "started", "committed", "resized"])
        XCTAssertTrue(browser.loads.last! === second)
    }

    func testAPageMayChangeItsOwnAddress() {
        let browser = browser(showing: one)
        browser.page.send(.address("\(one)#part"))
        XCTAssertEqual(browser.take(), ["address \(one)#part"])
        _ = browser.load("\(one)#next")
        _ = browser.page.ask("\(one)#next")
        XCTAssertEqual(browser.take(), ["address \(one)#next", "decide \(one)#next mainFrame"])
        browser.answer = { _ in false }
        _ = browser.load(two)
        _ = browser.page.ask(two)
        XCTAssertEqual(browser.view.url?.absoluteString, "\(one)#next")
        browser.page.send(.address("\(one)#next"))
        browser.page.send(.address("\(one)#last"))
        _ = browser.load(two)
        _ = browser.page.ask(two)
        XCTAssertEqual(browser.view.url?.absoluteString, "\(one)#last")
    }

    func testAMainFrameNamesItsOriginOnlyWhenItIsTheShownPage() {
        let browser = browser(showing: one), fields: [String: Any] = ["event": "ready", "count": 3]
        func post(_ origin: String?, isMainFrame: Bool = true) { browser.page.send(.message(body: fields, isMainFrame: isMainFrame, origin: origin)) }
        post("https://a.test")
        post(nil)
        post("https://b.test")
        post("https://b.test", isMainFrame: false)
        _ = browser.page.ask(three, isLink: true)
        browser.page.reach(.started, one)
        post("https://a.test")
        browser.page.reach(.committed, three)
        post("https://a.test")
        let a = PlatformWebOrigin(scheme: "https", host: "a.test", port: nil), b = PlatformWebOrigin(scheme: "https", host: "b.test", port: nil)
        XCTAssertEqual(browser.messages.map(\.origin), [a, nil, nil, b, a, nil])
        XCTAssertEqual(browser.messages.map(\.isMainFrame), [true, true, true, false, true, true])
        XCTAssertTrue(browser.messages.allSatisfy { $0.fields == ["event": "ready"] })
    }

    func testANewWindowIsAskedAboutAndReported() {
        let browser = browser(showing: one)
        XCTAssertEqual(browser.page.ask(two, isLink: true, isNewWindow: true).values, [true])
        browser.page.send(.newWindow(two))
        browser.answer = { _ in false }
        XCTAssertEqual(browser.page.ask(one, isNewWindow: true).values, [false])
        XCTAssertEqual(browser.take(), ["decide \(two) newWindow link", "window \(two)", "decide \(one) newWindow"])
        browser.page.reach(.started, one)
        XCTAssertEqual(browser.view.url?.absoluteString, one)
    }

    func testDialogsFilesAndPermissions() {
        let browser = Browser()
        var answers: [Bool] = [], permissions: [Bool] = [], files: [[URL]?] = []
        browser.page.send(.alert("Hi") { answers.append(true) })
        browser.page.send(.confirm("Hi") { answers.append($0) })
        XCTAssertEqual(answers, [true])
        browser.confirms.removeAll()
        XCTAssertEqual(answers, [true, false])
        browser.page.send(.chooseFiles(multiple: true) { files.append($0) })
        browser.files.removeAll()
        XCTAssertEqual(files, [nil])
        XCTAssertEqual(browser.take(), ["alert Hi", "confirm Hi", "files true false"])
        for kind in [PlatformWebCapture.camera, .microphone, .cameraAndMicrophone] { browser.page.send(.capture(kind) { permissions.append($0) }) }
        XCTAssertEqual(browser.captures.map(\.0), [.camera, .microphone, .cameraAndMicrophone])
        browser.captures[0].1(.allow)
        browser.captures[1].1(.ask)
        browser.captures.removeAll()
        XCTAssertEqual(permissions, [true, false, false])
    }

    func testScriptsAnswerWithValuesAndErrors() throws {
        let browser = Browser()
        var results: [Result<Any?, PlatformWebScriptError>] = [], value: Any?, isFound = false
        browser.page.answer = .success(5)
        browser.view.call("return a + b", arguments: ["b": 2, "a": "x\"</script>"], isolated: false) { results.append($0) }
        XCTAssertEqual(try results[0].get() as? Int, 5)
        XCTAssertEqual(browser.page.calls, ["call return a + b [\"a\", \"b\"] false"])
        browser.view.run("1") { value = $0 }
        XCTAssertEqual(value as? Int, 5)
        browser.page.answer = .failure(PlatformWebScriptError("Error: no"))
        browser.view.call("throw 1", arguments: [:], isolated: true) { results.append($0) }
        browser.view.call("return 1", arguments: ["date": Date()], isolated: false) { results.append($0) }
        let errors = results.dropFirst().map { result -> String in if case let .failure(error) = result { return error.message } else { return "" } }
        XCTAssertEqual(errors, ["Error: no", "The arguments can't be sent to the page."])
        browser.view.find("text", backwards: true) { isFound = $0 }
        XCTAssertTrue(isFound)
        XCTAssertEqual(browser.page.calls.last, "find text true")
        browser.view.find("", backwards: false) { isFound = $0 }
        XCTAssertFalse(isFound)
    }

    func testAnOwnSchemeIsServedByItsLoader() {
        let setup = PlatformWebViewSetup(messageName: "app")
        var replies: [PlatformReply<Result<PlatformWebResponse, Error>>] = []
        setup.loaders = ["Site": { url, reply in replies.append(reply); return nil }]
        let browser = Browser(setup)
        var statuses: [Int?] = []
        browser.page.send(.resource("site://a/b") { statuses.append($0?.status) })
        browser.page.send(.resource("site://a/c") { statuses.append($0?.status) })
        browser.page.send(.resource("https://a.test") { statuses.append($0?.status) })
        replies[0](.success(PlatformWebResponse(status: 201, headers: [:], body: Data())))
        replies.removeAll()
        XCTAssertEqual(statuses, [nil, 201, nil])
    }

    func testTheSetupAndTheCacheReachTheEngine() {
        let setup = PlatformWebViewSetup(messageName: "a", store: .ephemeral), browser = Browser(setup)
        XCTAssertTrue(browser.page.setup === setup)
        _ = browser.view.load(PlatformWebRequest(URL(string: one)!, prefersCache: true))
        browser.view.loadFile(URL(string: "file:///a")!)
        XCTAssertEqual(browser.page.calls, ["load \(one) cached", "load file:///a"])
    }

    func testLockdownAndAMissingEngineLoadNothing() {
        let setup = PlatformWebViewSetup(messageName: "app")
        setup.enableLockdown(ephemeral: false)
        for browser in [Browser(setup), Browser(refuses: true)] {
            XCTAssertNotNil(browser.load(one))
            XCTAssertEqual(browser.take(), [])
            browser.later.forEach { $0() }
            XCTAssertEqual(browser.take(), ["failed other"])
            XCTAssertTrue(browser.host.pages.isEmpty)
            XCTAssertFalse(browser.view.canFind)
        }
    }

    func testAScriptAddressIsNeverLoaded() {
        let browser = Browser()
        _ = browser.load("javascript:alert(1)")
        browser.later.forEach { $0() }
        XCTAssertEqual(browser.take(), ["failed other"])
        XCTAssertEqual(browser.page.calls, [])
    }

    func testACrashTellsWhetherAPageWasShown() {
        let browser = browser(showing: one)
        _ = browser.load(two)
        browser.page.send(.crashed)
        XCTAssertEqual(browser.take(), ["address \(two)", "address \(one)", "failed other"])
        browser.answer = { _ in nil }
        let answer = browser.page.ask(two)
        browser.page.send(.crashed)
        XCTAssertEqual(answer.values, [false])
        XCTAssertEqual(browser.take(), ["decide \(two) mainFrame", "failed other shown"])
    }

    func testAClosedViewSendsNothingAndRefusesEverything() {
        let browser = browser(showing: one)
        browser.answer = { _ in nil }
        let open = browser.page.ask(two)
        _ = browser.take()
        browser.view.close()
        browser.questions[0](true)
        XCTAssertEqual(open.values, [false])
        XCTAssertEqual(browser.page.ask(two).values, [false])
        var answers: [Bool] = [], files: [[URL]?] = []
        browser.page.send(.alert("") { answers.append(true) })
        browser.page.send(.confirm("") { answers.append($0) })
        browser.page.send(.capture(.camera) { answers.append($0) })
        browser.page.send(.chooseFiles(multiple: false) { files.append($0) })
        browser.view.reload()
        browser.view.close()
        XCTAssertNil(browser.load(one))
        XCTAssertEqual(answers, [true, false, false])
        XCTAssertEqual(files, [nil])
        XCTAssertNil(browser.view.url)
        XCTAssertEqual(browser.page.calls, ["close"])
        XCTAssertEqual(browser.take(), [])
    }

    func testClosingInTheMiddleOfAnEventIsSafe() {
        let browser = Browser()
        browser.answer = { _ in browser.view.close(); return true }
        _ = browser.load(one)
        XCTAssertEqual(browser.page.ask(one).values, [false])
        browser.page.reach(.started, one)
        XCTAssertEqual(browser.take(), ["address \(one)", "decide \(one) mainFrame"])
    }

    func testADroppedViewRefusesItsQuestions() {
        let host = FakeHost()
        var questions: [PlatformReply<Bool>] = []
        var view: PlatformWebView? = LinuxWebViews(host: host).makeView(PlatformWebViewSetup(messageName: "app")) { if case let .decide(_, reply) = $0 { questions.append(reply) } }
        XCTAssertNotNil(view)
        let answer = host.pages[0].ask(one)
        view = nil
        questions[0](true)
        XCTAssertEqual(answer.values, [false])
        XCTAssertEqual(host.pages[0].calls, ["close"])
    }

    func testTheCacheIsClearedByTheHost() {
        let host = FakeHost(), views = LinuxWebViews(host: host)
        views.clearCache()
        XCTAssertEqual(host.clears, 1)
        XCTAssertTrue(views.canLoad(scheme: "HTTPS"))
        XCTAssertFalse(views.canLoad(scheme: "tonsite"))
    }
}
