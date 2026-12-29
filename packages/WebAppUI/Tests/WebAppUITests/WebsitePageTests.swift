#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import MiniAppSecurity
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import XCTest
@testable import WebAppUI

final class WebsitePageTests: WebPageTestCase {
    private var state = WebpageModalState()
    private var tokens: [String] = []
    private var page: WebpageModalPage?
    private var screen: LoomScreenController? { page?.controller as? LoomScreenController }
    private let states = MetaDisposable()
    private let start = URL(string: "tonsite://foundation.ton/docs")!

    override func setUp() {
        super.setUp()
        installPage()
        libraries.implementAction("messages.authorizeLink") { [unowned self] values, _ in tokens.append(values.last?.text ?? "") }
    }

    override func tearDown() {
        states.set(nil)
        page = nil
        super.tearDown()
    }

    @discardableResult private func open(store: PlatformWebStore = .shared) throws -> WebsiteSession {
        page = WebsitePage(context: context, url: start.absoluteString, browser: link(), store: { store })
        let session = try XCTUnwrap(page?.page as? WebsiteSession)
        states.set(session.externalState.start(next: { [unowned self] in state = $0 }))
        _ = screen?.view
        session.load()
        return session
    }

    private func command(_ name: String, _ argument: Value? = nil) { _ = screen?.handle(name, argument.map { [$0] } ?? []) }

    func testTheSiteIsSetUpAndLoadsOnce() throws {
        let store = PlatformWebStore.profile(UUID())
        let session = try open(store: store)
        session.load()
        XCTAssertEqual(view.setup.store, store)
        XCTAssertEqual(Array(view.setup.loaders.keys), ["tonsite"])
        XCTAssertEqual(view.setup.scripts, [PlatformWebScript(videoSource), PlatformWebScript(WebAppBridgeSecurity.loginProxySource)])
        XCTAssertFalse(view.setup.isTransparent)
        XCTAssertEqual(view.actions, [.background(theme.colors.listBackground), .load(PlatformWebRequest(start))])
    }

    func testTheScreenHandsALoginRequestToItsPage() throws {
        try openAccount()
        let session = try open()
        view.send(.message(PlatformWebMessage(body: ["eventName": "oauth_request", "url": "https://t.me/auth"], isMainFrame: true, origin: PlatformWebOrigin(scheme: "tonsite", host: "foundation.ton", port: nil))))
        XCTAssertNotNil(Mirror(reflecting: session).descendant("oauthRequestID") as? UUID)
    }

    func testTheTabFollowsAddressTitleAndHistory() throws {
        try open()
        view.serve()
        view.send(.title("Docs"))
        view.serve(URL(string: "tonsite://foundation.ton/next")!, isLink: true)
        view.send(.canGoBack(true))
        XCTAssertEqual([state.title, state.url], ["Docs", "tonsite://foundation.ton/next"])
        XCTAssertTrue(state.isBackButton)
        command("escape")
        XCTAssertEqual(view.actions.last, .back)
        command("reload")
        XCTAssertEqual(view.actions.last, .reload)
        command("stop")
        XCTAssertEqual(view.actions.last, .stop)
        final class Item: PlatformWebHistoryItem {}
        let items = [Item(), Item(), Item()]
        view.history = (Array(items[0 ... 1]), [items[2]])
        view.send(.finished)
        _ = screen?.handle("history", [.bool(false), .int(0)])
        XCTAssertEqual(view.actions.last, .go(-2))
        _ = screen?.handle("history", [.bool(true), .int(0)])
        XCTAssertEqual(view.actions.last, .go(1))
        _ = screen?.handle("history", [.bool(true), .int(5)])
        XCTAssertEqual(view.actions.last, .go(1))
    }

