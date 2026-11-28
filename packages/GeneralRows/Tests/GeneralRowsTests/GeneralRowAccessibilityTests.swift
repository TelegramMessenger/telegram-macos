import XCTest
import AppKit
import TGUIKit
import TelegramTheme
import Localization
@testable import GeneralRows

final class GeneralRowAccessibilityTests: XCTestCase {
    private let width: CGFloat = 400
    private var windows: [NSWindow] = []

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    override func tearDown() {
        for window in windows {
            window.contentView = nil
            window.close()
        }
        windows.removeAll()
        super.tearDown()
    }

    private func makeRow(_ type: GeneralInteractedType, description: String? = nil, enabled: Bool = true, autoswitch: Bool = true, switchAction: (() -> Void)? = nil, action: @escaping () -> Void = {}) -> (GeneralInteractedRowItem, GeneralInteractedRowView) {
        let item = GeneralInteractedRowItem(NSMakeSize(width, 50), stableId: 0, name: "Notifications", description: description, type: type, viewType: .singleItem, action: action, enabled: enabled, autoswitch: autoswitch, switchAction: switchAction)
        _ = item.makeSize(width, oldWidth: 0)
        let row = GeneralInteractedRowView(frame: NSMakeRect(0, 0, width, item.height))
        row.set(item: item, animated: false)
        row.layout()
        let window = SnapshotWindow(contentRect: row.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = row
        windows.append(window)
        return (item, row)
    }

    func testNextRowIsOneLabeledButton() {
        let (_, row) = makeRow(.next)
        XCTAssertTrue(row.isAccessibilityElement())
        XCTAssertEqual(row.accessibilityRole(), .button)
        XCTAssertEqual(row.accessibilityLabel(), "Notifications")
        XCTAssertEqual(row.accessibilityChildren()?.count, 0)
        XCTAssertFalse(row.containerView.isAccessibilityElement())
        XCTAssertEqual(AccessibilityAudit.audit(row), [])
    }

    func testContextRowReadsItsValueAndDescription() {
        let (_, row) = makeRow(.context("Everybody"), description: "Who can see your phone number")
        XCTAssertEqual(row.accessibilityValue() as? String, "Everybody")
        XCTAssertEqual(row.accessibilityHelp(), "Who can see your phone number")
    }

    func testRowWithSeparateSwitchReadsItsStatusInTheValue() {
        let (item, row) = makeRow(.switchable(false), description: "Closed", switchAction: {})
        XCTAssertEqual(row.accessibilityRole(), .button)
        XCTAssertEqual(item.accessibilityValue, "\(strings().voiceOverCommonUnchecked), Closed")
        XCTAssertNil(item.accessibilityHelp)
        let (open, _) = makeRow(.switchable(true), switchAction: {})
        XCTAssertEqual(open.accessibilityValue, strings().voiceOverCommonChecked)
    }

    func testInteractiveTextLabelSkipsEmbeddedIconPlaceholders() {
        let text = NSMutableAttributedString(string: "🤡 Gift Stars to Friends")
        text.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: NSMakeRange(0, ("🤡" as NSString).length))
        let view = InteractiveTextView()
        view.set(text: TextViewLayout(text), context: nil)
        XCTAssertEqual(view.accessibilityDefaultLabel, "Gift Stars to Friends")
    }

    func testTextRowThatIsOneLinkIsThatLink() {
        var opened: [String] = []
        let executor = TextViewInteractions(processURL: { link in
            opened.append(link as? String ?? "")
        })
        let linkOnly = NSMutableAttributedString(string: "example.com")
        linkOnly.addAttribute(.link, value: "https://example.com", range: NSMakeRange(0, linkOnly.length))
        let item = GeneralTextRowItem(NSMakeSize(300, 40), text: linkOnly, linkExecutor: executor)
        XCTAssertEqual(item.accessibilityRole, .link)
        XCTAssertEqual(item.accessibilityLabel, "example.com")
        XCTAssertFalse(item.accessibilityIncludesChildren)
        XCTAssertTrue(item.accessibilityPerformPress())
        XCTAssertEqual(opened, ["https://example.com"])

        let sentence = NSMutableAttributedString(string: "Read more on example.com")
        sentence.addAttribute(.link, value: "https://example.com", range: NSMakeRange(13, 11))
        let mixed = GeneralTextRowItem(NSMakeSize(300, 40), text: sentence, linkExecutor: executor)
        XCTAssertNotEqual(mixed.accessibilityRole, .link)
        XCTAssertTrue(mixed.accessibilityIncludesChildren)
    }

    func testSwitchRowIsACheckboxThatToggles() {
        var calls = 0
        let (item, row) = makeRow(.switchable(false), action: { calls += 1 })
        XCTAssertEqual(row.accessibilityRole(), .checkBox)
        XCTAssertEqual(row.accessibilityValue() as? NSNumber, 0)
        XCTAssertTrue(row.accessibilityPerformPress())
        let deadline = Date().addingTimeInterval(2)
        while calls == 0 && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(item.accessibilityToggleState, true)
        XCTAssertEqual(row.accessibilityValue() as? NSNumber, 1)
        XCTAssertEqual(AccessibilityAudit.audit(row), [])
    }

    func testSelectableRowIsARadioButton() {
        let (_, row) = makeRow(.selectable(true))
        XCTAssertEqual(row.accessibilityRole(), .radioButton)
        XCTAssertEqual(row.accessibilityValue() as? NSNumber, 1)
    }

    func testDisabledRowIsReportedDisabled() {
        var calls = 0
        let (_, row) = makeRow(.next, enabled: false, action: { calls += 1 })
        XCTAssertFalse(row.isAccessibilityEnabled())
        _ = row.accessibilityPerformPress()
        XCTAssertEqual(calls, 0)
    }

