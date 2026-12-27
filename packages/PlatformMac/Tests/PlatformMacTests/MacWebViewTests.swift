import PlatformServices
import WebKit
import XCTest
@testable import PlatformMac

private final class Page {
    var log: [String] = []
    var events = 0
    var asked: [PlatformWebNavigationRequest] = []
    var messages: [PlatformWebMessage] = []
    var loads: [PlatformWebLoad?] = []
    var decide: (PlatformWebNavigationRequest, PlatformReply<Bool>) -> Void = { $1(true) }
    var handle: (PlatformWebEvent) -> Bool = { _ in false }
    private(set) var view: PlatformWebView!

    init(_ site: WebTestSite? = nil, views: PlatformWebViews = MacWebViews(), store: PlatformWebStore = .ephemeral, _ change: (PlatformWebViewSetup) -> Void = { _ in }) {
        let setup = PlatformWebViewSetup(messageName: "performAction", store: store)
        setup.loaders["site"] = site?.load
        change(setup)
        view = views.makeView(setup) { [weak self] in self?.receive($0) }
    }

    private func receive(_ event: PlatformWebEvent) {
        events += 1
        if handle(event) { return }
        switch event {
        case let .decide(request, reply):
            log.append("decide \(request.url?.path ?? "-")")
            asked.append(request)
            decide(request, reply)
        case .started: log.append("started")
        case let .redirected(load): log.append("redirected"); loads.append(load)
        case let .committed(load): log.append("committed"); loads.append(load)
        case .finished: log.append("finished")
        case let .failed(error, isCommitted): log.append("failed \(error)\(isCommitted ? " after commit" : "")")
        case let .address(url): log.append("address \(url.path)")
        case let .newWindow(url): log.append("newWindow \(url.path)")
        case let .message(message): messages.append(message)
        default: break
        }
    }

    var native: WKWebView { view.host as! WKWebView }
    func take() -> [String] { defer { log = [] }; return log }
}

