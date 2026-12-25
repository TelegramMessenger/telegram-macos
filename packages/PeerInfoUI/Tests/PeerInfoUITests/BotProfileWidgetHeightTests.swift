import Foundation
import HostedRows
import PlatformServices
import FoundationUtils
import Colors
import LoomUI
import SwiftSignalKit
import XCTest
@testable import PeerInfoUI

final class BotProfileWidgetHeightTests: XCTestCase {
    private final class Content {
        var height: CGFloat = 300
        private var handlers: [Int: () -> Void] = [:]
        private var next = 0
        private(set) var subscriptions = 0
        private(set) var removals = 0
        var observers: Int { handlers.count }
        func observe(_ handler: @escaping () -> Void) -> Disposable {
            next += 1; subscriptions += 1
            let id = next
            handlers[id] = handler
            return ActionDisposable { [weak self] in self?.handlers[id] = nil; self?.removals += 1 }
        }
        func change(to height: CGFloat) { self.height = height; handlers.values.forEach { $0() } }
    }

    private final class WidgetRow: HostedRowItem, PeerInfoBotProfileWidgetRow {
        let content: BotProfileWidgetHeight
        private(set) var refreshes = 0
        init(_ id: Int, source: Content) {
            content = BotProfileWidgetHeight(layout: { [weak source] _ in source?.height ?? 0 },
                                             observe: { [weak source] handler in source?.observe(handler) ?? EmptyDisposable })
            super.init(CGSize(width: 400, height: 0), stableId: AnyHashable(id))
        }
        override var height: CGFloat { max(content.value, 1) }
        override func ownerDidUpdate() { super.ownerDidUpdate(); if owner != nil { content.attach(self) } }
        override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
            let result = super.makeSize(width, oldWidth: oldWidth); content.measure(width: width); return result
        }
        func updateViewport(height: CGFloat) {}
        func mountWidget() -> LoomNativeControl? { nil }
        func refreshWidget() { refreshes += 1 }
        func adoptWidget(from previous: PeerInfoBotProfileWidgetRow) {}
    }

    func testContentHeightChangeRemeasuresTheRowAndRelaysOutThePage() {
        let page = PeerInfoLoomPage(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        let source = Content()
        let header = StubHostedRow(1, height: 200)
        let widget = WidgetRow(2, source: source)
        let footer = StubHostedRow(3, height: 96)
        page.peerInfoMerge(peerInfoInsert([header, widget, footer]))
        XCTAssertEqual(source.observers, 1)
        XCTAssertEqual(page.rectOf(item: widget), CGRect(x: 0, y: 200, width: 400, height: 300))
        XCTAssertEqual(page.rectOf(item: footer).minY, 500)

        var scrolls = 0
        page.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false) { _ in scrolls += 1 })
        source.change(to: 460)
        XCTAssertEqual(widget.height, 460)
        XCTAssertEqual(page.rectOf(item: widget), CGRect(x: 0, y: 200, width: 400, height: 460))
        XCTAssertEqual(page.rectOf(item: footer).minY, 660)
        XCTAssertEqual(page.rectOf(item: header), CGRect(x: 0, y: 0, width: 400, height: 200))
        XCTAssertEqual(widget.refreshes, 1)
        XCTAssertGreaterThan(scrolls, 0)

        source.change(to: 460.3)
        XCTAssertEqual(widget.refreshes, 1)
        XCTAssertEqual(page.rectOf(item: footer).minY, 660)
        source.change(to: 120)
        XCTAssertEqual(page.rectOf(item: footer).minY, 320)
        XCTAssertEqual(widget.refreshes, 2)
    }

    func testOnlyAnOwnedRowObservesAndReleasedRowStopsObserving() {
        let source = Content()
        let widget = WidgetRow(2, source: source)
        _ = widget.makeSize(400)
        XCTAssertEqual(source.observers, 0)
        source.change(to: 500)
        widget.content.contentDidChange()
        XCTAssertEqual(widget.height, 300)

        let page = PeerInfoLoomPage(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        let footer = StubHostedRow(3, height: 96)
        page.peerInfoMerge(peerInfoInsert([widget, footer]))
        page.peerInfoMerge(PeerInfoTransition(deleted: [], inserted: [], updated: [(0, widget)]))
        XCTAssertEqual([source.observers, source.subscriptions], [1, 1])
        XCTAssertEqual(page.rectOf(item: footer).minY, 500)

        page.peerInfoMerge(PeerInfoTransition(deleted: [0], inserted: [], updated: []))
        XCTAssertNil(widget.owner)
        source.change(to: 700)
        XCTAssertEqual(widget.height, 500)
        XCTAssertEqual(page.rectOf(item: footer).minY, 0)

        let releasedSource = Content()
        let releasedPage = PeerInfoLoomPage(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        autoreleasepool {
            let row = WidgetRow(2, source: releasedSource)
            releasedPage.peerInfoMerge(peerInfoInsert([row]))
            XCTAssertEqual(releasedSource.observers, 1)
            releasedPage.peerInfoMerge(PeerInfoTransition(deleted: [0], inserted: [], updated: []))
        }
        XCTAssertEqual([releasedSource.observers, releasedSource.removals], [0, 1])
        releasedSource.change(to: 900)
    }
}
