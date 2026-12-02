import AppKit
import XCTest
import LoomNative
import TGUIKit
@testable import HostedRows

private final class RecordingOwner: HostedRowOwner {
    var width: CGFloat = 0
    var visible = NSMakeRange(0, 0)
    var rect = NSRect.zero
    var reloads: [AnyHashable] = []
    var notes: [AnyHashable] = []
    var views: [AnyHashable: HostedRowView] = [:]
    var made: [AnyHashable] = []

    var rowOwnerWidth: CGFloat { width }
    func rowOwnerVisibleRows() -> NSRange { visible }
    func rowOwnerRect(of item: HostedRowItem) -> NSRect { rect }
    func rowOwnerReload(_ item: HostedRowItem, animated: Bool, options: NSTableView.AnimationOptions, presentAsNew: Bool) {
        reloads.append(item.stableId)
    }
    func rowOwnerNoteHeight(of item: HostedRowItem, animated: Bool) {
        notes.append(item.stableId)
    }
    func rowOwnerView(for item: HostedRowItem, makeIfNecessary: Bool) -> HostedRowView? {
        if makeIfNecessary {
            made.append(item.stableId)
        }
        return views[item.stableId]
    }
}

private final class CountingItem: HostedRowItem {
    var ownerUpdates = 0
    override func ownerDidUpdate() {
        ownerUpdates += 1
    }
}

private final class PressRowItem: HostedRowItem {
    override var accessibilityLabel: String? { "Row" }
}

private final class ChevronRowItem: HostedRowItem {
    override var accessibilityLabel: String? { "Message Fee" }
    override var accessibilityValue: String? { "You receive 85%. Change Fee >" }
}

final class HostedRowsTests: XCTestCase {
    func testWidthFollowsTheOwnerThenTheLastMeasuredWidth() {
        let item = HostedRowItem(NSSize(width: 320, height: 0), stableId: 1)
        XCTAssertEqual(item.width, 320)
        item.makeSize(280)
        XCTAssertEqual(item.width, 280)
        let owner = RecordingOwner()
        owner.width = 500
        item.owner = owner
        XCTAssertEqual(item.width, 500)
        owner.width = 0
        XCTAssertEqual(item.width, 280)
    }

    func testOwnerAnswersGeometryVisibilityAndViews() {
        let owner = RecordingOwner()
        owner.visible = NSMakeRange(2, 3)
        owner.rect = NSMakeRect(0, 40, 300, 60)
        let item = HostedRowItem(NSSize(width: 300, height: 0), stableId: "row")
        XCTAssertEqual(item.frame, .zero)
        XCTAssertFalse(item.isVisible)
        item.owner = owner
        XCTAssertFalse(item.isVisible)
        item._index = 3
        XCTAssertTrue(item.isVisible)
        XCTAssertEqual(item.frame, owner.rect)
        let view = HostedRowView(frame: .zero)
        owner.views["row"] = view
        XCTAssertTrue(item.view === view)
        XCTAssertTrue(owner.made.isEmpty)
        XCTAssertTrue(item.viewNecessary === view)
        XCTAssertEqual(owner.made, ["row"])
    }

    func testRedrawAndHeightNotesReachTheOwnerOnlyForPlacedRows() {
        let owner = RecordingOwner()
        let item = HostedRowItem(.zero, stableId: 7)
        item.owner = owner
        item.redraw()
        item.noteHeightOfRow()
        XCTAssertTrue(owner.reloads.isEmpty)
        XCTAssertTrue(owner.notes.isEmpty)
        item._index = 0
        item.redraw(animated: true)
        item.noteHeightOfRow(animated: true)
        XCTAssertEqual(owner.reloads, [7])
        XCTAssertEqual(owner.notes, [7])
    }

    func testSettingTheOwnerNotifiesTheItem() {
        let item = CountingItem(.zero)
        let owner = RecordingOwner()
        item.owner = owner
        item.owner = nil
        XCTAssertEqual(item.ownerUpdates, 2)
    }

    func testItemsCompareByStableId() {
        XCTAssertEqual(HostedRowItem(.zero, stableId: 1), HostedRowItem(NSSize(width: 10, height: 10), stableId: 1))
        XCTAssertNotEqual(HostedRowItem(.zero, stableId: 1), HostedRowItem(.zero, stableId: 2))
    }

    func testViewTakesItsItem() {
        let view = HostedRowView(frame: NSMakeRect(0, 0, 200, 40))
        let item = PressRowItem(.zero, stableId: 1)
        view.set(item: item)
        XCTAssertTrue(view.item === item)
        XCTAssertEqual(item.accessibilitySpokenLabel, "Row")
        XCTAssertTrue(ObjectIdentifier(item.viewClass()) == ObjectIdentifier(HostedRowView.self))
    }

    func testRowTextDropsItsTrailingChevron() {
        let item = ChevronRowItem(NSMakeSize(300, 40))
        XCTAssertEqual(item.accessibilitySpokenLabel, "Message Fee")
        XCTAssertEqual(item.accessibilitySpokenValue as? String, "You receive 85%. Change Fee")
    }

    func testViewIsANativeAccessibilityRow() {
        let container = NSView(frame: NSMakeRect(0, 0, 200, 40))
        let view = HostedRowView(frame: container.bounds)
        container.addSubview(view)
        let row = view as NSView as? NativeAccessibilityRow
        XCTAssertNotNil(row)
        XCTAssertTrue((row?.accessibilityParentForContent as AnyObject?) === container)
    }

