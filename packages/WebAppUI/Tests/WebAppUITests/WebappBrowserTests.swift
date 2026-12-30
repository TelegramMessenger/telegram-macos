import AppAnalytics
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import WebAppUI

private final class NoAvatars: LoomPeerAvatarSource {
    var loadsPlaceholdersSynchronously = false
    var inlineEmoji: ((_ id: String, _ size: CGSize, _ tint: LoomColor) -> LoomInlineMedia?)?
    func peer(_ peerId: EnginePeer.Id) -> EngineRawPeer? { nil }
    func update(_ peers: [EngineRawPeer]) {}
    func replacePeers(_ peers: [EngineRawPeer]) {}
    func updateAccount(_ account: Account, peer: EngineRawPeer) {}
    func handles(_ name: String) -> Bool { false }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? { nil }
}

final class WebappBrowserTests: WebPageTestCase {
    private var state: BrowserStateContext!
    private var browser: WebappBrowserController!
    private var stores: [BrowserTabData.Data] = []
    private var tabs: [BrowserTabData] = []
    private var launch: Subscriber<(RequestWebViewResult, AttachMenuBot?, BotAppSettings?), RequestWebViewError>?
    private var cancelled = 0
    private let account = AccountRecordId(rawValue: 1)
    private let updates = MetaDisposable()

