import AppKit
import XCTest
import LoomCore
import LoomAppKit; import FoundationUtils; import PlatformServices; import SwiftSignalKit; import TelegramTheme; import Colors
import LoomUI
@testable import LoomAppKit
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

private final class MenuRowItem: HostedRowItem {
    var menuLocations: [NSPoint] = []
    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        menuLocations.append(location)
        return .never()
    }
}

final class HostedRowsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        HostedRowsTestBootstrap.install()
    }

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

    func testOwnerAnswersViews() throws {
        let owner = RecordingOwner()
        let item = HostedRowItem(NSSize(width: 300, height: 0), stableId: "row")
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

    func testItemsCompareByStableId() {
        XCTAssertEqual(HostedRowItem(.zero, stableId: 1), HostedRowItem(NSSize(width: 10, height: 10), stableId: 1))
        XCTAssertNotEqual(HostedRowItem(.zero, stableId: 1), HostedRowItem(.zero, stableId: 2))
    }

    func testRepeatedFocusKeepsOneHighlightUntilCompletion() throws {
        let row = try XCTUnwrap(HostedRowView(frame: NSMakeRect(0, 0, 280, 44)))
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
        let row = try XCTUnwrap(HostedRowView(frame: NSMakeRect(0, 0, 280, 44)))
        row.view.display()
        XCTAssertNil(row.view.layer?.contents)
    }

    func testViewTakesItsItemAndPaintsItsBackground() throws {
        let row = try XCTUnwrap(HostedRowView(frame: NSMakeRect(0, 0, 200, 40)))
        let item = PressRowItem(.zero, stableId: 1)
        row.set(item: item)
        XCTAssertTrue(row.item === item)
        XCTAssertEqual(item.accessibilitySpokenLabel, "Row")
        XCTAssertTrue(item.hostsRowView)
        XCTAssertEqual(row.view.runtime.value(of: "fill")?.asString, item.backdorColor.loomSRGBHex)
    }

    func testTheRowSpeaksForItsItem() throws {
        let accessibilityWasEnabled = Platform.accessibilityTreeEnabled
        Platform.accessibilityTreeEnabled = true
        defer { Platform.accessibilityTreeEnabled = accessibilityWasEnabled }
        let row = try XCTUnwrap(HostedRowView(frame: NSMakeRect(0, 0, 300, 60)))
        let item = FlatRowItem(NSMakeSize(300, 60), stableId: 1)
        item.actions = [PlatformAccessibilityAction("privacy notes") { true }]
        row.set(item: item)
        XCTAssertTrue(row.isAccessibilityElement())
        XCTAssertTrue(row.view.isAccessibilityElement())
        XCTAssertEqual(row.view.accessibilityLabel(), "Row")
        XCTAssertEqual(row.view.accessibilityRole(), .group)
        XCTAssertEqual(row.view.accessibilityCustomActions()?.map(\.name), ["privacy notes"])
    }

    func testRowTextDropsItsTrailingChevron() {
        let item = ChevronRowItem(NSMakeSize(300, 40))
        XCTAssertEqual(item.accessibilitySpokenLabel, "Message Fee")
        XCTAssertEqual(item.accessibilitySpokenValue as? String, "You receive 85%. Change Fee")
    }

    func testAccessibilityShowMenuUsesPlatformInputAndRespectsDetachedState() throws {
        let previous = Platform.current
        let headless = Platform.headless()
        Platform.install(headless)
        defer { Platform.install(previous) }
        let input = try XCTUnwrap(headless.input as? HeadlessApplication)

        let window = NSWindow(contentRect: NSMakeRect(0, 0, 400, 300), styleMask: [.borderless], backing: .buffered, defer: false)
        let mounted = try XCTUnwrap(HostedRowView(frame: NSMakeRect(24, 36, 200, 40)))
        window.contentView?.addSubview(mounted.view)
        XCTAssertFalse(mounted.accessibilityPerformShowMenu())
        XCTAssertTrue(input.recordedPointerRequests.isEmpty)

        let mountedItem = MenuRowItem(NSMakeSize(200, 40), stableId: 1)
        mounted.set(item: mountedItem)
        let expectedPoint = mounted.view.convert(mounted.view.bounds.center, to: nil)
        XCTAssertNotEqual(expectedPoint, mounted.view.bounds.center)
        XCTAssertTrue(mounted.accessibilityPerformShowMenu())
        XCTAssertEqual(input.recordedPointerRequests.count, 1)
        let request = try XCTUnwrap(input.recordedPointerRequests.first)
        XCTAssertEqual(request.kind, .rightMouseDown)
        XCTAssertEqual(request.location, expectedPoint)
        XCTAssertTrue(request.window === window)
        XCTAssertEqual(mountedItem.menuLocations, [mounted.view.bounds.center])

        let detached = try XCTUnwrap(HostedRowView(frame: NSMakeRect(24, 36, 200, 40)))
        let detachedItem = MenuRowItem(NSMakeSize(200, 40), stableId: 2)
        detached.set(item: detachedItem)
        XCTAssertFalse(detached.accessibilityPerformShowMenu())
        XCTAssertEqual(input.recordedPointerRequests.count, 1)
        XCTAssertTrue(detachedItem.menuLocations.isEmpty)
    }
}
