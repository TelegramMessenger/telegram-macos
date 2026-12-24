import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsWebEmbedTests: XCTestCase {
    private final class Window: PlatformWindow {
        let frame = CGRect.zero, isKeyWindow = true, canBecomeKey = true, windowNumber = 1, backingScaleFactor: CGFloat = 1
        let visibleScreenFrame: CGRect? = nil, contentHost: PlatformHost? = nil, pointerLocation = CGPoint.zero, isExposed = true, isFullScreen = false
        var isMovable = true
        func hasFocus(in host: PlatformHost) -> Bool { false }
        func orderFrontRegardless() {}
        func setCaptureExclusion(_ rect: CGRect?) -> Bool { false }
        func convertToScreen(_ rect: CGRect) -> CGRect { rect }
        func convertFromScreen(_ rect: CGRect) -> CGRect { rect }
        func host(at point: CGPoint) -> PlatformHost? { nil }
        func replaceEditedText(of field: AnyObject, with text: String) {}
        func setTitle(_ title: String) {}
    }

    private final class PageHost: PlatformHost {
        var frame = CGRect.zero, isHidden = false, alphaValue: CGFloat = 1, hostWindow: PlatformWindow?
        var bounds: CGRect { frame }
        var exposedBounds: CGRect { frame }
        let isConcealed = false, isFlipped = true, parentHost: PlatformHost? = nil, subhosts: [PlatformHost] = []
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
        var calls: [String] = [], answer: String? = "{}"

        init(_ options: WindowsWebOptions, _ client: WindowsWebPageClient, _ host: PlatformHost?) { (self.options, self.client, self.host) = (options, client, host) }

        func navigate(to url: String) { calls.append("navigate \(url)") }
        func reload() {}
        func stop() {}
        func setBackground(_ color: PlatformColor) {}
        func close() { calls.append("close") }

        func call(_ method: String, _ parameters: String, completion: @escaping (String?) -> Void) {
            let values = (try? JSONSerialization.jsonObject(with: Data(parameters.utf8))) as? [String: String] ?? [:]
            calls.append(([method] + values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }).joined(separator: " "))
            completion(answer)
        }

        func start(_ url: String, isUserInitiated: Bool = false) -> Bool {
            client?.allows(WindowsWebNavigation(id: 1, url: url, isUserInitiated: isUserInitiated)) ?? false
        }

        func post(_ fields: String, isMainFrame: Bool = true) {
            client?.receive(.message("{\"origin\":\"https://video.test\",\"fields\":\(fields)}", source: "https://video.test/embed", isMainFrame: isMainFrame))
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

    private let browser = Browser(), video = "https://video.test/embed?id=1"
    private var navigations: [PlatformWebNavigation] = [], events: [[String]] = [], answers: [(Bool) -> Void] = []
    private var allows: Bool? = true

    private func open(url: String? = nil, html: String? = nil, scrolls: Bool = true, restrict: @escaping (PlatformWebViewConfiguration) -> Void = { _ in }) -> PlatformWebEmbedPage? {
        Platform.headless(webViews: WindowsWebViews(host: browser)).webEmbed(PlatformWebEmbed(url: url, html: html, scrolls: scrolls, restrict: restrict, decide: { [unowned self] in
            navigations.append($0)
            if let allows { $1(allows) } else { answers.append($1) }
        }, receive: { [unowned self] in events.append([$0, $1]) }))
    }

    func testAnAddressOpensWithItsSiteAsTheReferrer() throws {
        let embed = try XCTUnwrap(open(url: video)), page = try XCTUnwrap(browser.pages.first)
        XCTAssertTrue(embed.host === page.host)
        XCTAssertFalse(page.options.isPrivate)
        XCTAssertEqual(page.calls, ["Page.navigate referrer=https://video.test url=\(video)"])
        XCTAssertTrue(page.start(video))
        XCTAssertEqual(navigations.map(\.url?.absoluteString), [video])
        XCTAssertEqual(navigations.map(\.isLink), [false])
    }

    func testAnEngineThatCannotSendAReferrerStillOpensTheAddress() throws {
        let views = WindowsWebViews(host: browser), view = views.makeView(PlatformWebViewSetup(messageName: "app")) { _ in }
        let page = try XCTUnwrap(browser.pages.first)
        page.answer = nil
        view.load(PlatformWebRequest(try XCTUnwrap(URL(string: video)), referrer: "https://video.test"))
        XCTAssertEqual(page.calls, ["Page.navigate referrer=https://video.test url=\(video)", "navigate \(video)"])
        view.close()
    }

    func testALateAnswerKeepsTheReferrer() throws {
        allows = nil
        let embed = try XCTUnwrap(open(url: video)), page = try XCTUnwrap(browser.pages.first)
        XCTAssertFalse(page.start(video))
        answers.first?(true)
        XCTAssertEqual(page.calls, Array(repeating: "Page.navigate referrer=https://video.test url=\(video)", count: 2))
        XCTAssertTrue(page.start(video))
        XCTAssertEqual(navigations.count, 1)
        withExtendedLifetime(embed) {}
    }

    func testMarkupWinsOverTheAddressAndKeepsItsText() throws {
        let html = "<p>Привет, 世界 &amp; \"quotes\"</p>"
        let embed = try XCTUnwrap(open(url: video, html: html)), call = try XCTUnwrap(browser.pages.first?.calls.first)
        let start = "navigate data:text/html;charset=utf-8;base64,"
        XCTAssertTrue(call.hasPrefix(start))
        XCTAssertEqual(Data(base64Encoded: String(call.dropFirst(start.count))).map { String(decoding: $0, as: UTF8.self) }, html)
        XCTAssertEqual(browser.pages.first?.calls.count, 1)
        withExtendedLifetime(embed) {}
    }

    func testOnlyTheMainFrameSendsWholeEvents() throws {
        let embed = try XCTUnwrap(open(url: video)), page = try XCTUnwrap(browser.pages.first)
        XCTAssertEqual(page.options.scripts.count, 2)
        XCTAssertTrue(page.options.scripts[0].contains("\"performAction\""))
        XCTAssertTrue(page.options.scripts[1].contains("TelegramWebviewProxy"))
        let event = #"{"eventName":"resize_frame","eventData":"{\"height\":120}"}"#
        page.post(event, isMainFrame: false)
        page.post(#"{"eventName":"resize_frame"}"#)
        page.post(#"{"eventData":"1"}"#)
        XCTAssertEqual(events, [])
        page.post(event)
        XCTAssertEqual(events, [["resize_frame", #"{"height":120}"#]])
        withExtendedLifetime(embed) {}
    }

    func testAClickedLinkIsReportedWithItsWindowAndCanBeRefused() throws {
        let host = PageHost(), window = Window()
        browser.host = host
        let embed = try XCTUnwrap(open(url: video)), page = try XCTUnwrap(browser.pages.first)
        XCTAssertTrue(page.start(video))
        XCTAssertNil(navigations.last?.window)
        host.hostWindow = window
        allows = false
        XCTAssertFalse(page.start("https://shop.test/", isUserInitiated: true))
        XCTAssertEqual(navigations.last?.url?.absoluteString, "https://shop.test/")
        XCTAssertEqual(navigations.last?.isLink, true)
        XCTAssertTrue(navigations.last?.window === window)
        withExtendedLifetime(embed) {}
    }

    func testThePageClosesWithItsEmbed() throws {
        var embed = open(url: video)
        let page = try XCTUnwrap(browser.pages.first)
        XCTAssertFalse(page.calls.contains("close"))
        XCTAssertNotNil(embed)
        embed = nil
        XCTAssertEqual(page.calls.last, "close")
        XCTAssertFalse(page.start(video))
        XCTAssertTrue(navigations.isEmpty)
    }

    func testNothingOpensWithoutAPlaceToShowItOrInLockdown() {
        XCTAssertNil(open(url: video, restrict: { $0.enableLockdown(ephemeral: true) }))
        XCTAssertTrue(browser.pages.isEmpty)
        browser.host = nil
        XCTAssertNil(open(url: video))
        XCTAssertEqual(browser.pages.map(\.calls), [["close"]])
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
        for scrolls in [true, false] {
            _ = Platform.headless(webViews: engine).webEmbed(PlatformWebEmbed(url: video, html: nil, scrolls: scrolls, restrict: { _ in }, decide: { $1(true) }, receive: { _, _ in }))
        }
        XCTAssertEqual(engine.setups.map(\.scrollsVertically), [true, false])
        XCTAssertEqual(engine.setups.map(\.store), [.shared, .shared])
    }
}