    func testOnlyAMissingPageShowsTheErrorScreen() throws {
        try open()
        view.host = window.contentView
        for (error, expected) in [(PlatformWebLoadError.hostNotFound, true), (.other, false), (.fileNotFound, true), (.cancelled, false), (.interrupted, true)] {
            view.send(.failed(error, isCommitted: false))
            XCTAssertEqual(state.error == .generic, expected, "\(error)")
        }
        view.send(.failed(.other, isCommitted: true))
        XCTAssertEqual(state.error, .generic)
        view.send(.committed(nil))
        XCTAssertNil(state.error)
        view.host = nil
        view.send(.failed(.other, isCommitted: false))
        XCTAssertEqual(state.error, .generic)
    }

    func testLinksFollowTheLinkRuleAndPopupsBecomeTabsOrLinks() throws {
        try open()
        XCTAssertEqual(decide(request("https://other.example", isLink: true)), true)
        lockdown([.links: .never])
        XCTAssertEqual(decide(request("https://other.example", isLink: true)), false)
        XCTAssertEqual(decide(request("https://other.example")), true)
        XCTAssertEqual(decide(request("https://other.example", isLink: true, target: .newWindow)), true)
        lockdown([.links: .ask])
        XCTAssertEqual(decide(request("https://other.example", isLink: true)), false)
        lockdown([:])
        view.send(.newWindow(URL(string: "https://other.example/popup")!))
        XCTAssertEqual(opened, ["https://other.example/popup"])
        XCTAssertEqual(webViews.views.count, 1)
        for question in [view.ask(false) { .confirm("?", $0) }.value, view.ask(false) { .decide(self.request("https://x.example"), $0) }.value == true ? false : nil] { XCTAssertEqual(question, false) }
        XCTAssertEqual(view.ask(.ask) { .capture(.camera, $0) }.value, .ask)
        XCTAssertNotNil(view.ask(nil) { .chooseFiles(multiple: false, folders: false, $0) }.value)
    }

