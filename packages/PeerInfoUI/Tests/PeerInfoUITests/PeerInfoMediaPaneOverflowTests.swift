import AppKit
import HostedRows
import InputDataUI
import LoomAppKit; import FoundationUtils; import Colors
import LoomUI
import XCTest
@testable import PeerInfoUI

final class PeerInfoMediaPaneOverflowTests: XCTestCase {
    private final class PaneBlock: PeerMediaProfileBlock {
        let screen: LoomScreenController
        var paneView: NSView { screen.view }
        var profileBlockFrame: NSRect = .zero
        var paneOwner: ObjectIdentifier?
        var headerOverflow: CGFloat? { didSet { paneView.layer?.masksToBounds = headerOverflow == nil } }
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

    private func topDown(_ view: NSView, in window: NSWindow) -> NSRect {
        let rect = view.convert(view.bounds, to: nil)
        return NSRect(x: rect.minX, y: (window.contentView?.bounds.height ?? 0) - rect.maxY, width: rect.width, height: rect.height)
    }

    private func mountedPage(_ size: NSSize) -> (NSWindow, PeerInfoLoomPage) {
        UITestBootstrap.install()
        let window = NSWindow(contentRect: NSRect(origin: NSMakePoint(-12000, -12000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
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
        XCTAssertEqual(block.paneView.layer?.masksToBounds, false)
        let paneTop = topDown(block.paneView, in: window).minY
        XCTAssertEqual(paneTop, 300, accuracy: 0.5)
        var visibleTop = -CGFloat.infinity
        var current: NSView? = block.paneView
        while let ancestor = current, ancestor !== pageView {
            if ancestor.layer?.masksToBounds == true || ancestor.layer?.mask != nil {
                visibleTop = max(visibleTop, topDown(ancestor, in: window).minY)
            }
            current = ancestor.superview
        }
        XCTAssertLessThanOrEqual(visibleTop, paneTop - 64)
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