    override func setUp() {
        super.setUp()
        try? openAccount()
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { [unowned self] _ in browser.window }, account: { _ in nil }, menu: { _ in (LoomUIContext(theme: .light, localize: { $0 }), nil) }))
        state = BrowserStateContext(context: context)
    }

    override func tearDown() {
        updates.set(nil)
        _ = accountHolder.swap([:])
        if let browser {
            if !browser.markAsDeinit { browser.hide {} }
            wait { browser.window == nil }
        }
        (state, browser, stores, tabs, launch) = (nil, nil, [], [], nil)
        super.tearDown()
    }

    private func wait(_ limit: Double = 10, line: UInt = #line, until done: () -> Bool) {
        let end = Date(timeIntervalSinceNow: limit)
        while !done(), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertTrue(done(), line: line)
    }

    private func site(_ name: String) -> BrowserTabData.Data { .tonsite(url: "tonsite://\(name).ton") }
    private func loads(_ name: String) -> [HeadlessWebView] {
        webViews.views.filter { $0.actions.contains(.load(PlatformWebRequest(URL(string: "tonsite://\(name).ton")!))) }
    }

    private func show(_ name: String) throws {
        let account = WebappBrowserAccount(
            stateContext: { [unowned self] in state },
            origin: { BrowserAnalyticsOrigin($1 ?? Analytics.shared.unresolvedContext(), data: $0) },
            store: { [unowned self] in stores.append($0); return .ephemeral },
            avatars: { _ in NoAvatars() },
            prepareWebApp: { [unowned self] _, _, _ in
                Signal { [unowned self] subscriber in
                    launch = subscriber
                    return ActionDisposable { [unowned self] in cancelled += 1 }
                }
            },
            pageBackend: pageBackend
        )
        browser = try XCTUnwrap(WebappBrowserController(context: context, account: account, initialTab: site(name)))
        (browser.window as? TestWindow)?.makeInvisible()
        updates.set(browser.publicState.start(next: { [unowned self] in tabs = $0 }))
        state.show(browser)
        wait { !tabs.isEmpty }
    }

    private func page(_ name: String, after count: Int = 0, line: UInt = #line) throws -> HeadlessWebView {
        wait(line: line) { loads(name).count == count + 1 }
        return try XCTUnwrap(loads(name).last, line: line)
    }

    private func open(_ name: String, line: UInt = #line) throws -> HeadlessWebView {
        let count = loads(name).count
        browser.addConfirmed(site(name), analyticsContext: nil)
        return try page(name, after: count, line: line)
    }

    private func press(_ key: String) throws {
        _ = browser.screen.handle("key", [.string(key)])
    }

    private var shown: String { tabs.map { "\(URL(string: $0.external?.url ?? "")?.host ?? "?")\($0.selected ? "*" : "")" }.joined(separator: " ") }
    private func record(_ key: String, in source: String = "webApps.tabs") -> Value? {
        guard case let .record(fields)? = browser.screen.currentState[source == "webApps.tabs" ? "data" : "found"] else { return nil }
        return fields[key]
    }

    func testEveryTabLoadsItsOwnPageOnceAndShortcutsSelectIt() throws {
        try show("one")
        let one = try page("one"), two = try open("two")
        XCTAssertEqual(stores, [site("one"), site("two")])
        XCTAssertEqual([one, two].map(\.setup.store), [.ephemeral, .ephemeral])
        XCTAssertEqual(webViews.cacheClears, 1)
        XCTAssertEqual(shown, "one.ton two.ton*")
        try press("cmd1")
        XCTAssertEqual(shown, "one.ton* two.ton")
        try press("cmdR")
        XCTAssertEqual([one, two].map { $0.actions.last == .reload }, [true, false])
        try press("cmd9")
        XCTAssertEqual(shown, "one.ton* two.ton")
        try press("cmd2")
        XCTAssertEqual(shown, "one.ton two.ton*")
        one.serve(URL(string: "tonsite://next.ton")!, isLink: true)
        one.send(.title("Next"))
        one.send(.canGoBack(true))
        XCTAssertEqual(shown, "next.ton two.ton*")
        XCTAssertEqual(tabs.map { $0.external?.isBackButton }, [true, false])
        XCTAssertEqual(tabs[0].titleText, "Next")
        XCTAssertEqual(state.getExternal(tabs[0].unique)?.title, "Next")
        XCTAssertEqual(webViews.views.count, 2)
    }

    func testTheFirstPageAppearsInsideTheWindow() throws {
        var inWindow: [Bool] = []
        ViewControllerLifecycleHooks.didAppear = { inWindow.append($0.hostWindow != nil) }
        defer { ViewControllerLifecycleHooks.didAppear = nil }
        try show("one")
        wait { inWindow.count == 2 }
        XCTAssertEqual(inWindow, [true, true])
    }

    func testOpeningASiteAgainSelectsOrShakesItsTab() throws {
        try show("one")
        _ = try open("two")
        browser.addConfirmed(site("one"), analyticsContext: nil)
        XCTAssertEqual(shown, "one.ton* two.ton")
        XCTAssertEqual(record("shakeSeq"), .int(0))
        browser.addConfirmed(site("one"), analyticsContext: nil)
        wait { record("shakeSeq") == .int(1) }
        XCTAssertEqual(record("shakeId"), .string("t1"))
        XCTAssertEqual(webViews.views.count, 2)
    }

    func testClosingATabEndsItsPageAndSelectsItsNeighbour() throws {
        try show("one")
        let two = try open("two"), three = try open("three")
        try press("cmd2")
        browser.closeTab()
        XCTAssertEqual(shown, "one.ton three.ton*")
        wait { two.ask(false) { .decide(self.request("tonsite://two.ton"), $0) }.value == false }
        XCTAssertEqual(three.ask(false) { .decide(self.request("tonsite://three.ton"), $0) }.value, true)
        browser.removeTab(tabs[1].unique)
        XCTAssertEqual(shown, "one.ton*")
        try open("two").send(.closed)
        wait { shown == "one.ton*" }
        _ = try open("two")
        XCTAssertEqual(shown, "one.ton two.ton*")
    }

    func testCloseTabKeyWorksOnlyInTheBrowserAndDigitsStayForItsWindow() throws {
        let input = DesktopInput(host: HeadlessInputHost())
        Platform.install(Platform.headless(windows: windows, webViews: webViews, input: input))
        state = BrowserStateContext(context: context)
        try show("one")
        _ = try open("two")
        let key = DesktopInputEvent(typeMask: DesktopInputEvent.mask(for: .keyDown), kind: .keyDown, hostWindow: window, characters: "w", modifiers: .meta, location: .zero)
        XCTAssertNotNil(input.dispatchLocal(key))
        XCTAssertNotNil(input.dispatchLocal(key.copy(hostWindow: browser.window, characters: "1", keyPress: 18)))
        XCTAssertEqual(shown, "one.ton two.ton*")
        XCTAssertNil(input.dispatchLocal(key.copy(hostWindow: browser.window)))
        XCTAssertEqual(shown, "one.ton*")
    }

    func testClosingTheLastTabClosesTheBrowserAndAPageWaitsForItsQuestion() throws {
        for isAnswered in [true, false] {
            try show("one")
            XCTAssertNotNil(LoomScreens.present("webapp.popup", context: context, window: browser.window))
            browser.session.makeLinkManager(for: tabs[0].unique).close(confirm: false)
            XCTAssertFalse(browser.markAsDeinit)
            if isAnswered { LoomModals.closeAll() } else { browser.closeTab() }
            wait { state.browser == nil && browser.window == nil && !LoomModals.has() }
        }
        browser.addConfirmed(site("two"), analyticsContext: nil)
        XCTAssertEqual(loads("two").count, 0)
    }

    func testTheCloseButtonOfTheWindowClosesItsPages() throws {
        for names in [["one"], ["two", "three"]] {
            try show(names[0])
            let page = try names.dropFirst().map { try open($0) }.last ?? page(names[0])
            (browser.window as? TestWindow)?.close()
            wait { state.browser == nil && browser.window == nil }
            XCTAssertEqual(page.ask(false) { .decide(self.request("tonsite://one.ton"), $0) }.value, false)
        }
    }

    func testHiddenPagesStayUntilTheBrowserCloses() throws {
        try show("one")
        let one = try page("one")
        func isAlive() -> Bool { one.ask(false) { .decide(self.request("tonsite://one.ton"), $0) }.value == true }
        var hidden = 0
        browser.hide({ hidden += 1 }, close: false)
        wait { hidden == 1 }
        XCTAssertTrue(isAlive())
        browser.show()
        XCTAssertEqual(webViews.views.count, 1)
        browser.hide { hidden += 1 }
        wait { hidden == 2 && !isAlive() }
    }

    func testATabWithoutAnEngineShowsItsError() throws {
        Platform.install(Platform.headless(windows: windows))
        try show("one")
        XCTAssertEqual(tabs.map(\.loadingState), [.error(.generic)])
        XCTAssertEqual(record("tabs").flatMap(\.asList)?.count, 1)
        XCTAssertEqual(record("blocksPages"), false)
        XCTAssertEqual(webViews.views.count, 0)
    }

    func testATabTheEngineCannotOpenUnderLockdownSaysSo() throws {
        webViews.opensLockedDownPages = false
        lockdown([.advancedWebFeatures: .never])
        try show("one")
        XCTAssertEqual(record("blocksPages"), true)
        try page("one").send(.failed(.other, isCommitted: false))
        wait { if case let .record(tab)? = record("tabs").flatMap(\.asList)?.first { return tab["pageError"] == true } else { return false } }
    }

    private func openApp() throws -> HeadlessWebView {
        try show("one")
        browser.addConfirmed(.simple(bot: EnginePeer(bot), url: "https://shop.example/app", buttonText: "Order", source: .generic), analyticsContext: nil)
        launch?.putNext((RequestWebViewResult(flags: [], queryId: nil, url: "https://shop.example/app", keepAliveSignal: nil), nil, nil))
        wait { webViews.views.count == 2 }
        view.send(message("web_app_setup_closing_behavior", "{\"need_confirmation\":true}", from: "https://shop.example"))
        for _ in 0..<2 { view.send(message("web_app_data_send", "{\"data\":\"two pizzas\"}", from: "https://shop.example")) }
        XCTAssertEqual(sent, ["two pizzas"])
        XCTAssertEqual(shown, "one.ton ?*")
        return view
    }

    func testAnAppClosesWhenTelegramAcceptsItsAnswer() throws {
        _ = try openApp()
        answer?.putCompletion()
        wait { shown == "one.ton*" }
        XCTAssertEqual([toasts.count, questions.count], [0, 0])
    }

    func testAnAppStaysOpenWhenTelegramRefusesItsAnswer() throws {
        let page = try openApp()
        answer?.putError(.generic)
        wait { questions.count == 1 }
        XCTAssertEqual(shown, "one.ton ?*")
        XCTAssertEqual(tabs.last?.external?.needConfirmation, true)
        page.send(message("web_app_data_send", "{\"data\":\"two pizzas\"}", from: "https://shop.example"))
        XCTAssertEqual(sent.count, 2)
    }

    func testAnAppClosedBeforeTheAnswerSaysOnlyThatTelegramRefusedIt() throws {
        let page = try autoreleasepool { try openApp() }
        browser.closeTab()
        questions.last?.answer(true)
        wait { page.isClosed && shown == "one.ton*" }
        answer?.putError(.generic)
        wait { toasts.count == 1 }
        XCTAssertEqual(shown, "one.ton*")
    }

    func testAnAcceptedAnswerOfAClosedAppClosesNothingElse() throws {
        let page = try autoreleasepool { try openApp() }
        browser.closeTab()
        questions.last?.answer(true)
        wait { page.isClosed && shown == "one.ton*" }
        answer?.putCompletion()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(shown, "one.ton*")
        XCTAssertEqual([toasts.count, questions.count], [0, 1])
    }

    func testAMiniAppTabWaitsForItsRequest() throws {
        let app = BrowserTabData.Data.mainapp(bot: EnginePeer(bot), source: .generic)
        try show("one")
        browser.addConfirmed(app, analyticsContext: nil)
        XCTAssertEqual(tabs.map(\.loadingState), [.none, .loading]); try press("cmdR")
        XCTAssertEqual(webViews.views.count, 1)
        let page = autoreleasepool { () -> HeadlessWebView in
            launch?.putNext((RequestWebViewResult(flags: [], queryId: nil, url: "https://shop.example/app", keepAliveSignal: nil), nil, nil))
            wait { webViews.views.count == 2 }
            XCTAssertEqual(tabs[1].loadingState, .none)
            XCTAssertEqual(view.actions, [.load(PlatformWebRequest(URL(string: "https://shop.example/app")!))])
            browser.closeTab()
            return view
        }
        XCTAssertEqual(stores.last, app)
        XCTAssertEqual(page.setup.store, .ephemeral)
        wait { page.isClosed }
        browser.addConfirmed(app, analyticsContext: nil)
        launch?.putError(.generic)
        wait { tabs.last?.loadingState == .error(.generic) }; launch = nil; try press("cmdR"); wait(2) { launch != nil }
        browser.closeTab()
        wait { cancelled == 3 }
        XCTAssertEqual(shown, "one.ton*")
        XCTAssertEqual(webViews.views.count, 2)
    }

    private func showMiniApp() throws -> (page: HeadlessWebView, window: TestWindow) {
        try show("one")
        _ = accountHolder.swap([account: state])
        browser.addConfirmed(.mainapp(bot: EnginePeer(bot), source: .generic), analyticsContext: nil)
        launch?.putNext((RequestWebViewResult(flags: [], queryId: nil, url: "https://shop.example/app", keepAliveSignal: nil), nil, nil))
        wait { webViews.views.count == 2 }
        view.serve()
        view.send(.window(browser.window))
        return (view, try XCTUnwrap(browser.window as? TestWindow))
    }

    func testTheCloseTabKeyAsksWhenTheMiniAppWantsIt() throws {
        let (page, _) = try showMiniApp()
        page.send(message("web_app_setup_closing_behavior", "{\"need_confirmation\":true}", from: "https://shop.example"))
        browser.closeTab()
        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(tabs.count, 2)
        browser.closeTab()
        XCTAssertEqual(tabs.count, 2)
        questions.last?.answer(true)
        wait { tabs.count == 1 }
    }

    func testTheQuestionsOfAMiniAppWaitUntilTelegramIsUnlocked() throws {
        let (page, window) = try showMiniApp(), unlock = BrowserStateContext.hideAll()
        let answers = (0 ..< 2).map { number in page.ask(false) { .confirm("Sure \(number)?", $0) } }
        let next = page.ask(false) { .decide(self.request("https://shop.example/next"), $0) }
        page.send(message("web_app_request_phone", from: "https://shop.example"))
        page.send(message("web_app_device_storage_get_key", "{\"req_id\":\"1\",\"key\":\"a\"}", from: "https://shop.example"))
        wait { !window.isVisible && page.scripts.contains { $0.contains("device_storage_key_received") } }
        XCTAssertEqual(questions.count, 0)
        XCTAssertNil(next.value)
        unlock()
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(next.value, true)
        wait { questions.count == 2 }
        XCTAssertEqual(questions[0].text, "Sure 1?")
        questions[0].answer(true)
        XCTAssertEqual(answers.map(\.value), [false, true])
    }

    func testAWaitingQuestionEndsWithItsPage() throws {
        let (page, _) = try showMiniApp(), unlock = BrowserStateContext.hideAll()
        let left = page.ask(true) { .confirm("Left?", $0) }
        page.send(.started)
        XCTAssertEqual(left.value, true)
        let closed = page.ask(true) { .confirm("Closed?", $0) }
        browser.removeTab(tabs[1].unique)
        XCTAssertEqual(closed.value, true)
        unlock()
        XCTAssertEqual(questions.count, 0)
    }

    func testAWindowThatASiteOpensWaitsForTheUnlock() throws {
        try show("one")
        _ = accountHolder.swap([account: state])
        let site = try page("one"), unlock = BrowserStateContext.hideAll()
        site.send(.newWindow(try XCTUnwrap(URL(string: "https://known.example/"))))
        XCTAssertEqual(opened, [])
        unlock()
        XCTAssertEqual(opened, ["https://known.example/"])
    }

    func testNothingBringsTheBrowserOverTheLock() throws {
        let (_, window) = try showMiniApp()
        _ = BrowserStateContext.hideAll()
        let unlock = BrowserStateContext.hideAll()
        wait { !window.isVisible }
        window.makeKeyAndOrderFront(nil)
        browser.makeKeyAndOrderFront()
        BrowserStateContext.focus([account])
        XCTAssertFalse(window.isVisible)
        unlock()
        XCTAssertTrue(window.isVisible)
        let unlockAgain = BrowserStateContext.hideAll()
        state.hide()
        wait { state.browser == nil }
        unlockAgain()
        XCTAssertFalse(window.isVisible)
    }

    func testLockdownKeepsANewTabOut() throws {
        try show("one")
        lockdown([.links: .never])
        browser.addConfirmed(site("two"), analyticsContext: nil)
        XCTAssertEqual(tabs.count, 1)
        XCTAssertEqual(toasts.count, 1)
        XCTAssertEqual(webViews.views.count, 1)
    }

    func testTheSearchBelongsToTheSelectedPage() throws {
        func find(_ text: String) { browser.session.perform(.list([.string("find"), .string(text)])) }
        func status() -> Value? { record("status", in: "webApps.findResult") }
        try show("one")
        let one = try page("one"), two = try open("two")
        try press("search")
        find("text")
        browser.session.perform(.list([.string("findNext"), .bool(true)]))
        XCTAssertEqual(two.actions.suffix(2), [.find("text", backwards: false), .find("text", backwards: true)])
        XCTAssertEqual(status(), .string("found"))
        try press("cmd1")
        wait { two.actions.last == .find("", backwards: false) }
        XCTAssertEqual(status(), .string("idle"))
        one.isFound = false
        find("other")
        XCTAssertEqual(one.actions.last, .find("other", backwards: false))
        XCTAssertEqual(status(), .string("notFound"))
        one.canFind = false
        find("other")
        XCTAssertEqual(status(), .string("unavailable"))
    }

    func testBrowserSessionAnswersOnlyItsOwnTabsAndFindSession() throws {
        try show("one")
        let backend = try XCTUnwrap(accountBackend), call = LoomCall(trust: .app) { _, _ in }
        XCTAssertNil(browser.session.observe(try XCTUnwrap(LoomReadRequest(.webAppTabs, ["other"])), call, backend) { _ in })
        XCTAssertNil(browser.session.observe(try XCTUnwrap(LoomReadRequest(.webAppFind, ["other"])), call, backend) { _ in })
        var tabsValue: Value?, findValue: Value?
        let stopTabs = try XCTUnwrap(browser.session.observe(try XCTUnwrap(LoomReadRequest(.webAppTabs, [.string(browser.session.sessionKey)])), call, backend) { tabsValue = $0.value })
        let stopFind = try XCTUnwrap(browser.session.observe(try XCTUnwrap(LoomReadRequest(.webAppFind, [.string(browser.session.sessionKey)])), call, backend) { findValue = $0.value })
        defer { stopTabs(); stopFind() }
        if case let .record(fields)? = tabsValue { XCTAssertEqual(fields["tabs"]?.asList?.count, 1) } else { XCTFail("Expected tabs record") }
        if case let .record(fields)? = findValue { XCTAssertEqual(fields["status"], .string("idle")) } else { XCTFail("Expected find record") }
    }
}
