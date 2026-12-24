import WebKit
import XCTest
@testable import PlatformMac

final class MacWebEmbedTests: XCTestCase {
    private final class Log {
        var restricted = 0
        var navigations: [PlatformWebNavigation] = []
        var messages: [[String]] = []
        var allows = true
    }

    private final class OuterScroll: NSScrollView {
        var wheels = 0
        override func scrollWheel(with event: NSEvent) { wheels += 1 }
    }

    private func make(_ log: Log, url: String? = nil, html: String?, scrolls: Bool = true, ephemeral: Bool = true) throws -> InstantPageWebView {
        let embed = PlatformWebEmbed(url: url, html: html, scrolls: scrolls, restrict: {
            $0.enableLockdown(ephemeral: ephemeral)
            log.restricted += 1
        }, decide: { navigation, answer in
            log.navigations.append(navigation)
            answer(log.allows)
        }, receive: { log.messages.append([$0, $1]) })
        return try XCTUnwrap(MacPlatform.makePlatformServices().webEmbed(embed) as? InstantPageWebView)
    }

    private func settle(_ seconds: TimeInterval = 15, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
    }

    func testRestrictionsApplyBeforeTheWebViewExists() throws {
        _ = NSApplication.shared
        let log = Log()
        let view = try make(log, html: "<p></p>")
        XCTAssertEqual(log.restricted, 1)
        XCTAssertFalse(view.configuration.websiteDataStore.isPersistent)
        if #available(macOS 13.0, *) { XCTAssertTrue(view.configuration.defaultWebpagePreferences.isLockdownModeEnabled) }
        XCTAssertTrue(view.configuration.processPool === WKWebViewConfiguration.sharingAppLifetimeProcessPool().processPool)
    }

    func testOnlyTheMainFrameSendsEvents() throws {
        _ = NSApplication.shared
        let log = Log()
        let view = try make(log, html: """
            <iframe srcdoc="<script>TelegramWebviewProxy.postEvent('resize_frame', '1')</script>" onload="
                window.webkit.messageHandlers.performAction.postMessage('text');
                TelegramWebviewProxy.postEvent('resize_frame', 2);
                TelegramWebviewProxy.postEvent('resize_frame', '3');"></iframe>
            """)
        settle { !log.messages.isEmpty }
        settle(0.3) { false }
        XCTAssertEqual(log.messages, [["resize_frame", "3"]])
        XCTAssertGreaterThanOrEqual(log.navigations.count, 2)
        XCTAssertFalse(log.navigations.contains { $0.isLink || $0.window != nil })
        withExtendedLifetime(view) {}
    }

    func testARefusedPageNeverLoads() throws {
        _ = NSApplication.shared
        let log = Log()
        log.allows = false
        let view = try make(log, html: "<script>TelegramWebviewProxy.postEvent('resize_frame', '1')</script>")
        settle { !log.navigations.isEmpty }
        settle(0.5) { false }
        XCTAssertEqual(log.navigations.count, 1)
        XCTAssertEqual(log.messages, [])
        withExtendedLifetime(view) {}
    }

    func testAClickedLinkIsReportedWithItsWindowAndCanBeRefused() throws {
        _ = NSApplication.shared
        let log = Log()
        let view = try make(log, html: "<a id='link' href='https://example.invalid/page'>link</a><script>TelegramWebviewProxy.postEvent('ready', '')</script>")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(view)
        settle { !log.messages.isEmpty }
        log.navigations.removeAll()
        log.allows = false
        view.evaluateJavaScript("document.getElementById('link').click()")
        settle { !log.navigations.isEmpty }
        XCTAssertEqual(log.navigations.map(\.isLink), [true])
        XCTAssertEqual(log.navigations.first?.url?.absoluteString, "https://example.invalid/page")
        XCTAssertTrue(log.navigations.first?.window === window)
    }

    func testAFixedEmbedLeavesVerticalScrollingToThePage() throws {
        _ = NSApplication.shared
        func outerWheels(scrolls: Bool, vertical: Int32, horizontal: Int32) throws -> Int {
            let outer = OuterScroll(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            let view = try make(Log(), html: "", scrolls: scrolls)
            outer.documentView = view
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: vertical, wheel2: horizontal, wheel3: 0))
            view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
            return outer.wheels
        }
        XCTAssertEqual(try outerWheels(scrolls: false, vertical: 10, horizontal: 0), 1)
        XCTAssertEqual(try outerWheels(scrolls: false, vertical: 10, horizontal: 10), 0)
        XCTAssertEqual(try outerWheels(scrolls: true, vertical: 10, horizontal: 0), 0)
    }

    func testTheWebViewReleasesItsPolicyWithItself() throws {
        _ = NSApplication.shared
        weak var view: InstantPageWebView?
        weak var log: Log?
        try autoreleasepool {
            let owned = Log()
            log = owned
            let loaded = try make(owned, html: "<script>TelegramWebviewProxy.postEvent('ready', '')</script>")
            view = loaded
            settle { !owned.messages.isEmpty }
            XCTAssertEqual(owned.messages, [["ready", ""]])
        }
        settle { view == nil && log == nil }
        XCTAssertNil(view)
        XCTAssertNil(log)
    }
}
