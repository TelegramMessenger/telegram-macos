import Foundation
import PlatformServices
import XCTest

final class WebEmbedTests: XCTestCase {
    private let browser = HeadlessWebViews(), video = "https://video.test/embed?id=1"
    private var navigations: [PlatformWebNavigation] = [], events: [[String]] = [], allows = true

    override func setUp() { browser.host = HeadlessHost() }

    private func open(url: String? = nil, html: String? = nil, site: String = "https://article.test/story?id=1", scrolls: Bool = true, restrict: @escaping (PlatformWebViewConfiguration) -> Void = { _ in }) -> PlatformWebEmbedPage? {
        Platform.headless(webViews: browser).webEmbed(PlatformWebEmbed(url: url, html: html, site: site, scrolls: scrolls, restrict: restrict, decide: { [unowned self] in
            navigations.append($0)
            $1(allows)
        }, receive: { [unowned self] in events.append([$0, $1]) }))
    }

    func testAnAddressOpensWithTheSiteOfTheArticleAsTheReferrer() throws {
        let embed = try XCTUnwrap(open(url: video)), page = try XCTUnwrap(browser.views.first)
        XCTAssertTrue(embed.host === page.host)
        XCTAssertEqual(page.setup.store, .shared)
        XCTAssertEqual(page.actions, [.load(PlatformWebRequest(try XCTUnwrap(URL(string: video)), referrer: "https://article.test"))])
        page.serve()
        XCTAssertEqual(navigations.map(\.url?.absoluteString), [video])
        XCTAssertEqual(navigations.map(\.isLink), [false])
    }

    func testMarkupWinsOverTheAddressAndKeepsItsText() throws {
        let html = "<p>Привет, 世界 &amp; \"quotes\"</p>"
        let embed = try XCTUnwrap(open(url: video, html: html)), address = try XCTUnwrap(browser.views.first?.url?.absoluteString)
        let start = "data:text/html;charset=utf-8;base64,"
        XCTAssertTrue(address.hasPrefix(start))
        XCTAssertEqual(Data(base64Encoded: String(address.dropFirst(start.count))).map { String(decoding: $0, as: UTF8.self) }, html)
        XCTAssertEqual(browser.views.first?.actions.count, 1)
        withExtendedLifetime(embed) {}
    }

    func testOnlyTheMainFrameSendsWholeEvents() throws {
        let embed = try XCTUnwrap(open(url: video)), page = try XCTUnwrap(browser.views.first)
        XCTAssertEqual(page.setup.messageName, "performAction")
        XCTAssertEqual(page.setup.scripts.map { $0.source.contains("TelegramWebviewProxy") }, [true])
        let event = ["eventName": "resize_frame", "eventData": "{\"height\":120}"]
        for (body, isMainFrame) in [(event, false), (["eventName": "resize_frame"], true), (["eventData": "1"], true), (event, true)] {
            XCTAssertEqual(events, [])
            page.send(.message(PlatformWebMessage(body: body, isMainFrame: isMainFrame, origin: nil)))
        }
        XCTAssertEqual(events, [["resize_frame", "{\"height\":120}"]])
        withExtendedLifetime(embed) {}
    }

    func testAClickedLinkIsReportedWithItsWindowAndCanBeRefused() throws {
        let host = HeadlessHost(), window = HeadlessWindow()
        browser.host = host
        let embed = try XCTUnwrap(open(url: video)), page = try XCTUnwrap(browser.views.first)
        page.serve()
        XCTAssertNil(navigations.last?.window)
        host.hostWindow = window
        allows = false
        page.serve(URL(string: "https://shop.test/"), isLink: true)
        XCTAssertEqual(navigations.last?.url?.absoluteString, "https://shop.test/")
        XCTAssertEqual(navigations.last?.isLink, true)
        XCTAssertTrue(navigations.last?.window === window)
        XCTAssertEqual(page.url?.absoluteString, video)
        withExtendedLifetime(embed) {}
    }

    func testThePageClosesWithItsEmbed() throws {
        var embed = open(url: video)
        let page = try XCTUnwrap(browser.views.first)
        XCTAssertFalse(page.isClosed)
        XCTAssertNotNil(embed)
        embed = nil
        XCTAssertEqual(page.actions.last, .close)
        page.serve(URL(string: video))
        XCTAssertTrue(navigations.isEmpty)
    }

    func testNothingOpensWithoutAPlaceToShowItOrInLockdown() {
        browser.opensLockedDownPages = false
        XCTAssertNil(open(url: video, restrict: { $0.enableLockdown(ephemeral: true) }))
        browser.host = nil
        XCTAssertNil(open(url: video))
        XCTAssertEqual(browser.views.map(\.actions), [[.close], [.close]])
    }

    func testTheEngineLearnsWhetherThePageScrolls() {
        final class Engine: PlatformWebViews {
            let views = HeadlessWebViews()
            var setups: [PlatformWebViewSetup] = []
            func makeView(_ setup: PlatformWebViewSetup, _ handler: @escaping (PlatformWebEvent) -> Void) -> PlatformWebView {
                setups.append(setup)
                return views.makeView(setup, handler)
            }
            func canLoad(scheme: String) -> Bool { true }
            func clearCache() {}
        }
        let engine = Engine()
        XCTAssertTrue(engine.opensLockedDownPages)
        for scrolls in [true, false] {
            _ = Platform.headless(webViews: engine).webEmbed(PlatformWebEmbed(url: video, html: nil, site: "", scrolls: scrolls, restrict: { _ in }, decide: { $1(true) }, receive: { _, _ in }))
        }
        XCTAssertEqual(engine.setups.map(\.scrollsVertically), [true, false])
        XCTAssertEqual(engine.setups.map(\.store), [.shared, .shared])
    }
}
