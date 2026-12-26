import Foundation
import UITestSupport
import XCTest
import TelegramTheme
import LoomUI
import PlatformServices
import SwiftSignalKit
@testable import HostedRows

private final class SpokenItem: HostedRowItem {
    var label: String?
    var value: String?
    var role: PlatformAccessibilityRole?
    var toggle: Bool?
    var spacer = false

    override var accessibilityLabel: String? { label }
    override var accessibilityValue: String? { value }
    override var accessibilityRole: PlatformAccessibilityRole? { role }
    override var accessibilityToggleState: Bool? { toggle }
    override var accessibilityIsSpacer: Bool { spacer }
}

private final class OtherRowView {}

private final class OwnViewClassItem: HostedRowItem {
    override func viewClass() -> AnyClass { OtherRowView.self }
}

private final class SlowMenuItem: HostedRowItem {
    var disposals = 0

    override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        Signal { [weak self] _ in
            ActionDisposable { self?.disposals += 1 }
        }
    }
}

private final class ViewOwner: HostedRowOwner {
    var width: CGFloat = 0
    var view: HostedRowView?

    var rowOwnerWidth: CGFloat { width }
    func rowOwnerReload(_ item: HostedRowItem, animated: Bool, presentAsNew: Bool) {}
    func rowOwnerNoteHeight(of item: HostedRowItem, animated: Bool) {}
    func rowOwnerView(for item: HostedRowItem, makeIfNecessary: Bool) -> HostedRowView? { view }
}

final class HostedRowRulesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TestTheme.scaledOnce
    }

    private func spoken(label: String? = nil, value: String? = nil, role: PlatformAccessibilityRole? = nil, toggle: Bool? = nil) -> SpokenItem {
        let item = SpokenItem(.zero)
        (item.label, item.value, item.role, item.toggle) = (label, value, role, toggle)
        return item
    }

    func testASwitchRowSaysItsValueInTheLabel() {
        XCTAssertEqual(spoken(label: "Sounds", value: "Muted", role: .checkBox, toggle: false).accessibilitySpokenLabel, "Sounds, Muted")
        XCTAssertEqual(spoken(label: "Sounds", value: "Muted", role: .radioButton, toggle: true).accessibilitySpokenLabel, "Sounds, Muted")
        XCTAssertEqual(spoken(value: "Muted", role: .checkBox, toggle: false).accessibilitySpokenLabel, "Muted")
        XCTAssertEqual(spoken(label: "Sounds", value: "Muted").accessibilitySpokenLabel, "Sounds")
    }

    func testASwitchRowReportsItsStateAsTheValue() {
        XCTAssertEqual(spoken(label: "Sounds", value: "Muted", role: .checkBox, toggle: true).accessibilitySpokenValue as? NSNumber, 1)
        XCTAssertEqual(spoken(label: "Sounds", value: "Muted", role: .checkBox, toggle: false).accessibilitySpokenValue as? NSNumber, 0)
        XCTAssertEqual(spoken(label: "Sounds", value: "Muted", toggle: true).accessibilitySpokenValue as? String, "Muted")
        XCTAssertEqual(spoken(label: "Sounds", toggle: true).accessibilitySpokenValue as? NSNumber, 1)
        XCTAssertNil(spoken(label: "Sounds").accessibilitySpokenValue)
    }

    func testStaticTextGivesItsLabelAsTheValue() {
        XCTAssertEqual(spoken(label: "Version", role: .staticText).accessibilitySpokenValue as? String, "Version")
    }

    func testOnlySlidersAndSteppersCanBeAdjusted() {
        XCTAssertTrue(spoken(role: .slider).accessibilityIsAdjustable)
        XCTAssertTrue(spoken(role: .incrementor).accessibilityIsAdjustable)
        XCTAssertFalse(spoken(role: .checkBox).accessibilityIsAdjustable)
        XCTAssertFalse(spoken().accessibilityIsAdjustable)
    }

    func testARowWithoutALabelHasNoContent() {
        XCTAssertFalse(spoken(value: "Muted").accessibilityHasContent)
        XCTAssertTrue(spoken(label: "Sounds").accessibilityHasContent)
    }

    func testARowWithAViewClassOfItsOwnIsNotHosted() {
        XCTAssertTrue(HostedRowItem(.zero).hostsRowView)
        XCTAssertFalse(OwnViewClassItem(.zero).hostsRowView)
    }

    func testOffTheMainThreadARowKeepsItsMeasuredWidth() {
        let item = HostedRowItem(CGSize(width: 320, height: 0))
        item.makeSize(280)
        let owner = ViewOwner()
        owner.width = 500
        item.owner = owner
        XCTAssertEqual(item.width, 500)
        let measured = DispatchSemaphore(value: 0)
        var width: CGFloat = 0
        DispatchQueue.global().async {
            width = item.width
            measured.signal()
        }
        measured.wait()
        XCTAssertEqual(width, 280)
    }

    func testAResizeAnchorRunsFromTheOldHeightToTheNewOne() {
        XCTAssertEqual(HostedRowResizeAnchor.bottom(oldHeight: 40, newHeight: 96), HostedRowResizeAnchor(from: 40, to: 96))
        XCTAssertEqual(HostedRowResizeAnchor.top, HostedRowResizeAnchor(from: 0, to: 0))
    }

    func testTextCanBeSelectedOnlyWhileARowHasAView() throws {
        let item = HostedRowItem(.zero, stableId: 1)
        let owner = ViewOwner()
        item.owner = owner
        XCTAssertFalse(item.canMultiselectTextIn(.zero))
        owner.view = try XCTUnwrap(HostedRowView(frame: .zero))
        XCTAssertTrue(item.canMultiselectTextIn(.zero))
    }

    func testAMenuBeingLoadedIsDroppedWhenTheViewTakesAnotherRow() throws {
        let row = try XCTUnwrap(HostedRowView(frame: CGRect(x: 0, y: 0, width: 280, height: 44)))
        let first = SlowMenuItem(.zero, stableId: 1)
        row.set(item: first)
        row.showContextMenu(DesktopInputEvent(typeMask: 0, kind: .rightMouseDown, location: .zero))
        row.set(item: SlowMenuItem(.zero, stableId: 1))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(first.disposals, 0)
        row.set(item: SlowMenuItem(.zero, stableId: 2))
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(first.disposals, 1)
    }
}
