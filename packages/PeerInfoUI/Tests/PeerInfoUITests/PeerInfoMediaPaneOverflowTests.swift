import HostedRows
import InputDataUI
import FoundationUtils; import Colors
import LoomUI
import XCTest
@testable import PeerInfoUI

final class PeerInfoMediaPaneOverflowTests: XCTestCase {
    private final class PaneBlock: PeerMediaProfileBlock {
        let screen: LoomScreenController
        var paneView: LoomHostedView { screen.view }
        var profileBlockFrame: NSRect = .zero
        var paneOwner: ObjectIdentifier?
        var headerOverflow: CGFloat? { didSet { paneView.clipsContent = headerOverflow == nil } }
        var profileBlockScreen: LoomScreenController { screen }
        init() throws {
            screen = try LoomScreenController(PeerInfoLoomPage.source, environment: testLightEnvironment())
            screen.loadViewIfNeeded()
        }
        func setAccessibilityHost(_ host: AnyObject?) {}
        var isProfileBlockVisible: Bool { false }
        func setProfileBlockVisible(_ visible: Bool) {}
        var profileSubtitle: ProfileMediaSubtitle { ProfileMediaSubtitle(text: "", size: nil, tabId: nil, tabIndex: nil) }
        var mainTable: LoomScreenController? { nil }
        var currentMainPage: ((LoomScreenController?, Bool, Bool) -> Void)?
        var unableToHide: Bool { false }
    }

    private func mountedPage(_ size: NSSize) -> (Window, PeerInfoLoomPage) {
        UITestBootstrap.install()
        let window = UITestBootstrap.window(size)
        let page = PeerInfoLoomPage(frame: NSRect(origin: .zero, size: size))
        page.attach(environment: testLightEnvironment(), account: NSObject())
        if let view = page.screen?.view { window.contentView?.addSubview(view) }
        return (window, page)
    }

    func testMountedPaneLetsItsHeaderOverflowDrawAboveThePane() throws {
        let size = NSMakeSize(480, 800)
        let (window, page) = mountedPage(size)
        defer { window.close() }
        let block = try PaneBlock()
        let pane = PeerMediaBlockRowItem(size, stableId: AnyHashable(2), controller: block, isVisible: true, viewType: .legacy)
        page.peerInfoMerge(peerInfoInsert([StubHostedRow(1, height: 300, width: 480), pane]))
        try XCTUnwrap(page.screen?.loomView).updateNow()
        XCTAssertEqual(block.headerOverflow, 64)
        let pageView = try XCTUnwrap(page.screen?.view)
        XCTAssertTrue(block.paneView.isDescendant(of: pageView))
        XCTAssertFalse(block.paneView.clipsContent)
        func top(_ view: LoomHostedView) -> CGFloat { view.convert(view.bounds, to: pageView).minY }
        let paneTop = top(block.paneView)
        XCTAssertEqual(paneTop, 300, accuracy: 0.5)
        let ancestors = sequence(first: block.paneView, next: { $0.superview }).prefix { $0 !== pageView }
        XCTAssertTrue(ancestors.allSatisfy { !$0.clipsContent || top($0) <= paneTop - 64 })
    }

    func testPinnedPaneStaysPinnedWhenARowAboveItChangesHeight() throws {
        let size = NSMakeSize(480, 800)
        let (window, page) = mountedPage(size)
        defer { window.close() }
        let block = try PaneBlock()
        let row = StubHostedRow(1, height: 300, width: 480)
        let pane = PeerMediaBlockRowItem(size, stableId: AnyHashable(2), controller: block, isVisible: true, viewType: .legacy)
        page.peerInfoMerge(peerInfoInsert([row, pane]))
        try XCTUnwrap(page.screen?.loomView).updateNow()
        func paneTop() -> CGFloat { page.rectOf(index: 1).minY - page.liveDocumentOffset.y }
        let inner = block.screen, wheel = try XCTUnwrap(wheelNotch.platformEvent)
        inner.set("rows", .list([.record(["id": .int(1), "media": .string("long"), "height": .int(3000)])]))
        inner.loomView?.updateNow()
        block.currentMainPage?(inner, false, false)
        XCTAssertEqual(page.screen?.pageExternalScroll?(wheel), false)
        page.peerInfoScroll(toY: 236)
        let before = inner.pageOffset.y
        XCTAssertEqual(page.screen?.pageExternalScroll?(wheel), true)
        XCTAssertGreaterThan(inner.pageOffset.y, before)
        XCTAssertEqual(paneTop(), 64, accuracy: 0.5)
        var seen: [CGFloat] = []
        page.addScroll(listener: TableScrollListener { _ in seen.append(paneTop()) })
        for height: CGFloat in [360, 280] {
            row.value = height
            page.rowOwnerNoteHeight(of: row, animated: false)
            XCTAssertEqual(paneTop(), 64, accuracy: 0.5, "note \(height)")
        }
        for height: CGFloat in [420, 310] {
            page.peerInfoMerge(PeerInfoTransition(deleted: [], inserted: [], updated: [(0, StubHostedRow(1, height: height, width: 480))]))
            XCTAssertEqual(paneTop(), 64, accuracy: 0.5, "merge \(height)")
        }
        XCTAssertTrue(!seen.isEmpty && seen.allSatisfy { abs($0 - 64) < 0.5 }, "\(seen)")
        page.peerInfoScroll(toY: 100)
        page.peerInfoMerge(PeerInfoTransition(deleted: [], inserted: [], updated: [(0, StubHostedRow(1, height: 400, width: 480))]))
        XCTAssertEqual(page.liveDocumentOffset.y, 100, accuracy: 0.5)
    }

    func testPageScrollsToItsTopAndToARow() throws {
        let (window, page) = mountedPage(NSMakeSize(480, 800))
        defer { window.close() }
        page.peerInfoMerge(peerInfoInsert([StubHostedRow(1, height: 300, width: 480), StubHostedRow(2, height: 400, width: 480), StubHostedRow(3, height: 1200, width: 480)]))
        try XCTUnwrap(page.screen?.loomView).updateNow()
        func top(_ id: Int, inset: CGFloat = 0) -> TableScrollState {
            .top(id: AnyHashable(id), innerId: nil, animated: false, focus: .init(focus: false), inset: inset)
        }
        page.peerInfoScroll(to: top(2)); XCTAssertEqual(page.liveDocumentOffset.y, 300, accuracy: 0.5)
        page.peerInfoScroll(to: top(2, inset: -64)); XCTAssertEqual(page.liveDocumentOffset.y, 236, accuracy: 0.5)
        var completed: Bool?
        page.peerInfoScroll(to: top(2), toVisible: true) { completed = $0 }
        XCTAssertEqual(completed, true); XCTAssertEqual(page.liveDocumentOffset.y, 236, accuracy: 0.5)
        page.peerInfoScroll(to: top(3), toVisible: true) { _ in }
        XCTAssertEqual(page.liveDocumentOffset.y, 700, accuracy: 0.5)
        page.peerInfoScroll(to: top(9), toVisible: false) { completed = $0 }
        XCTAssertEqual(completed, false); XCTAssertEqual(page.liveDocumentOffset.y, 700, accuracy: 0.5)
        page.peerInfoScroll(to: .up(false)); XCTAssertEqual(page.liveDocumentOffset.y, 0, accuracy: 0.5)
    }
}
