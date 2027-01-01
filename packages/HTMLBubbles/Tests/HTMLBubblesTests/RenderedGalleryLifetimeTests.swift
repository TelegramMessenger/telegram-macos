import Cocoa
import TwidgetRenderer
import WidgetSandbox
import XCTest
@testable import HTMLBubbles

final class RenderedGalleryLifetimeTests: NovaTestCase {
    @MainActor
    func testRepeatedGalleryCloseReleasesRenderedHostsSnapshotsAndPendingPreparation() throws {
        let files = DemoFixtures.files
        let liveIndex = try XCTUnwrap(files.firstIndex { $0.name == "widget-sandbox/showcase/life/06-music-player.html" })
        let pendingIndex = try XCTUnwrap(files.firstIndex { $0.name == "widget-sandbox/showcase/commerce/02-product-configurator.html" })
        let appearance = HTMLBubbleAppearance(key: "gallery-lifetime", css: "", dark: false, incoming: true)
        let feed = HTMLTwidgetTableSpace.feed(for: .twidget)
        let liveBefore = feed.liveCount
        let snapshotsBefore = feed.snapshotBytes
        let preparedBefore = WidgetPreparer.outstandingCount
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 440, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        defer { window.close() }

        for cycle in 0..<10 {
            weak var live: WidgetHost?
            weak var renderer: LiteHTMLWidgetRenderer?
            weak var pending: WidgetPrepared?
            weak var pendingHost: WidgetHost?
            weak var pendingRenderer: LiteHTMLWidgetRenderer?
            weak var snapshot: AnyObject?
            var released: [DemoFixtures.Weak<HTMLBubbleState>] = []
            try autoreleasepool {
                let states = DemoFixtures.states(.twidget)
                released = states.map(DemoFixtures.Weak.init)
                let bubble = states[liveIndex].twidgetBubble(appearance: appearance, width: 440)
                let host = try XCTUnwrap(bubble.ensureHost())
                live = host
                renderer = try XCTUnwrap(host.rendererObject as? LiteHTMLWidgetRenderer)
                host.view.frame = window.contentView!.bounds
                window.contentView?.addSubview(host.view)
                defer { host.view.removeFromSuperview() }
                pump(10) { host.diagnostics.loaded && bubble.hostHasContent }
                XCTAssertTrue(host.diagnostics.loaded)
                XCTAssertTrue(bubble.hostHasContent)
                XCTAssertNil(host.diagnostics.dead)
                pump(2) {
                    bubble.takeSnapshot()
                    return bubble.snapshot != nil
                }
                snapshot = try XCTUnwrap(bubble.snapshot)
                XCTAssertGreaterThan(feed.snapshotBytes, snapshotsBefore)

                var prepared: WidgetPrepared?
                pump(5) {
                    prepared = states[pendingIndex].startTwidgetPrepare(appearance: appearance, width: 440)
                    return prepared != nil
                }
                let preparation = try XCTUnwrap(prepared)
                pending = preparation
                pendingHost = preparation.host
                pendingRenderer = try XCTUnwrap(preparation.host.rendererObject as? LiteHTMLWidgetRenderer)
                XCTAssertGreaterThan(WidgetPreparer.outstandingCount, preparedBefore)
            }
            pump(10) {
                live == nil && renderer == nil && pending == nil && pendingHost == nil && pendingRenderer == nil && snapshot == nil && released.allSatisfy { $0.value == nil }
            }
            XCTAssertTrue(released.allSatisfy { $0.value == nil }, "cycle \(cycle)")
            XCTAssertNil(live, "cycle \(cycle)")
            XCTAssertNil(renderer, "cycle \(cycle)")
            XCTAssertNil(pending, "cycle \(cycle)")
            XCTAssertNil(pendingHost, "cycle \(cycle)")
            XCTAssertNil(pendingRenderer, "cycle \(cycle)")
            XCTAssertNil(snapshot, "cycle \(cycle)")
            XCTAssertEqual(feed.liveCount, liveBefore)
            XCTAssertEqual(feed.snapshotBytes, snapshotsBefore)
            XCTAssertEqual(WidgetPreparer.outstandingCount, preparedBefore)
        }
    }
}
