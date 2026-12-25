#if os(macOS)
import AppKit
#else
import Foundation
#endif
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
        HostedRowsTestBootstrap.install()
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
    func testRepeatedFocusKeepsOneHighlightUntilCompletion() throws {
        let row = try XCTUnwrap(HostedRowView(frame: CGRect(x: 0, y: 0, width: 280, height: 44)))
        let layer = try XCTUnwrap(row.view.layer)
        let children = row.view.subviews
        row.focusAnimation(nil, text: nil)
        let highlight = try XCTUnwrap(layer.sublayers?.last)
        XCTAssertEqual(highlight.frame, row.view.bounds)
        XCTAssertEqual(highlight.opacity, 1)
        XCTAssertEqual(highlight.backgroundColor, presentation.colors.focusAnimationColor.cgColor)
        let first = try XCTUnwrap(highlight.animation(forKey: "loom.mirror.opacity") as? CAKeyframeAnimation)
        let values = (first.values ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
        XCTAssertTrue(first.autoreverses)
        XCTAssertEqual(first.duration, 0.5, accuracy: 1e-9)
        XCTAssertEqual(values.count, 31)
        XCTAssertEqual(values.first ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(values.last ?? 0, 0.5 * 0.9989, accuracy: 0.0005)
        XCTAssertFalse(first.isRemovedOnCompletion)
        row.focusAnimation(nil, text: nil)
        first.delegate?.animationDidStop?(first, finished: false)
        XCTAssertTrue(layer.sublayers?.last === highlight)
        XCTAssertEqual(row.view.subviews, children)
        let second = try XCTUnwrap(highlight.animation(forKey: "loom.mirror.opacity"))
        second.delegate?.animationDidStop?(second, finished: true)
        XCTAssertNil(highlight.superlayer)
    }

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
        item.actions = [PlatformAccessibilityAction("privacy notes") { true }]
        row.set(item: item)
        XCTAssertTrue(row.isAccessibilityElement())
        XCTAssertTrue(row.view.isAccessibilityElement())
        XCTAssertEqual(row.view.accessibilityLabel(), "Row")
        XCTAssertEqual(row.view.accessibilityRole(), .group)
        XCTAssertEqual(row.view.accessibilityCustomActions()?.map(\.name), ["privacy notes"])
    }
    #endif

    func testRowTextDropsItsTrailingChevron() {
        let item = ChevronRowItem(CGSize(width: 300, height: 40))
        XCTAssertEqual(item.accessibilitySpokenLabel, "Message Fee")
        XCTAssertEqual(item.accessibilitySpokenValue as? String, "You receive 85%. Change Fee")
    }
}