    func testNavigationLocksAndRestoresHostedRowContent() {
        let container = NSView(frame: NSMakeRect(0, 0, 200, 40))
        let row = HostedRowView(frame: container.bounds)
        let inner = View(frame: row.bounds)
        row.addSubview(inner)
        container.addSubview(row)
        container.disableHierarchyDynamicContent()
        XCTAssertTrue(row.isDynamicContentLocked)
        XCTAssertTrue(inner.isDynamicContentLocked)
        container.restoreHierarchyDynamicContent()
        XCTAssertFalse(row.isDynamicContentLocked)
        XCTAssertFalse(inner.isDynamicContentLocked)
    }

    func testOffsetMath() {
        let old = CGRect(x: 0, y: 100, width: 10, height: 50)
        let grown = CGRect(x: 0, y: 100, width: 10, height: 150)
        XCTAssertEqual(HostedRowResizeAnchor.offset(anchor: .top, oldRect: old, newRect: grown, offset: 0, viewport: 400, flipped: false, range: 0 ... 1000), 100)
        XCTAssertEqual(HostedRowResizeAnchor.offset(anchor: .bottom(oldHeight: 50, newHeight: 150), oldRect: old, newRect: grown, offset: 0, viewport: 400, flipped: false, range: 0 ... 1000), 0)
        XCTAssertEqual(HostedRowResizeAnchor.offset(anchor: .top, oldRect: old, newRect: grown, offset: 0, viewport: 400, flipped: false, range: 0 ... 40), 40)
        XCTAssertEqual(HostedRowResizeAnchor.offset(anchor: .bottom(oldHeight: 50, newHeight: 150), oldRect: old, newRect: grown, offset: 0, viewport: 400, flipped: true, range: 0 ... 1000), 100)
    }

    func testResolve() {
        XCTAssertEqual(HostedRowResizeAnchor.resolve(oldHeight: 200, newHeight: 380, click: 50, sticksToBottom: true), HostedRowResizeAnchor(from: 50, to: 50))
        XCTAssertEqual(HostedRowResizeAnchor.resolve(oldHeight: 200, newHeight: 120, click: 170, sticksToBottom: false), HostedRowResizeAnchor(from: 170, to: 90))
        XCTAssertEqual(HostedRowResizeAnchor.resolve(oldHeight: 200, newHeight: 400, click: 170, unchangedTop: 180, sticksToBottom: false), HostedRowResizeAnchor(from: 170, to: 170))
        XCTAssertEqual(HostedRowResizeAnchor.resolve(oldHeight: 200, newHeight: 400, click: 30, unchangedBottom: 180, sticksToBottom: false), HostedRowResizeAnchor(from: 30, to: 230))
        XCTAssertEqual(HostedRowResizeAnchor.resolve(oldHeight: 200, newHeight: 300, click: nil, sticksToBottom: true), .bottom(oldHeight: 200, newHeight: 300))
        XCTAssertEqual(HostedRowResizeAnchor.resolve(oldHeight: 200, newHeight: 300, click: nil, sticksToBottom: false), .top)
        XCTAssertEqual(HostedRowResizeAnchor.resolve(oldHeight: 200, newHeight: 300, click: nil, unchangedTop: 20, unchangedBottom: 150, sticksToBottom: false), .bottom(oldHeight: 200, newHeight: 300))
        XCTAssertEqual(HostedRowResizeAnchor.resolve(oldHeight: 200, newHeight: 300, click: nil, unchangedTop: 150, unchangedBottom: 20, sticksToBottom: false), .top)
        XCTAssertEqual(HostedRowResizeAnchor.resolve(oldHeight: 200, newHeight: 100, click: -20, sticksToBottom: false), HostedRowResizeAnchor(from: 0, to: 0))
        XCTAssertEqual(HostedRowResizeAnchor.resolve(oldHeight: 200, newHeight: 50, click: 260, sticksToBottom: false), HostedRowResizeAnchor(from: 200, to: 50))
    }

    func testPointerSnapsToExactEdgesWithinRounding() {
        XCTAssertEqual(HostedRowResizeAnchor.pointer(from: 90, to: 95.6, oldHeight: 120, newHeight: 126), HostedRowResizeAnchor(from: 90, to: 96))
        XCTAssertEqual(HostedRowResizeAnchor.pointer(from: 90, to: 90.4, oldHeight: 120, newHeight: 126), HostedRowResizeAnchor(from: 90, to: 90))
        XCTAssertEqual(HostedRowResizeAnchor.pointer(from: 90, to: 150, oldHeight: 120, newHeight: 320), HostedRowResizeAnchor(from: 90, to: 150))
    }

    func testInflightOffsetEasesTowardsZero() {
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: NSMakePoint(0, 40))
        XCTAssertEqual(HostedRowResizeAnchor.inflightOffset(animation, now: 0), 40)
        animation.beginTime = 10
        animation.duration = 1
        XCTAssertEqual(HostedRowResizeAnchor.inflightOffset(animation, now: 11), 0, accuracy: 0.001)
        XCTAssertEqual(HostedRowResizeAnchor.inflightOffset(nil, now: 11), 0)
    }
}
