import AppKit
import LiteHTML
import XCTest
import WidgetSandbox
@testable import TwidgetRenderer

final class DeferredNativeWatchdogTests: XCTestCase {
    func testDeferredLayoutStartsItsWatchdogWhenItExecutes() {
        _ = NSApplication.shared
        let renderer = LiteHTMLWidgetRenderer(theme: "light", width: 320)
        defer { renderer.destroy() }
        var queued: [() -> Void] = []
        renderer.schedule = { queued.append($0) }
        renderer.load()
        let expired = expectation(description: "deferred layout expired")
        let unblock = DispatchSemaphore(value: 0)
        let watchdog = WidgetNativeWatchdog(timeout: 0.03) { expired.fulfill(); unblock.signal() }
        var entered = 0
        renderer.operationWatchdog = {
            entered += 1
            let finish = watchdog.begin()
            _ = unblock.wait(timeout: .now() + 1)
            return finish
        }
        renderer.setNeedsRender()
        XCTAssertFalse(queued.isEmpty)
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(entered, 0)
        queued.removeFirst()()
        XCTAssertGreaterThan(entered, 0)
        wait(for: [expired], timeout: 1)
        renderer.operationWatchdog = nil
    }

    func testDeferredTileDrawingStartsItsOwnWatchdog() throws {
        _ = NSApplication.shared
        let renderer = LiteHTMLWidgetRenderer(theme: "light", width: 320)
        defer { renderer.destroy() }
        let document = LHDocument(html: "<p>deferred raster</p>", css: nil)
        _ = document.layout(maxWidth: 320, preferredWidth: 320)
        renderer.documentView.document = document
        let expired = expectation(description: "deferred raster expired")
        let unblock = DispatchSemaphore(value: 0)
        let watchdog = WidgetNativeWatchdog(timeout: 0.03) { expired.fulfill(); unblock.signal() }
        renderer.operationWatchdog = {
            let finish = watchdog.begin()
            if !Thread.isMainThread { _ = unblock.wait(timeout: .now() + 1) }
            return finish
        }
        XCTAssertTrue(renderer.documentView.prepareTiles {})
        wait(for: [expired], timeout: 2)
        LiteHTMLWidgetRenderer.quiesceRaster()
        renderer.operationWatchdog = nil
    }
}