    func testALoginRequestIsUsedOnceOnItsOwnPage() throws {
        let session = try open()
        view.serve()
        func ask(_ url: String?, isMainFrame: Bool = true) -> String? {
            let before = view.scripts.count
            var fields = ["eventName": "oauth_request"]
            fields["url"] = url
            view.send(.message(PlatformWebMessage(body: fields, isMainFrame: isMainFrame, origin: PlatformWebOrigin(scheme: "tonsite", host: "foundation.ton", port: nil))))
            return view.scripts.count > before ? view.scripts.last : nil
        }
        XCTAssertNil(ask("https://t.me/auth", isMainFrame: false))
        XCTAssertEqual(ask(String(repeating: "a", count: 65537))?.contains("oauth_supported"), true)
        XCTAssertEqual(tokens, [])
        XCTAssertEqual(ask("https://t.me/auth?bot=1")?.contains("oauth_supported"), true)
        let token = try XCTUnwrap(tokens.last)
        XCTAssertNil(session.consumeLogin("unknown"))
        let login = try XCTUnwrap(session.consumeLogin(token))
        XCTAssertEqual(login.url, "https://t.me/auth?bot=1")
        XCTAssertNil(session.consumeLogin(token))
        login.reply(.accepted(url: "https://t.me/ok"))
        XCTAssertEqual(view.scripts.last?.contains("oauth_result_confirmed"), true)
        _ = ask("https://t.me/auth?bot=2")
        let late = try XCTUnwrap(session.consumeLogin(XCTUnwrap(tokens.last))), scripts = view.scripts.count
        view.serve(URL(string: "tonsite://foundation.ton/other")!)
        late.reply(.accepted(url: "https://t.me/ok"))
        XCTAssertEqual(view.scripts.dropFirst(scripts).filter { $0.contains("oauth_result") }, [])
        _ = ask("https://t.me/auth?bot=3")
        view.serve(URL(string: "tonsite://foundation.ton/next")!)
        XCTAssertNil(session.consumeLogin(try XCTUnwrap(tokens.last)))
        _ = ask("https://t.me/auth?bot=4")
        session.reply("oauth_result_confirmed", url: "https://t.me/?a=\"</script>")
        XCTAssertEqual(view.scripts.last?.hasSuffix(#"receiveEvent("oauth_result_confirmed", {"result_url":"https:\/\/t.me\/?a=\"<\/script>"})"#), true)
    }

    func testALoginRequestNamesTheOriginOfThePageThatAsked() throws {
        let session = try open()
        view.serve()
        func ask(_ origin: PlatformWebOrigin?) throws -> String? {
            let (asked, replies) = (tokens.count, view.scripts.count)
            view.send(.message(PlatformWebMessage(body: ["eventName": "oauth_request", "url": "https://t.me/auth?bot=1"], isMainFrame: true, origin: origin)))
            guard tokens.count > asked else {
                XCTAssertEqual(view.scripts.count, replies)
                return nil
            }
            let login = try XCTUnwrap(session.consumeLogin(XCTUnwrap(tokens.last)))
            login.reply(.accepted(url: "https://t.me/ok"))
            XCTAssertEqual(view.scripts.count, replies + 2)
            XCTAssertTrue(view.scripts.suffix(2).allSatisfy { $0.hasPrefix("window.location.origin === \(WebAppBridgeSecurity.javaScriptString(login.origin ?? "")) && ") })
            return login.origin
        }
        _ = view.load(PlatformWebRequest(URL(string: "https://next.example/slow")!))
        XCTAssertEqual(view.url?.host, "next.example")
        for (scheme, host, port, origin) in [("tonsite", "foundation.ton", nil, "tonsite://foundation.ton"), ("tonsite", "foundation.ton", 81, "tonsite://foundation.ton:81"), ("https", "Shop.Example", nil, "https://shop.example"),
                                             ("TONSITE", "Foundation.TON", nil, "tonsite://foundation.ton"),
                                             ("https", "shop.example", 443, "https://shop.example"), ("http", "shop.example", 8080, "http://shop.example:8080"), ("file", "shop.example", nil, nil), ("tg", "resolve", nil, nil)] as [(String, String, Int?, String?)] {
            XCTAssertEqual(try ask(PlatformWebOrigin(scheme: scheme, host: host, port: port)), origin)
        }
        XCTAssertNil(try ask(nil))
    }

    func testClosingTheTabReleasesThePage() throws {
        weak var session: WebsiteSession?
        try autoreleasepool {
            session = try open()
            view.send(.window(window))
            states.set(nil)
            page = nil
        }
        XCTAssertNil(session)
        XCTAssertEqual(decide(request("https://other.example")), false)
        XCTAssertEqual(try window.pressEscape(), .invokeNext)
    }

    func testALocalFileMayReadItsFolder() throws {
        let file = URL(fileURLWithPath: "/tmp/page.html")
        page = WebsitePage(context: context, url: file.absoluteString, browser: link(), store: { .shared })
        try XCTUnwrap(page?.page as? WebsiteSession).load()
        XCTAssertEqual(view.actions.last, .loadFile(file))
    }

    func testTheProxyLoaderPassesTheAnswerOn() throws {
        final class Proxy: URLProtocol {
            override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "my-hsite-dton.magic.org" }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: ["X-Path": url.path]) else { return }
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data("gone".utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Proxy.self]
        let answered = expectation(description: "the proxy answered")
        var answer: PlatformWebResponse?
        let load = tonSiteLoader(proxyServerHost: "magic.org", session: URLSession(configuration: configuration))(try XCTUnwrap(URL(string: "tonsite://my-site.ton/page")), PlatformReply(fallback: .failure(URLError(.cancelled))) { answer = try? $0.get(); answered.fulfill() })
        wait(for: [answered], timeout: 10)
        XCTAssertEqual(answer?.status, 404)
        XCTAssertEqual(answer?.headers["X-Path"], "/page")
        XCTAssertEqual(answer?.body, Data("gone".utf8))
        withExtendedLifetime(load) {}
    }

    func testTheProxyLoaderRefusesAddressesWithoutAHost() {
        var failure: Error?
        let load = tonSiteLoader(proxyServerHost: "magic.org")(URL(string: "tonsite:page")!, PlatformReply(fallback: .failure(URLError(.cancelled))) { if case let .failure(error) = $0 { failure = error } })
        XCTAssertNil(load)
        XCTAssertEqual((failure as? URLError)?.code, .badURL)
    }
}
