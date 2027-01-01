#if os(macOS)
import AppKit
#else
import Foundation
#endif
import UITestSupport
import XCTest
import LoomCore
import FoundationUtils; import TelegramTheme; import Colors
import LoomUI; import PlatformServices
@testable import HostedRows

private final class RecordingOwner: HostedRowOwner {
    var width: CGFloat = 0
    var reloads: [AnyHashable] = []
    var notes: [AnyHashable] = []
    var views: [AnyHashable: HostedRowView] = [:]

    var rowOwnerWidth: CGFloat { width }
    func rowOwnerReload(_ item: HostedRowItem, animated: Bool, presentAsNew: Bool) {
        reloads.append(item.stableId)
    }
    func rowOwnerNoteHeight(of item: HostedRowItem, animated: Bool) {
        notes.append(item.stableId)
    }
    func rowOwnerView(for item: HostedRowItem, makeIfNecessary: Bool) -> HostedRowView? {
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

private final class FlatRowItem: HostedRowItem {
    override var accessibilityLabel: String? { "Row" }
    var actions: [PlatformAccessibilityAction] = []
    override var accessibilityCustomActions: [PlatformAccessibilityAction]? { actions }
    override var accessibilityIncludesChildren: Bool { false }
}

private final class ChevronRowItem: HostedRowItem {
    override var accessibilityLabel: String? { "Message Fee" }
    override var accessibilityValue: String? { "You receive 85%. Change Fee >" }
}

final class HostedRowsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestTheme.scaledOnce
    }

    func testWidthFollowsTheOwnerThenTheLastMeasuredWidth() {
        let item = HostedRowItem(CGSize(width: 320, height: 0), stableId: 1)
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

    func testOwnerAnswersViews() throws {
        let owner = RecordingOwner()
        let item = HostedRowItem(CGSize(width: 300, height: 0), stableId: "row")
        item.owner = owner
        let view = try XCTUnwrap(HostedRowView(frame: .zero))
        owner.views["row"] = view
        XCTAssertTrue(item.view === view)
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

    #if os(macOS)
    func testRowsDrawNoBackingStore() throws {
        let row = try XCTUnwrap(HostedRowView(frame: CGRect(x: 0, y: 0, width: 280, height: 44)))
        row.view.display()
        XCTAssertNil(row.view.layer?.contents)
    }
    #endif

    func testViewTakesItsItemAndPaintsItsBackground() throws {
        let row = try XCTUnwrap(HostedRowView(frame: CGRect(x: 0, y: 0, width: 200, height: 40)))
        let item = PressRowItem(.zero, stableId: 1)
        row.set(item: item)
        XCTAssertTrue(row.item === item)
        XCTAssertEqual(item.accessibilitySpokenLabel, "Row")
        XCTAssertTrue(item.hostsRowView)
        XCTAssertEqual(row.view.runtime.value(of: "fill")?.asString, item.backdorColor.loomSRGBHex)
    }

    #if os(macOS)
    func testTheRowSpeaksForItsItem() throws {
        let accessibilityWasEnabled = Platform.accessibilityTreeEnabled
        Platform.accessibilityTreeEnabled = true
        defer { Platform.accessibilityTreeEnabled = accessibilityWasEnabled }
        let row = try XCTUnwrap(HostedRowView(frame: CGRect(x: 0, y: 0, width: 300, height: 60)))
        let item = FlatRowItem(CGSize(width: 300, height: 60), stableId: 1)
        var performed = 0
        item.actions = [PlatformAccessibilityAction("privacy notes") { performed += 1; return true }]
        row.set(item: item)
        row.view.updateNow()
        let spoken = try XCTUnwrap(row.view.accessibilityChildren()?.first as? NSAccessibilityElement)
        XCTAssertTrue(spoken.isAccessibilityElement())
        XCTAssertEqual(spoken.accessibilityLabel(), "Row")
        XCTAssertEqual(spoken.accessibilityRole(), .group)
        XCTAssertEqual(spoken.accessibilityCustomActions()?.map(\.name), ["privacy notes"])
        XCTAssertEqual(spoken.accessibilityCustomActions()?.first?.handler?(), true)
        XCTAssertEqual(performed, 1)
    }
    #endif

    func testRowTextDropsItsTrailingChevron() {
        let item = ChevronRowItem(CGSize(width: 300, height: 40))
        XCTAssertEqual(item.accessibilitySpokenLabel, "Message Fee")
        XCTAssertEqual(item.accessibilitySpokenValue as? String, "You receive 85%. Change Fee")
    }
}
