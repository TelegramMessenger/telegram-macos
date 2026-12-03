import XCTest
import AppKit
import HostedRows
import SwiftSignalKit
import TGUIKit
@testable import PeerInfoUI

final class BotProfileWidgetHeightTests: XCTestCase {
    private final class Content {
        var height: CGFloat = 300
        private var handlers: [Int: () -> Void] = [:]
        private var next = 0
        private(set) var subscriptions = 0
        private(set) var removals = 0

        var observers: Int {
            return handlers.count
        }

        func observe(_ handler: @escaping () -> Void) -> Disposable {
            next += 1
            subscriptions += 1
            let id = next
            handlers[id] = handler
            return ActionDisposable { [weak self] in
                self?.handlers[id] = nil
                self?.removals += 1
            }
        }

        func change(to height: CGFloat) {
            self.height = height
            handlers.values.forEach { $0() }
        }
    }

    private final class Row: HostedRowItem {
        let value: CGFloat

        init(_ id: Int, height: CGFloat) {
            value = height
            super.init(NSMakeSize(400, 0), stableId: AnyHashable(id))
        }

        override var height: CGFloat { value }
    }

    private final class WidgetRow: HostedRowItem {
        let content: BotProfileWidgetHeight

        init(_ id: Int, source: Content) {
            content = BotProfileWidgetHeight(layout: { [weak source] _ in
                return source?.height ?? 0
            }, observe: { [weak source] handler in
                return source?.observe(handler) ?? EmptyDisposable
            })
            super.init(NSMakeSize(400, 0), stableId: AnyHashable(id))
        }

        override var height: CGFloat {
            return max(content.value, 1)
        }

        override func ownerDidUpdate() {
            super.ownerDidUpdate()
            if owner != nil {
                content.attach(self)
            }
        }

        override func makeSize(_ width: CGFloat, oldWidth: CGFloat = 0) -> Bool {
            let result = super.makeSize(width, oldWidth: oldWidth)
            content.measure(width: width)
            return result
        }
    }

    private final class RecordingRowView: HostedRowView {
        var sets: [(item: HostedRowItem, animated: Bool)] = []

        override func set(item: HostedRowItem, animated: Bool = false) {
            super.set(item: item, animated: animated)
            sets.append((item, animated))
        }
    }

    private func insert(_ rows: [HostedRowItem]) -> PeerInfoTransition {
        PeerInfoTransition(deleted: [], inserted: rows.enumerated().map { ($0.offset, $0.element) }, updated: [])
    }

    func testContentHeightChangeRemeasuresTheRowAndRelaysOutThePage() {
        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 600))
        let source = Content()
        let header = Row(1, height: 200)
        let widget = WidgetRow(2, source: source)
        let footer = Row(3, height: 96)
        page.peerInfoMerge(insert([header, widget, footer]))
        XCTAssertEqual(source.observers, 1)
        XCTAssertEqual(page.rectOf(item: widget), NSMakeRect(0, 200, 400, 300))
        XCTAssertEqual(page.rectOf(item: footer).minY, 500)

        let view = RecordingRowView(frame: NSMakeRect(0, 0, 400, 300))
        view.set(item: widget)
        page.register(view, media: PeerInfoLoomPage.media(2))
        var scrolls = 0
        page.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false) { _ in
            scrolls += 1
        })

        source.change(to: 460)
        XCTAssertEqual(widget.height, 460)
        XCTAssertEqual(page.rectOf(item: widget), NSMakeRect(0, 200, 400, 460))
        XCTAssertEqual(page.rectOf(item: footer).minY, 660)
        XCTAssertEqual(page.rectOf(item: header), NSMakeRect(0, 0, 400, 200))
        XCTAssertEqual(view.sets.count, 2)
        XCTAssertTrue(view.sets.last?.item === widget)
        XCTAssertEqual(view.sets.last?.animated, false)
        XCTAssertGreaterThan(scrolls, 0)

        source.change(to: 460.3)
        XCTAssertEqual(view.sets.count, 2)
        XCTAssertEqual(page.rectOf(item: footer).minY, 660)

        source.change(to: 120)
        XCTAssertEqual(page.rectOf(item: footer).minY, 320)
        XCTAssertEqual(view.sets.count, 3)
    }

    func testOnlyAnOwnedRowObservesAndNotesItsHeight() {
        let source = Content()
        let widget = WidgetRow(2, source: source)
        _ = widget.makeSize(400)
        XCTAssertEqual(source.observers, 0)
        source.change(to: 500)
        widget.content.contentDidChange()
        XCTAssertEqual(widget.height, 300)

        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 600))
        let footer = Row(3, height: 96)
        page.peerInfoMerge(insert([widget, footer]))
        page.peerInfoMerge(PeerInfoTransition(deleted: [], inserted: [], updated: [(0, widget)]))
        XCTAssertEqual(source.observers, 1)
        XCTAssertEqual(source.subscriptions, 1)
        XCTAssertEqual(page.rectOf(item: footer).minY, 500)

        page.peerInfoMerge(PeerInfoTransition(deleted: [0], inserted: [], updated: []))
        XCTAssertNil(widget.owner)
        source.change(to: 700)
        XCTAssertEqual(widget.height, 500)
        XCTAssertEqual(page.rectOf(item: footer).minY, 0)
    }

    func testReleasedRowStopsObserving() {
        let source = Content()
        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 600))
        autoreleasepool {
            let widget = WidgetRow(2, source: source)
            page.peerInfoMerge(insert([widget]))
            XCTAssertEqual(source.observers, 1)
            page.peerInfoMerge(PeerInfoTransition(deleted: [0], inserted: [], updated: []))
        }
        XCTAssertEqual(source.observers, 0)
        XCTAssertEqual(source.removals, 1)
        source.change(to: 900)
    }
}