    func testDirectSwitchActivationUpdatesTheRowAtRest() {
        var calls = 0
        let committed = expectation(description: "Switch settled")
        let (item, row) = makeRow(.switchable(false), action: {
            calls += 1
            committed.fulfill()
        })
        row.switchView?.performToggle()
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(item.accessibilityToggleState, false)
        wait(for: [committed], timeout: 2)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(item.accessibilityToggleState, true)
        XCTAssertEqual(row.accessibilityValue() as? NSNumber, 1)
    }

    func testDedicatedSwitchActionKeepsRowNavigationSeparate() {
        var navigations = 0
        let committed = expectation(description: "Dedicated switch settled")
        let (item, row) = makeRow(.switchable(false), switchAction: { committed.fulfill() }, action: { navigations += 1 })
        row.invokeAction(item)
        XCTAssertEqual(navigations, 1)
        XCTAssertEqual(row.switchView?.isOn, false)
        row.switchView?.performToggle()
        wait(for: [committed], timeout: 2)
        XCTAssertEqual(navigations, 1)
        XCTAssertEqual(row.switchView?.isOn, true)
    }

    func testOwnerControlledRowDoesNotCommitBeforeConfirmation() {
        let requested = expectation(description: "Owner change requested")
        let (item, row) = makeRow(.switchable(false), autoswitch: false, action: { requested.fulfill() })
        row.invokeAction(item)
        XCTAssertEqual(item.accessibilityToggleState, false)
        wait(for: [requested], timeout: 2)
        XCTAssertEqual(row.switchView?.isOn, false)
        XCTAssertEqual(item.accessibilityToggleState, false)
    }

    func testReusingARowCancelsTheOldAction() {
        var calls = 0
        let (item, row) = makeRow(.switchable(false), action: { calls += 1 })
        row.invokeAction(item)
        let replacement = GeneralInteractedRowItem(NSMakeSize(width, 50), stableId: 1, name: "Replacement", type: .switchable(false), viewType: .singleItem)
        row.set(item: replacement, animated: false)
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(row.switchView?.isOn, false)
    }

    func testSizeSliderIsNamedByItsHeaderAndSteps() {
        let table = TableView(frame: NSMakeRect(0, 0, width, 300))
        let window = SnapshotWindow(contentRect: table.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = table
        windows.append(window)
        var selected: [Int] = []
        let header = GeneralTextRowItem(NSMakeSize(width, 30), stableId: 0, text: "LIMIT BY TIME PERIOD", viewType: .textTopItem)
        let slider = SelectSizeRowItem(NSMakeSize(width, 70), stableId: 1, current: 2, sizes: [1, 2, 3], hasMarkers: false, titles: ["1h", "1d", "∞"], viewType: .singleItem, selectAction: { selected.append($0) })
        let unnamed = SelectSizeRowItem(NSMakeSize(width, 70), stableId: 2, current: 1, sizes: [1, 2], hasMarkers: false, titles: ["Small", "Large"], viewType: .singleItem, selectAction: { _ in })
        _ = table.addItem(item: header)
        _ = table.addItem(item: slider)
        _ = table.addItem(item: unnamed)
        table.layoutSubtreeIfNeeded()
        XCTAssertEqual(slider.accessibilityRole, .slider)
        XCTAssertEqual(slider.accessibilityLabel, "LIMIT BY TIME PERIOD")
        XCTAssertEqual(slider.accessibilityValue, "1d")
        XCTAssertEqual(unnamed.accessibilityLabel, "Small – Large")
        unnamed.accessibilityName = "Text Size"
        XCTAssertEqual(unnamed.accessibilityLabel, "Text Size")
        XCTAssertTrue(slider.accessibilityPerformIncrement())
        XCTAssertEqual(slider.accessibilityValue, "∞")
        XCTAssertFalse(slider.accessibilityPerformIncrement())
        XCTAssertTrue(slider.accessibilityPerformDecrement())
        XCTAssertTrue(slider.accessibilityPerformDecrement())
        XCTAssertEqual(slider.accessibilityValue, "1h")
        XCTAssertEqual(selected, [2, 1, 0])
        XCTAssertNil(slider.accessibilityCustomActions)
    }

    func testSameNamedRowsAreToldApartByTheirSectionHeaders() {
        let table = TableView(frame: NSMakeRect(0, 0, width, 400))
        let window = SnapshotWindow(contentRect: table.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = table
        windows.append(window)
        let firstHeader = GeneralTextRowItem(NSMakeSize(width, 30), stableId: 0, text: "UNMUTED CHATS", viewType: .textTopItem)
        let first = GeneralInteractedRowItem(NSMakeSize(width, 50), stableId: 1, name: "Always Keep Archived", type: .switchable(true), viewType: .singleItem)
        let secondHeader = GeneralTextRowItem(NSMakeSize(width, 30), stableId: 2, text: "CHATS FROM FOLDERS", viewType: .textTopItem)
        let second = GeneralInteractedRowItem(NSMakeSize(width, 50), stableId: 3, name: "Always Keep Archived", type: .switchable(false), viewType: .singleItem)
        let unique = GeneralInteractedRowItem(NSMakeSize(width, 50), stableId: 4, name: "Archive New Chats", type: .switchable(false), viewType: .singleItem)
        for item in [firstHeader, first, secondHeader, second, unique] {
            _ = table.addItem(item: item)
        }
        table.layoutSubtreeIfNeeded()
        XCTAssertEqual(first.accessibilityLabel, "Unmuted Chats, Always Keep Archived")
        XCTAssertEqual(second.accessibilityLabel, "Chats From Folders, Always Keep Archived")
        XCTAssertEqual(unique.accessibilityLabel, "Archive New Chats")
    }
}