final class MacWebViewTests: XCTestCase {
    private func wait(_ limit: Double = 15, file: StaticString = #filePath, line: UInt = #line, until done: () -> Bool) {
        let end = Date(timeIntervalSinceNow: limit)
        while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)) }
        XCTAssertTrue(done(), file: file, line: line)
    }

    private func settle(_ seconds: Double = 0.3) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    private func value(_ page: Page, _ script: String) -> Any? {
        var result: Any??
        page.view.run(script) { result = .some($0) }
        wait { result != nil }
        return result ?? nil
    }

    private func open(_ page: Page, _ url: URL, file: StaticString = #filePath, line: UInt = #line) {
        page.log = []
        page.view.load(PlatformWebRequest(url))
        wait(file: file, line: line) { page.log.contains("finished") }
        page.log = []
    }

    private func post(_ body: String) -> String { "<script>window.webkit.messageHandlers.performAction.postMessage(\(body))</script>" }

    private func makeSite(_ body: String = "one") -> WebTestSite {
        WebTestSite(["/one": .init(body: "<title>One</title><body>\(body)</body>"), "/two": .init(body: "<title>Two</title><body>two</body>"), "/slow": .init(body: "slow", delay: 1.5),
                     "/file": .init(headers: ["Content-Disposition": "attachment; filename=a.bin", "Content-Type": "application/octet-stream"], body: "data")])
    }

    func testEveryNavigationIsAskedAndADroppedDecisionRefusesIt() {
        let site = makeSite("<a id=a href=/two>a</a><a id=b href=/two target=_blank>b</a><iframe id=f></iframe><iframe id=g></iframe>"), one = site.url("/one"), two = site.url("/two")
        let page = Page(site)
        open(page, one)
        (page.asked, page.decide) = ([], { _, _ in })
        page.view.run("document.getElementById('a').click(); document.getElementById('b').click(); document.getElementById('f').src = '/two?f'; const g = document.getElementById('g').contentDocument; g.body.innerHTML = '<a href=/two?g>g</a>'; g.links[0].click(); location.href = '/two?l'", completion: nil)
        wait { page.asked.count == 5 }
        settle()
        XCTAssertEqual(page.view.url, one)
        for expected in [PlatformWebNavigationRequest(url: two, isLink: true, isFromMainFrame: true, target: .mainFrame), .init(url: two, isLink: true, isFromMainFrame: true, target: .newWindow),
                         .init(url: site.url("/two?f"), isLink: false, isFromMainFrame: true, target: .subframe), .init(url: site.url("/two?g"), isLink: true, isFromMainFrame: false, target: .subframe), .init(url: site.url("/two?l"), isLink: false, isFromMainFrame: true, target: .mainFrame)] {
            XCTAssertTrue(page.asked.contains(expected), "\(expected)")
        }
        XCTAssertFalse(site.requested.contains { $0.hasPrefix("/two") })
        var held: PlatformReply<Bool>?
        (page.log, page.decide) = ([], { held = $1 })
        page.view.load(PlatformWebRequest(two))
        wait { held != nil }
        settle()
        XCTAssertEqual(page.take(), ["address /two", "decide /two"])
        held?(true); held?(false); held = nil
        wait { page.log.contains("finished") }
        XCTAssertEqual(page.take(), ["started", "committed", "finished"])
    }

    func testNavigationOrderIsTheOneTheHeadlessViewGives() throws {
        let site = makeSite(), one = site.url("/one"), two = site.url("/two")
        let real = Page(site), headlessViews = HeadlessWebViews(), fake = Page(views: headlessViews), headless = try XCTUnwrap(headlessViews.views.last)
        var refused: Set<URL> = []
        [real, fake].forEach { $0.decide = { request, reply in reply(request.url.map { !refused.contains($0) } ?? false) } }
        func compare(_ url: URL, _ serve: () -> Void, line: UInt = #line) -> [PlatformWebLoad?] {
            let loads = [real, fake].map { page -> PlatformWebLoad? in
                page.loads = []
                defer { XCTAssertEqual(page.view.url, url, line: line) }
                return page.view.load(PlatformWebRequest(url))
            }
            serve()
            let expected = fake.take()
            wait(line: line) { real.log.count >= expected.count }
            settle()
            XCTAssertEqual(real.take(), expected, line: line)
            return loads
        }
        var loads: [PlatformWebLoad?] = []
        for url in [one, two] {
            loads = compare(url) { headless.serve() }
            XCTAssertTrue([real, fake].enumerated().allSatisfy { $1.loads.count == 1 && $1.loads[0] === loads[$0] })
        }
        refused = [one]
        _ = compare(one) { headless.serve() }
        _ = compare(site.url("/file")) { headless.serve(error: .interrupted) }
        XCTAssertEqual([real, fake].map(\.view.url), [two, two])
        XCTAssertEqual(site.requested, ["/one", "/two", "/file"])
        [real, fake].forEach { ($0.loads, $0.log) = ([], []); $0.view.reload() }
        headless.serve()
        wait { real.log.contains("finished") }
        XCTAssertEqual(real.log, fake.log)
        XCTAssertTrue([real, fake].enumerated().allSatisfy { $1.loads.count == 1 && $1.loads[0] !== loads[$0] })
    }

    func testARedirectBringsTheLoadItBelongsTo() throws {
        let site = makeSite(), page = Page(site), load = page.view.load(PlatformWebRequest(site.url("/slow")))
        wait { page.log.last == "started" }
        page.native.navigationDelegate?.webView?(page.native, didReceiveServerRedirectForProvisionalNavigation: load as? WKNavigation)
        XCTAssertEqual(page.take().last, "redirected")
        XCTAssertTrue(try XCTUnwrap(page.loads.last) === XCTUnwrap(load))
    }

    func testLinksHistoryStopsAndSecondLoadsKeepTheirOrder() {
        let site = makeSite("<a id=a href=/two>a</a>"), page = Page(site), slow = PlatformWebRequest(site.url("/slow"))
        func log(_ last: String, _ action: () -> Void) -> [String] {
            action()
            wait { page.log.last == last }
            settle()
            return page.take()
        }
        open(page, site.url("/one"))
        XCTAssertEqual(log("finished") { page.view.run("document.getElementById('a').click()", completion: nil) }, ["decide /two", "address /two", "started", "committed", "finished"])
        XCTAssertEqual(log("finished") { page.view.goBack() }, ["address /one", "decide /one", "started", "committed", "finished"])
        XCTAssertEqual(log("address /one") { page.view.run("history.pushState(1, '', '/pushed'); history.back()", completion: nil) }.last, "address /one")
        page.view.load(slow)
        wait { page.log.last == "started" }
        XCTAssertEqual(log("failed cancelled") { page.view.stopLoading() }, ["address /slow", "decide /slow", "started", "address /one", "failed cancelled"])
        page.view.load(slow)
        wait { page.log.last == "started" }
        XCTAssertEqual(log("finished") { page.view.load(PlatformWebRequest(site.url("/two"))) },
                       ["address /slow", "decide /slow", "started", "address /two", "failed cancelled", "decide /two", "started", "committed", "finished"])
        XCTAssertEqual(site.cancelled, ["/slow", "/slow"])
        XCTAssertEqual(page.view.history.back.count, 1)
        XCTAssertEqual(log("finished") { page.view.go(to: page.view.history.back[0]) }.first, "address /one")
        XCTAssertEqual(page.view.history.forward.count, 1)
        XCTAssertEqual(log("finished") { page.view.goForward() }.first, "address /two")
    }

    func testMessagesCarryTheirFrameAndOnlyTextFields() {
        let child = post("{eventName: 'child'}"), sandbox = post("{eventName: 'sandbox'}").replacingOccurrences(of: "\"", with: "&quot;")
        let site = WebTestSite(["/child": .init(body: child), "/one": .init(body: """
        <iframe src="/child"></iframe><iframe sandbox="allow-scripts" srcdoc="\(sandbox)"></iframe>
        <script>
        const loop = {eventName: 'loop'}; loop.self = loop;
        for (const body of [{eventName: 'text', eventData: '{}', number: 1, flag: true, list: ['a'], nested: {eventName: 'inner'}, missing: undefined, nothing: null},
            null, undefined, 7, 'eventName', ['eventName'], new Date(0), loop]) window.webkit.messageHandlers.performAction.postMessage(body);
        </script>
        """)])
        let page = Page(site)
        page.view.load(PlatformWebRequest(site.url("/one")))
        wait { page.messages.count >= 10 }
        let main = page.messages.filter(\.isMainFrame), frames = page.messages.filter { !$0.isMainFrame }
        XCTAssertEqual(main.map(\.fields), [["eventName": "text", "eventData": "{}"], [:], [:], [:], [:], [:], [:], ["eventName": "loop"]])
        let origin = PlatformWebOrigin(scheme: "site", host: "name.ton", port: nil)
        XCTAssertTrue(main.allSatisfy { $0.origin == origin })
        XCTAssertEqual(frames.first { $0.fields["eventName"] == "child" }?.origin, origin)
        XCTAssertEqual(frames.filter { $0.fields["eventName"] == "sandbox" }.map(\.origin), [nil])
    }

    func testScriptsRunWhereAndWhenTheyWereAskedTo() {
        let site = WebTestSite(["/one": .init(body: "<script>window.early = window.start; window.late = window.end</script><iframe src=/child></iframe>"),
                                "/child": .init(body: "<script>parent.child = [window.start, window.all]</script>")])
        let page = Page(site) {
            $0.scripts = [PlatformWebScript("window.start = 1", mainFrameOnly: true), PlatformWebScript("window.all = 2"), PlatformWebScript("window.end = 3", at: .documentEnd, mainFrameOnly: true)]
        }
        open(page, site.url("/one"))
        XCTAssertEqual(value(page, "JSON.stringify([window.early, window.late, window.end, window.child])") as? String, "[1,null,3,[null,2]]")
    }

    func testARequestMayPreferTheCacheAndLimitItsTime() {
        final class Requests: NSObject, WKNavigationDelegate {
            var seen: [URLRequest] = []
            func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
                seen.append(action.request)
                decisionHandler(.cancel)
            }
        }
        let site = makeSite(), page = Page(site), requests = Requests()
        page.native.navigationDelegate = requests
        for (count, request) in [PlatformWebRequest(site.url("/one")), PlatformWebRequest(site.url("/two"), prefersCache: true, timeout: 15)].enumerated() {
            page.view.load(request)
            wait { requests.seen.count > count }
        }
        XCTAssertEqual(requests.seen.map(\.cachePolicy), [.useProtocolCachePolicy, .returnCacheDataElseLoad])
        XCTAssertEqual(requests.seen.map(\.timeoutInterval), [60, 15])
    }

    func testTheSetupReachesTheConfiguration() {
        let shared = Page(store: .shared).native.configuration, hardened = Page(store: .shared) { $0.enableLockdown(ephemeral: true) }.native.configuration
        XCTAssertTrue(shared.websiteDataStore === WKWebsiteDataStore.default())
        XCTAssertFalse(hardened.websiteDataStore.isPersistent)
        XCTAssertFalse(hardened.websiteDataStore === Page().native.configuration.websiteDataStore)
        XCTAssertTrue(shared.processPool === hardened.processPool)
        if #available(macOS 13.0, *) { XCTAssertEqual([shared, hardened].map(\.defaultWebpagePreferences.isLockdownModeEnabled), [false, true]) }
        let inspected = Page { $0.isInspectable = true }.native.configuration
        XCTAssertEqual([hardened, inspected].map { $0.preferences.value(forKey: "developerExtrasEnabled") as? Bool }, [false, true])
        let transparent = Page { $0.isTransparent = true }.native
        XCTAssertEqual([transparent.isOpaque, Page().native.isOpaque], [false, true])
        XCTAssertEqual(transparent.layer?.backgroundColor?.alpha, 0)
        XCTAssertTrue(MacPlatform().webViews is MacWebViews)
    }

    func testAStoreNeverOpenedIsRemovedToo() throws {
        guard #available(macOS 14.0, *) else { throw XCTSkip("Separate stores need macOS 14") }
        var removed: Bool?
        MacWebViews().removeData(from: .profile(UUID())) { removed = $0 }
        wait { removed != nil }
        XCTAssertEqual(removed, true)
    }

    func testAnAccountKeepsItsOwnStore() throws {
        guard #available(macOS 14.0, *) else { throw XCTSkip("Separate stores need macOS 14") }
        let id = UUID()
        var existed: Bool?, removed: Bool?
        defer {
            if removed != true {
                WKWebsiteDataStore.remove(forIdentifier: id) { removed = $0 == nil }
                wait { removed == true }
            }
        }
        autoreleasepool {
            let page = Page(store: .profile(id))
            XCTAssertEqual(page.native.configuration.websiteDataStore.identifier, id)
            WKWebsiteDataStore.fetchAllDataStoreIdentifiers { existed = $0.contains(id) }
            wait { existed != nil }
            XCTAssertEqual(existed, true)
            MacWebViews().removeData(from: .profile(id)) { success in
                XCTAssertTrue(success)
                WKWebsiteDataStore.fetchAllDataStoreIdentifiers { removed = !$0.contains(id) }
            }
        }
        wait { removed != nil }
        XCTAssertEqual(removed, true)
    }

    func testQuestionsAPageDoesNotTakeGetTheAnswerWebKitGivesWithoutADelegate() {
        let body = "<input type=file id=f>", site = makeSite(body), page = Page(site)
        let plain = WKWebView(frame: .zero, configuration: { let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent(); return c }())
        var questions: [String] = []
        page.handle = { event in
            switch event {
            case .alert: questions.append("alert"); return true
            case .confirm: questions.append("confirm"); return true
            case let .chooseFiles(multiple, folders, _): questions.append("files \(multiple) \(folders)"); return true
            default: return false
            }
        }
        let script = "alert('a'); const r = [confirm('b'), prompt('c')]; document.getElementById('f').click(); JSON.stringify(r)"
        plain.loadHTMLString(body, baseURL: nil)
        open(page, site.url("/one"))
        wait { !plain.isLoading }
        var expected: Any?
        plain.evaluateJavaScript(script) { value, _ in expected = value }
        wait { expected != nil }
        XCTAssertEqual(value(page, script) as? String, expected as? String)
        XCTAssertEqual(expected as? String, "[false,null]")
        wait { questions.count == 3 }
        XCTAssertEqual(questions, ["alert", "confirm", "files false false"])
        XCTAssertEqual(value(page, "document.getElementById('f').files.length") as? Int, 0)
        page.handle = { event in
            guard case let .confirm(_, reply) = event else { return false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { reply(true); reply(false) }
            return true
        }
        XCTAssertEqual(value(page, "confirm('Sure?')") as? Bool, true)
    }

    func testCallsAwaitPromisesInTheirOwnWorldAndExplainErrors() throws {
        let site = makeSite("<script>window.secret = 'page'</script>"), page = Page(site)
        open(page, site.url("/one"))
        func call(_ function: String, isolated: Bool) -> Result<Any?, PlatformWebScriptError> {
            var answer: Result<Any?, PlatformWebScriptError>?
            page.view.call(function, arguments: ["name": "a'\"</script>"], isolated: isolated) { answer = $0 }
            wait { answer != nil }
            return answer!
        }
        XCTAssertEqual(try call("return await Promise.resolve(name + '|' + window.secret)", isolated: false).get() as? String, "a'\"</script>|page")
        XCTAssertEqual(try call("return String(window.secret) + '|' + String(window.webkit)", isolated: true).get() as? String, "undefined|undefined")
        XCTAssertNil(try call("document.title", isolated: true).get())
        XCTAssertTrue(try call("return null", isolated: true).get() is NSNull)
        guard case let .failure(error) = call("throw new Error('No button')", isolated: true) else { return XCTFail("An exception was not reported") }
        XCTAssertTrue(error.message.contains("No button"))
        page.view.close()
        XCTAssertThrowsError(try call("return 1", isolated: true).get())
    }

    func testFindGoesBothWaysWrapsAndIgnoresCase() {
        let site = makeSite("alpha beta ALPHA gamma Alpha"), page = Page(site)
        open(page, site.url("/one"))
        func find(_ text: String, backwards: Bool = false) -> String? {
            var found: Bool?
            page.view.find(text, backwards: backwards) { found = $0 }
            wait { found != nil }
            return found == true ? value(page, "getSelection().toString()") as? String : nil
        }
        XCTAssertTrue(page.view.canFind)
        XCTAssertEqual([find("alpha"), find("alpha"), find("alpha"), find("alpha")], ["alpha", "ALPHA", "Alpha", "alpha"])
        XCTAssertEqual([find("alpha", backwards: true), find("alpha", backwards: true)], ["Alpha", "ALPHA"])
        XCTAssertNil(find("delta"))
        XCTAssertNil(find(""))
        page.view.close()
        XCTAssertFalse(page.view.canFind)
    }

    func testNewWindowsAreReportedAndNeverMade() {
        let site = makeSite("<a id=b href=/two target=_blank>b</a>"), page = Page(site)
        open(page, site.url("/one"))
        XCTAssertEqual(value(page, "document.getElementById('b').click(); String(window.open('/two?2'))") as? String, "null")
        wait { page.log.filter { $0 == "newWindow /two" }.count == 2 }
        XCTAssertEqual(page.view.url, site.url("/one"))
    }

    func testThePageReportsItsTitleProgressHistoryAndEnd() throws {
        let site = makeSite(), page = Page(site)
        var titles: [String] = [], progress: [Double] = [], history: [Bool] = [], closed = 0
        page.handle = { event in
            switch event {
            case let .title(title): titles.append(title)
            case let .progress(value): progress.append(value)
            case let .canGoBack(value): history.append(value)
            case .closed: closed += 1
            default: return false
            }
            return true
        }
        open(page, site.url("/one"))
        wait { titles.last == "One" && progress.last == 1 }
        XCTAssertLessThan(try XCTUnwrap(progress.first), 1)
        page.view.run("window.close()", completion: nil)
        wait { closed == 1 }
        page.view.run("history.pushState(1, '', '/two'); document.title = 'Two'", completion: nil)
        wait { titles.last == "Two" && history == [true] }
        XCTAssertEqual(page.view.url, site.url("/two"))
        page.view.goBack()
        wait { history == [true, false] }
        guard #available(macOS 12.0, *) else { return }
        page.view.setBackground(PlatformColor(red: 1, green: 0, blue: 0))
        let color = page.native.underPageBackgroundColor.usingColorSpace(.sRGB)
        XCTAssertEqual([color?.redComponent, color?.greenComponent], [1, 0])
    }

    func testCameraAndMicrophoneRequestsCarryTheirKindAndGetTheirAnswer() throws {
        let site = makeSite(), page = Page(site)
        for (key, value) in [("mediaDevicesEnabled", true), ("mockCaptureDevicesEnabled", true), ("mediaCaptureRequiresSecureConnection", false)] {
            let preferences = page.native.configuration.preferences
            guard preferences.responds(to: Selector("_set\(key.prefix(1).uppercased())\(key.dropFirst()):")) else { throw XCTSkip("No simulated camera") }
            preferences.setValue(value, forKey: key)
        }
        page.native.setValue(false, forKey: "windowOcclusionDetectionEnabled")
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = page.native
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        var kinds: [PlatformWebCapture] = [], answer = PlatformWebCaptureAnswer.deny
        page.handle = { if case let .capture(kind, reply) = $0 { kinds.append(kind); reply(answer); return true }; return false }
        open(page, site.url("/one"))
        func ask(_ constraints: String) -> String? {
            let count = page.messages.count
            page.view.run("navigator.mediaDevices.getUserMedia(\(constraints)).then(s => String(s.getTracks().length), e => e.name).then(result => window.webkit.messageHandlers.performAction.postMessage({result})); 1", completion: nil)
            wait { page.messages.count > count }
            return page.messages.last?.fields["result"]
        }
        XCTAssertEqual(["{video: true}", "{audio: true}", "{audio: true, video: true}"].map(ask), ["NotAllowedError", "NotAllowedError", "NotAllowedError"])
        XCTAssertEqual(kinds, [.camera, .microphone, .cameraAndMicrophone])
        page.handle = { event in
            guard case let .capture(_, reply) = event else { return false }
            if kinds.count == 3 { reply(.ask) }
            kinds.append(.camera)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { window.sheets.forEach { window.endSheet($0, returnCode: .alertFirstButtonReturn) } }
            return true
        }
        XCTAssertEqual([ask("{video: true}"), ask("{audio: true}")], ["1", "1"])
        page.handle = { if case let .capture(kind, reply) = $0 { kinds.append(kind); reply(answer); return true }; return false }
        answer = .allow
        XCTAssertEqual(ask("{audio: true, video: true}"), "2")
    }

    func testTheWindowAndTheSizeThePageKnowsAreReportedWhenTheyChange() {
        let site = makeSite(), page = Page(site)
        var windows: [Bool] = [], sizes: [String] = []
        page.handle = { [unowned page] event in
            switch event {
            case let .window(window): windows.append(window != nil)
            case .resized: page.view.run("innerWidth + 'x' + innerHeight") { if let size = $0 as? String { sizes.append(size) } }
            default: return false
            }
            return true
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        page.native.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        window.contentView?.addSubview(page.native)
        open(page, site.url("/one"))
        settle()
        sizes = []
        page.native.frame.origin.x = 10
        settle()
        page.native.frame.size = NSSize(width: 320, height: 200)
        wait { !sizes.isEmpty }
        XCTAssertEqual(sizes, ["320x200"])
        window.contentView = nil
        XCTAssertEqual(windows, [true, false])
    }

    func testClosingSilencesThePageAtOnce() {
        let site = WebTestSite(["/one": .init(body: "<script>const post = n => window.webkit.messageHandlers.performAction.postMessage({n: String(n)}); for (let i = 0; i < 500; i++) post(i); setInterval(() => post('later'), 1)</script>"), "/two": .init(body: "")])
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        weak var native: WKWebView?
        autoreleasepool {
            let page = Page(site)
            native = page.native
            window.contentView?.addSubview(page.native)
            page.handle = { [unowned page] in if case .message = $0 { page.view.close() }; return false }
            page.view.load(PlatformWebRequest(site.url("/one")))
            wait { !page.messages.isEmpty }
            let events = page.events
            page.view.close()
            page.view.load(PlatformWebRequest(site.url("/two")))
            page.view.reload()
            settle(0.6)
            XCTAssertEqual(page.events, events)
            XCTAssertEqual(page.messages.count, 1)
            XCTAssertNil(page.native.superview)
            XCTAssertNil(page.view.url)
            XCTAssertEqual(page.native.url?.absoluteString, "about:blank")
            XCTAssertFalse(site.requested.contains("/two"))
        }
        wait { native == nil }
    }

    func testAPageMayBeClosedInsideItsOwnDecisionOrDroppedWithoutClosing() {
        let site = makeSite()
        weak var native: WKWebView?
        autoreleasepool {
            let closed = Page(site), dropped = Page(site)
            [closed, dropped].forEach { open($0, site.url("/one")) }
            closed.decide = { [unowned closed] _, reply in closed.view.close(); reply(true) }
            closed.view.load(PlatformWebRequest(site.url("/two")))
            wait { closed.native.url?.absoluteString == "about:blank" }
            settle()
            XCTAssertEqual(closed.take(), ["address /two", "decide /two"])
            native = dropped.native
        }
        wait { native == nil }
    }

    func testACustomSchemeServesItsOwnPages() {
        let site = WebTestSite(["/page": .init(body: "<title>Site</title><body>site</body>"), "/gone": .init(status: 404)]), page = Page(site)
        open(page, site.url("/page"))
        XCTAssertEqual(value(page, "document.title + ' ' + document.body.textContent") as? String, "Site site")
        page.view.run("fetch('/gone').then(r => document.title = String(r.status)); 1", completion: nil)
        wait { page.native.title == "404" }
        page.view.load(PlatformWebRequest(site.url("/nowhere")))
        wait { page.log.contains("failed hostNotFound") }
        page.view.load(PlatformWebRequest(site.url("/other")))
        wait { page.log.contains("failed other") }
        XCTAssertEqual(page.view.url?.path, "/page")
    }

    func testErrorsAreNamed() {
        let site = makeSite("<img src=/slow>"), page = Page(site)
        func failure(_ load: () -> Void) -> String? {
            page.log = []
            load()
            wait { page.log.contains { $0.hasPrefix("failed") } }
            return page.log.last
        }
        XCTAssertEqual(failure { page.view.loadFile(URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/page.html")) }, "failed fileNotFound")
        XCTAssertEqual(failure { page.view.load(PlatformWebRequest(site.url("/file"))) }, "failed interrupted")
        XCTAssertEqual(failure { page.view.load(PlatformWebRequest(site.url("/other"))) }, "failed other")
        XCTAssertEqual(failure { page.view.load(PlatformWebRequest(site.url("/one"))); wait { page.log.contains("committed") }; page.view.stopLoading() }, "failed cancelled after commit")
    }

    func testSchemesTheEngineCanLoadAreTheHeadlessOnes() {
        let views = MacWebViews(), headless = HeadlessWebViews()
        for scheme in ["http", "https", "HTTPS", "about", "file", "data", "blob", "javascript", "ws", "wss", "ftp", "tg", "ton", "tonsite", "tc", "mailto", "tel", "sms", "facetime", "itms-apps", ""] {
            XCTAssertEqual(views.canLoad(scheme: scheme), headless.canLoad(scheme: scheme), scheme)
        }
    }
}
