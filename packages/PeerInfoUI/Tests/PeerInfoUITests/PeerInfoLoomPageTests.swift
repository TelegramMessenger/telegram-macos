import XCTest
import AppKit
import HostedRows
import InputDataUI
import LoomUI
import TGUIKit
@testable import PeerInfoUI

final class PeerInfoLoomPageTests: XCTestCase {
    private final class Row: HostedRowItem {
        var value: CGFloat

        init(_ id: Int, height: CGFloat) {
            value = height
            super.init(NSMakeSize(400, 0), stableId: AnyHashable(id))
        }

        override var height: CGFloat { value }
    }

    private func insert(_ rows: [Row]) -> PeerInfoTransition {
        PeerInfoTransition(deleted: [], inserted: rows.enumerated().map { ($0.offset, $0.element) }, updated: [])
    }

    func testOverlayFollowsProfileAppearanceAndReentry() throws {
        UITestBootstrap.install()
        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 600))
        let previousAppear = LoomScreenOverlayHooks.didAppear
        let previousDisappear = LoomScreenOverlayHooks.didDisappear
        defer {
            LoomScreenOverlayHooks.didAppear = previousAppear
            LoomScreenOverlayHooks.didDisappear = previousDisappear
        }
        var events: [String] = []
        LoomScreenOverlayHooks.didAppear = {
            XCTAssertTrue($0 === page.screen)
            events.append("appear")
        }
        LoomScreenOverlayHooks.didDisappear = {
            XCTAssertTrue($0 === page.screen)
            events.append("disappear")
        }
        page.attach(environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, account: NSObject())
        XCTAssertEqual(try XCTUnwrap(page.screen).screenId, "peer.info.page")
        XCTAssertTrue(events.isEmpty)
        page.setProfileVisible(true)
        page.setProfileVisible(true)
        page.setProfileVisible(false)
        page.setProfileVisible(false)
        page.setProfileVisible(true)
        XCTAssertEqual(events, ["appear", "disappear", "appear"])
    }

    func testMergeAdoptsItemsAndStacksTheirRects() {
        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 600))
        let rows = [Row(1, height: 300), Row(2, height: 96), Row(3, height: 504)]
        page.peerInfoMerge(insert(rows))

        XCTAssertTrue(rows.allSatisfy { $0.owner === page })
        XCTAssertEqual(rows.map(\.index), [0, 1, 2])
        XCTAssertTrue(rows.allSatisfy { $0.scrollHost === page })
        XCTAssertEqual(page.rectOf(item: rows[0]), NSMakeRect(0, 0, 400, 300))
        XCTAssertEqual(page.rectOf(item: rows[1]), NSMakeRect(0, 300, 400, 96))
        XCTAssertEqual(rows[2].frame, NSMakeRect(0, 396, 400, 504))
        XCTAssertTrue(page.item(stableId: AnyHashable(2)) === rows[1])
        XCTAssertTrue(page.lastItem === rows[2])
    }

    func testUpdateReplacesTheItemAndMovesTheRowsBelow() {
        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 600))
        let rows = [Row(1, height: 300), Row(2, height: 96), Row(3, height: 504)]
        page.peerInfoMerge(insert(rows))
        let updated = Row(2, height: 140)
        page.peerInfoMerge(PeerInfoTransition(deleted: [], inserted: [], updated: [(1, updated)]))

        XCTAssertNil(rows[1].owner)
        XCTAssertTrue(updated.owner === page)
        XCTAssertTrue(page.item(stableId: AnyHashable(2)) === updated)
        XCTAssertEqual(page.rectOf(item: rows[0]).minY, 0)
        XCTAssertEqual(page.rectOf(item: rows[2]).minY, 440)
    }

    func testHeightNoteMovesTheRowsBelow() {
        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 600))
        let rows = [Row(1, height: 300), Row(2, height: 96)]
        page.peerInfoMerge(insert(rows))
        rows[0].value = 360
        rows[0].noteHeightOfRow()

        XCTAssertEqual(page.rectOf(item: rows[1]).minY, 360)
    }

    private final class RecordingRowView: HostedRowView {
        var sets: [(item: HostedRowItem, animated: Bool)] = []

        override func set(item: HostedRowItem, animated: Bool = false) {
            super.set(item: item, animated: animated)
            sets.append((item, animated))
        }
    }

    func testHeightNoteSetsTheRowViewAgainLikeTheTable() {
        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 600))
        let rows = [Row(1, height: 300), Row(2, height: 96)]
        page.peerInfoMerge(insert(rows))
        let header = RecordingRowView(frame: NSMakeRect(0, 0, 400, 300))
        let below = RecordingRowView(frame: NSMakeRect(0, 0, 400, 96))
        header.set(item: rows[0])
        below.set(item: rows[1])
        page.register(header, media: PeerInfoLoomPage.media(1))
        page.register(below, media: PeerInfoLoomPage.media(2))
        XCTAssertTrue(page.rowOwnerView(for: rows[0], makeIfNecessary: false) === header)

        rows[0].value = 520
        rows[0].noteHeightOfRow(animated: true)
        XCTAssertEqual(header.sets.count, 2)
        XCTAssertTrue(header.sets.last?.item === rows[0])
        XCTAssertEqual(header.sets.last?.animated, true)
        XCTAssertEqual(below.sets.count, 1)
        XCTAssertEqual(page.rectOf(item: rows[1]).minY, 520)

        rows[0].value = 300
        rows[0].noteHeightOfRow(animated: false)
        XCTAssertEqual(header.sets.count, 3)
        XCTAssertEqual(header.sets.last?.animated, false)
        XCTAssertEqual(page.rectOf(item: rows[1]).minY, 300)

        let replaced = Row(1, height: 300)
        page.peerInfoMerge(PeerInfoTransition(deleted: [], inserted: [], updated: [(0, replaced)]))
        let count = header.sets.count
        replaced.value = 360
        replaced.noteHeightOfRow(animated: true)
        XCTAssertEqual(header.sets.count, count)
        XCTAssertEqual(page.rectOf(item: rows[1]).minY, 360)
    }

    func testDeleteReindexesAndReleasesTheItem() {
        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 600))
        let rows = [Row(1, height: 300), Row(2, height: 96), Row(3, height: 504)]
        page.peerInfoMerge(insert(rows))
        page.peerInfoMerge(PeerInfoTransition(deleted: [0], inserted: [], updated: []))

        XCTAssertNil(rows[0].owner)
        XCTAssertNil(page.item(stableId: AnyHashable(1)))
        XCTAssertEqual(rows[1].index, 0)
        XCTAssertEqual(rows[2].index, 1)
        XCTAssertEqual(page.rectOf(item: rows[2]), NSMakeRect(0, 96, 400, 504))
    }

    func testVisibleRowsAtTheTopOfTheViewport() {
        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 500))
        let rows = [Row(1, height: 300), Row(2, height: 96), Row(3, height: 504)]
        page.peerInfoMerge(insert(rows))

        XCTAssertEqual(page.rowOwnerVisibleRows(), NSMakeRange(0, 3))
        XCTAssertTrue(rows[2].isVisible)
        XCTAssertEqual(page.peerInfoViewportHeight, 500)
        XCTAssertEqual(page.documentOffset.y, 0)
    }

    func testScrollListenersHearMerges() {
        let page = PeerInfoLoomPage(frame: NSMakeRect(0, 0, 400, 500))
        var heard = 0
        let listener = TableScrollListener(dispatchWhenVisibleRangeUpdated: false) { _ in heard += 1 }
        page.addScroll(listener: listener)
        page.peerInfoMerge(insert([Row(1, height: 300)]))
        XCTAssertEqual(heard, 1)
        page.removeScroll(listener: listener)
        page.peerInfoMerge(insert([Row(2, height: 96)]))
        XCTAssertEqual(heard, 1)
    }
}
