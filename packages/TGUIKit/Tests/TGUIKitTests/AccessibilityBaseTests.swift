import XCTest
import AppKit
@testable import TGUIKit

private final class LabeledRowItem: TableRowItem {
    let title: String
    var pressed = false

    init(_ initialSize: NSSize, title: String, stableId: AnyHashable) {
        self.title = title
        super.init(initialSize, stableId: stableId)
    }

    override var accessibilityLabel: String? {
        return title
    }

    override var accessibilityValue: String? {
        return "value \(title)"
    }

    override func accessibilityPerformPress() -> Bool {
        pressed = true
        return true
    }
}

private final class CollapsedRowItem: TableRowItem {
    override var accessibilityLabel: String? {
        return "Program"
    }

    override var accessibilityIncludesChildren: Bool {
        return false
    }

    override func viewClass() -> AnyClass {
        return CollapsedRowView.self
    }
}

private final class CollapsedRowView: TableRowView {
    var events: [String] = []
    private let container = Control(frame: NSMakeRect(0, 0, 400, 60))
    private let info = ImageButton(frame: NSMakeRect(300, 10, 30, 30))
    private let toggle = SwitchView(frame: NSMakeRect(340, 20, 32, 20))

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(container)
        container.addSubview(info)
        container.addSubview(toggle)
        container.set(handler: { [weak self] _ in self?.events.append("open") }, for: .Click)
        info.setAccessibilityLabel("Info")
        info.set(handler: { [weak self] _ in self?.events.append("info") }, for: .Click)
    }

    required convenience init?(coder: NSCoder) {
        fatalError()
    }
}

private final class ToggleCollapsedRowItem: TableRowItem {
    override var accessibilityLabel: String? {
        return "Program"
    }

    override var accessibilityRole: NSAccessibility.Role? {
        return .checkBox
    }

    override var accessibilityToggleState: Bool? {
        return true
    }

    override var accessibilityIncludesChildren: Bool {
        return false
    }

    override func viewClass() -> AnyClass {
        return CollapsedRowView.self
    }
}

private final class SameNameRowItem: TableRowItem {
    let buttonWidth: CGFloat

    init(_ initialSize: NSSize, stableId: AnyHashable, buttonWidth: CGFloat) {
        self.buttonWidth = buttonWidth
        super.init(initialSize, stableId: stableId)
    }

    override var accessibilityLabel: String? {
        return "Clear Cache"
    }

    override var accessibilityIncludesChildren: Bool {
        return false
    }

    override func viewClass() -> AnyClass {
        return SameNameRowView.self
    }
}

private final class SameNameRowView: TableRowView {
    let button = TextButton()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(button)
        button.setAccessibilityLabel("Clear Cache")
        button.set(handler: { _ in }, for: .Click)
    }

    required convenience init?(coder: NSCoder) {
        fatalError()
    }

    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
        if let item = item as? SameNameRowItem {
            button.frame = NSMakeRect(0, 0, item.buttonWidth, 60)
        }
    }
}

private final class AdjustableRowItem: TableRowItem {
    var level = 0

    override var accessibilityLabel: String? {
        return "Level"
    }

    override var accessibilityValue: String? {
        return "\(level)"
    }

    override var accessibilityRole: NSAccessibility.Role? {
        return .slider
    }

    override func accessibilityPerformIncrement() -> Bool {
        level += 1
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        level -= 1
        return true
    }
}

final class AccessibilityBaseTests: XCTestCase {
    func testTextViewRejectsMissingAccessibilitySelector() {
        XCTAssertFalse(TextView().responds(to: nil))
    }

    private var window: NSWindow!

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
        window = NSWindow(contentRect: NSMakeRect(0, 0, 400, 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
    }

    override func tearDown() {
        TGUIKitAccessibility.isEnabled = true
        window.close()
        window = nil
        super.tearDown()
    }

    private func host(_ view: NSView) {
        window.contentView?.addSubview(view)
    }

    private func iconButton() -> ImageButton {
        let button = ImageButton()
        button.set(image: testImage(CGSize(width: 24, height: 24)), for: .Normal)
        _ = button.sizeToFit(.zero, NSMakeSize(24, 24), thatFit: true)
        return button
    }

    func testIconButtonWithoutLabelIsReported() {
        let button = iconButton()
        button.set(handler: { _ in }, for: .Click)
        host(button)
        XCTAssertTrue(button.isAccessibilityElement())
        XCTAssertEqual(button.accessibilityRole(), .button)
        XCTAssertEqual(AccessibilityAudit.audit(window).map(\.kind), [.unlabeledControl])
    }

    func testExplicitLabelAndTooltipLabelTheButton() {
        let labeled = iconButton()
        labeled.set(handler: { _ in }, for: .Click)
        labeled.setAccessibilityLabel("Send")
        let tooltipped = iconButton()
        tooltipped.set(handler: { _ in }, for: .Click)
        tooltipped.appTooltip = "Attach"
        host(labeled)
        host(tooltipped)
        XCTAssertEqual(labeled.accessibilityLabel(), "Send")
        XCTAssertEqual(tooltipped.accessibilityLabel(), "Attach")
        XCTAssertEqual(AccessibilityAudit.audit(window), [])
    }

    func testPressRunsClickHandlers() {
        let button = iconButton()
        button.setAccessibilityLabel("Send")
        var events: [String] = []
        button.set(handler: { _ in events.append("down") }, for: .Down)
        button.set(handler: { _ in events.append("single") }, for: .SingleClick)
        button.set(handler: { _ in events.append("click") }, for: .Click)
        host(button)
        XCTAssertTrue(button.accessibilityPerformPress())
        XCTAssertEqual(events, ["down", "single", "click"])
        button.isEnabled = false
        XCTAssertFalse(button.accessibilityPerformPress())
        XCTAssertFalse(button.isAccessibilityEnabled())
    }

    func testDecorativeControlIsHiddenAndNotReported() {
        let button = iconButton()
        button.set(handler: { _ in }, for: .Click)
        button.isAccessibilityDecorative = true
        host(button)
        XCTAssertFalse(button.isAccessibilityElement())
        XCTAssertEqual(AccessibilityAudit.audit(window), [])
    }

    func testTextButtonUsesItsTitle() {
        let button = TextButton()
        button.set(text: "Done", for: .Normal)
        button.set(font: .systemFont(ofSize: 13), for: .Normal)
        button.set(handler: { _ in }, for: .Click)
        _ = button.sizeToFit()
        host(button)
        XCTAssertEqual(button.accessibilityLabel(), "Done")
        XCTAssertEqual(AccessibilityAudit.audit(window), [])
        let children = AccessibilityAudit.elements(button).filter { $0 !== button }
        XCTAssertTrue(children.isEmpty, "the title is read by the button, not as separate text")
    }

    func testTextViewReadsItsText() {
        let text = TextView()
        let layout = TextViewLayout(.initialize(string: "Hello world", color: .black, font: .systemFont(ofSize: 13)))
        layout.measure(width: 200)
        text.update(layout)
        host(text)
        XCTAssertTrue(text.isAccessibilityElement())
        XCTAssertEqual(text.accessibilityRole(), .staticText)
        XCTAssertEqual(text.accessibilityValue() as? String, "Hello world")
        XCTAssertEqual(AccessibilityAudit.audit(window), [])
    }

    func testStaticTextOffersPressOnlyWhenInteractive() {
        let text = TextView()
        let layout = TextViewLayout(.initialize(string: "1 Media", color: .black, font: .systemFont(ofSize: 13)))
        layout.measure(width: 200)
        text.update(layout)
        host(text)
        text.userInteractionEnabled = false
        XCTAssertFalse(text.isAccessibilitySelectorAllowed(#selector(NSView.accessibilityPerformPress)))
        text.userInteractionEnabled = true
        XCTAssertTrue(text.isAccessibilitySelectorAllowed(#selector(NSView.accessibilityPerformPress)))
    }

    func testSensitiveTextIsHiddenWithoutVoiceOver() {
        let text = TextView()
        let layout = TextViewLayout(.initialize(string: "secret words", color: .black, font: .systemFont(ofSize: 13)))
        layout.measure(width: 200)
        text.update(layout)
        text.isAccessibilitySensitive = true
        host(text)
        if NSWorkspace.shared.isVoiceOverEnabled {
            XCTAssertEqual(text.accessibilityValue() as? String, "secret words")
        } else {
            XCTAssertNil(text.accessibilityValue())
            XCTAssertFalse(text.isAccessibilityElement())
        }
    }

    func testSwitchIsACheckboxAndPressToggles() {
        let switchView = SwitchView()
        switchView.setAccessibilityLabel("Notifications")
        host(switchView)
        XCTAssertEqual(switchView.accessibilityRole(), .checkBox)
        XCTAssertEqual(switchView.accessibilityValue() as? NSNumber, 0)
        let committed = expectation(description: "Switch settled")
        switchView.stateChanged = { committed.fulfill() }
        XCTAssertTrue(switchView.accessibilityPerformPress())
        XCTAssertEqual(switchView.accessibilityValue() as? NSNumber, 0)
        wait(for: [committed], timeout: 2)
        XCTAssertEqual(switchView.accessibilityValue() as? NSNumber, 1)
        XCTAssertEqual(AccessibilityAudit.audit(window), [])
    }

    func testImagesNeedADescriptionOrADecorativeMark() {
        let image = ImageView(frame: NSMakeRect(0, 0, 40, 40))
        image.image = testImage(CGSize(width: 40, height: 40))
        host(image)
        XCTAssertFalse(image.isAccessibilityElement())
        XCTAssertEqual(AccessibilityAudit.audit(window).map(\.kind), [.unlabeledImage])
        image.setAccessibilityLabel("Avatar")
        XCTAssertTrue(image.isAccessibilityElement())
        XCTAssertEqual(image.accessibilityRole(), .image)
        XCTAssertEqual(AccessibilityAudit.audit(window), [])
        image.setAccessibilityLabel(nil)
        image.isAccessibilityDecorative = true
        XCTAssertEqual(AccessibilityAudit.audit(window), [])
    }

    func testButtonImageIsNotReportedSeparately() {
        let button = iconButton()
        button.setAccessibilityLabel("Back")
        button.set(handler: { _ in }, for: .Click)
        host(button)
        XCTAssertEqual(AccessibilityAudit.audit(window), [])
    }

    func testTableIsAListOfLabeledRows() {
        let table = TableView(frame: NSMakeRect(0, 0, 400, 400))
        host(table)
        let items = (0 ..< 5).map { LabeledRowItem(NSMakeSize(400, 60), title: "Row \($0)", stableId: $0) }
        for item in items {
            _ = table.addItem(item: item)
        }
        table.layoutSubtreeIfNeeded()
        let list = table.tableView
        XCTAssertTrue(list.isAccessibilityElement())
        XCTAssertEqual(list.accessibilityRole(), .list)
        XCTAssertEqual(list.accessibilityColumnCount(), 0)
        XCTAssertNil(list.accessibilityCell(forColumn: 0, row: 0))
        let rows = list.accessibilityRowViews()
        XCTAssertEqual(rows.count, 5)
        XCTAssertEqual(rows.first?.accessibilityLabel(), "Row 0")
        XCTAssertEqual(rows.first?.accessibilityValue() as? String, "value Row 0")
        XCTAssertTrue(rows.first?.isAccessibilityElement() ?? false)
        XCTAssertTrue(rows[2].accessibilityPerformPress())
        XCTAssertTrue(items[2].pressed)
        let labels = AccessibilityAudit.elements(window.contentView!).compactMap { $0.accessibilityLabel() }
        XCTAssertTrue(labels.contains("Row 4"))
        XCTAssertEqual(AccessibilityAudit.audit(window), [])
    }

    func testSwitchOffRestoresTheOldDetachedTree() {
        let button = iconButton()
        button.setAccessibilityLabel("Send")
        button.set(handler: { _ in }, for: .Click)
        host(button)
        TGUIKitAccessibility.isEnabled = false
        XCTAssertFalse(button.isAccessibilityElement())
        XCTAssertNil(button.accessibilityParent())
    }
    func testContextMenuRowsAreMenuItems() {
        var invoked: [String] = []
        var submenus: [String] = []
        let interaction = AppMenuBasicItem.Interaction(action: { invoked.append($0.title) }, presentSubmenu: { submenus.append($0.title) }, cancelSubmenu: { _ in }, hover: { _ in }, close: {})
        let presentation = AppMenu.Presentation.current(PresentationTheme.current.colors)
        let copy = ContextMenuItem("Copy", handler: {})
        let pinned = ContextMenuItem("Pin", handler: {}, state: .on)
        let more = ContextMenuItem("More")
        more.submenu = ContextMenu()
        let disabled = ContextMenuItem("Delete", handler: {})
        disabled.isEnabled = false
        let rows = [copy, pinned, more, disabled].map { AppMenuRowItem(.zero, item: $0, interaction: interaction, presentation: presentation) }
        let separator = AppMenuSeparatorItem(.zero, presentation: presentation)
        let spacer = AppMenuBasicItem(.zero, presentation: presentation)

        XCTAssertEqual(rows.map { $0.accessibilityLabel }, ["Copy", "Pin", "More", "Delete"])
        XCTAssertEqual(rows.map { $0.accessibilityRole }, Array(repeating: .menuItem, count: 4))
        XCTAssertNil(rows[0].accessibilityValue)
        XCTAssertNotNil(rows[1].accessibilityValue)
        XCTAssertFalse(rows[0].accessibilityIncludesChildren)
        XCTAssertTrue(separator.accessibilityIsSpacer)
        XCTAssertTrue(spacer.accessibilityIsSpacer)
        XCTAssertFalse(rows[0].accessibilityIsSpacer)

        XCTAssertTrue(rows[0].accessibilityPerformPress())
        XCTAssertTrue(rows[2].accessibilityPerformPress())
        XCTAssertFalse(rows[3].accessibilityIsEnabled)
        XCTAssertFalse(rows[3].accessibilityPerformPress())
        XCTAssertEqual(invoked, ["Copy"])
        XCTAssertEqual(submenus, ["More"])
    }
    func testContextMenuRowWithDrawnCheckMarkReadsAsChecked() {
        let interaction = AppMenuBasicItem.Interaction(action: { _ in }, presentSubmenu: { _ in }, cancelSubmenu: { _ in }, hover: { _ in }, close: {})
        let presentation = AppMenu.Presentation.current(PresentationTheme.current.colors)
        let checked = ContextMenuItem("View as Messages", handler: {}, itemImage: { _, _ in CheckMarkDrawable(checked: true) })
        let plain = ContextMenuItem("View as Chats", handler: {}, itemImage: { _, _ in CheckMarkDrawable(checked: false) })
        let rows = [checked, plain].map { AppMenuRowItem(NSMakeSize(200, 30), item: $0, interaction: interaction, presentation: presentation) }
        for row in rows {
            let view = AppMenuRowView(frame: NSMakeRect(0, 0, 200, 30))
            view.set(item: row, animated: false)
        }
        XCTAssertEqual(rows[0].accessibilityValue, localizedString("VoiceOver.Common.Checked"))
        XCTAssertNil(rows[1].accessibilityValue)
    }
    func testContextMenuSubmenuRowIsSelectedWhenPressed() {
        var invoked: [String] = []
        var submenus: [String] = []
        let interaction = AppMenuBasicItem.Interaction(action: { invoked.append($0.title) }, presentSubmenu: { submenus.append($0.title) }, cancelSubmenu: { _ in }, hover: { _ in }, close: {})
        let copy = ContextMenuItem("Copy", handler: {})
        let more = ContextMenuItem("More")
        more.submenu = ContextMenu()
        let menu = ContextMenu()
        [copy, more].forEach(menu.addItem)
        let view = MenuView(frame: NSMakeRect(0, 0, 300, 400))
        view.merge(menu: menu, presentation: .current(PresentationTheme.current.colors), interaction: interaction)
        guard let copyRow = view.item(for: copy.id), let moreRow = view.item(for: more.id) else {
            return XCTFail("menu rows")
        }

        XCTAssertTrue(moreRow.accessibilityPerformPress())
        XCTAssertTrue(moreRow.isSelected)
        XCTAssertTrue(copyRow.accessibilityPerformPress())
        XCTAssertTrue(moreRow.isSelected)
        XCTAssertFalse(copyRow.isSelected)
        XCTAssertEqual(invoked, ["Copy"])
        XCTAssertEqual(submenus, ["More"])
    }
    func testSegmentTabsAreRadioButtons() {
        let segment = ScrollableSegmentView(frame: NSMakeRect(0, 0, 400, 40))
        host(segment)
        let theme = ScrollableSegmentTheme.standard(PresentationTheme.current.colors)
        var chosen: [String] = []
        segment.didChangeSelectedItem = { chosen.append($0.title) }
        let items = ["All", "Unread", "Work"].enumerated().map { ScrollableSegmentItem(title: $0.element, index: $0.offset, uniqueId: Int64($0.offset), selected: $0.offset == 0, insets: NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 10), icon: nil, theme: theme, equatable: nil) }
        segment.updateItems(items, animated: false)
        segment.layoutSubtreeIfNeeded()
        let tabs = AccessibilityAudit.elements(segment).filter { $0.accessibilityRole() == .radioButton }
        XCTAssertEqual(tabs.compactMap { $0.accessibilityLabel() }, ["All", "Unread", "Work"])
        XCTAssertEqual((tabs.first?.accessibilityValue() as? NSNumber)?.boolValue, true)
        XCTAssertEqual((tabs.last?.accessibilityValue() as? NSNumber)?.boolValue, false)
        XCTAssertTrue(tabs.last?.accessibilityPerformPress() ?? false)
        XCTAssertEqual(chosen, ["Work"])
        XCTAssertEqual(AccessibilityAudit.audit(segment), [])
    }
    func testDynamicCounterReadsItsWholeText() {
        let counter = DynamicCounterTextView(frame: NSMakeRect(0, 0, 200, 20))
        host(counter)
        let value = DynamicCounterTextView.make(for: "12 participants", count: "12", font: .normal(13), textColor: .black, width: 200)
        counter.update(value, animated: false)
        XCTAssertTrue(counter.isAccessibilityElement())
        XCTAssertEqual(counter.accessibilityRole(), .staticText)
        XCTAssertEqual(counter.accessibilityValue() as? String, "12 participants")
        XCTAssertEqual(counter.accessibilityChildren()?.count, 0)
    }
    func testSeekBarIsAnAdjustableSlider() {
        let bar = LinearProgressControl(progressHeight: 4)
        bar.frame = NSMakeRect(0, 0, 200, 10)
        host(bar)
        XCTAssertFalse(bar.isAccessibilityElement())
        var changes: [Float] = []
        bar.onUserChanged = { changes.append($0) }
        bar.set(progress: 0.5)
        XCTAssertTrue(bar.isAccessibilityElement())
        XCTAssertEqual(bar.accessibilityRole(), .slider)
        XCTAssertEqual(bar.accessibilityValue() as? String, "50%")
        XCTAssertNotNil(bar.accessibilityLabel())
        XCTAssertTrue(bar.accessibilityPerformIncrement())
        XCTAssertEqual(bar.accessibilityValue() as? String, "55%")
        XCTAssertTrue(bar.accessibilityPerformDecrement())
        XCTAssertEqual(changes.count, 2)
        XCTAssertEqual(changes.last ?? 0, 0.5, accuracy: 0.001)
        bar.setAccessibilityValue("1:00 / 2:00")
        XCTAssertEqual(bar.accessibilityValue() as? String, "1:00 / 2:00")
    }

    func testDownloadProgressReadsItsStateAndPercent() {
        let progress = RadialProgressView()
        host(progress)
        progress.state = .Remote
        progress.set(handler: { _ in }, for: .Click)
        XCTAssertEqual(progress.accessibilityRole(), .button)
        XCTAssertEqual(progress.accessibilityLabel(), localizedString("VoiceOver.Common.Download"))
        progress.state = .Fetching(progress: 0.42, force: false)
        XCTAssertEqual(progress.accessibilityLabel(), localizedString("VoiceOver.Common.CancelDownload"))
        XCTAssertEqual(progress.accessibilityValue() as? String, "42%")
        let upload = RadialProgressView()
        host(upload)
        upload.state = .ImpossibleFetching(progress: 0.1, force: false)
        XCTAssertTrue(upload.isAccessibilityElement())
        XCTAssertEqual(upload.accessibilityRole(), .progressIndicator)
        XCTAssertEqual(upload.accessibilityValue() as? String, "10%")
    }
    func testClickableContainerWithButtonsIsAGroup() {
        let container = Control(frame: NSMakeRect(0, 0, 300, 50))
        container.set(handler: { _ in }, for: .Click)
        container.setAccessibilityLabel("Header")
        let settings = iconButton()
        settings.setAccessibilityLabel("Settings")
        settings.set(handler: { _ in }, for: .Click)
        container.addSubview(settings)
        host(container)
        XCTAssertEqual(container.accessibilityRole(), .group)
        let labels = AccessibilityAudit.elements(container).compactMap { $0.accessibilityLabel() }
        XCTAssertTrue(labels.contains("Settings"))
        settings.isHidden = true
        XCTAssertEqual(container.accessibilityRole(), .button)
    }
    func testCollapsedRowExposesHiddenButtonsAndPressesItsClickArea() {
        let table = TableView(frame: NSMakeRect(0, 0, 400, 400))
        host(table)
        let item = CollapsedRowItem(NSMakeSize(400, 60), stableId: 0)
        _ = table.addItem(item: item)
        table.layoutSubtreeIfNeeded()
        guard let row = table.tableView.accessibilityRowViews().first as? CollapsedRowView else {
            return XCTFail("no row view")
        }
        XCTAssertEqual(row.accessibilityChildren()?.count, 0)
        let actions = row.accessibilityCustomActions() ?? []
        XCTAssertEqual(actions.map { $0.name }, ["Info", localizedString("VoiceOver.Common.Toggle")])
        XCTAssertTrue(actions[0].handler?() ?? false)
        XCTAssertEqual(row.events, ["info"])
        XCTAssertTrue(row.accessibilityPerformPress())
        XCTAssertEqual(row.events, ["info", "open"])
    }

    func testCheckboxRowDoesNotRepeatItsSwitchAsAnAction() {
        let table = TableView(frame: NSMakeRect(0, 0, 400, 400))
        host(table)
        _ = table.addItem(item: ToggleCollapsedRowItem(NSMakeSize(400, 60), stableId: 0))
        table.layoutSubtreeIfNeeded()
        guard let row = table.tableView.accessibilityRowViews().first as? CollapsedRowView else {
            return XCTFail("no row view")
        }
        XCTAssertEqual((row.accessibilityCustomActions() ?? []).map { $0.name }, ["Info"])
    }

    func testOnlyAdjustableRowsOfferIncrementAndDecrement() {
        let table = TableView(frame: NSMakeRect(0, 0, 400, 400))
        host(table)
        let slider = AdjustableRowItem(NSMakeSize(400, 60), stableId: 0)
        let plain = LabeledRowItem(NSMakeSize(400, 60), title: "Plain", stableId: 1)
        _ = table.addItem(item: slider)
        _ = table.addItem(item: plain)
        table.layoutSubtreeIfNeeded()
        let rows = table.tableView.accessibilityRowViews()
        XCTAssertEqual(rows.count, 2)
        let increment = #selector(NSAccessibilityProtocol.accessibilityPerformIncrement)
        let decrement = #selector(NSAccessibilityProtocol.accessibilityPerformDecrement)
        XCTAssertTrue(rows[0].isAccessibilitySelectorAllowed(increment))
        XCTAssertTrue(rows[0].isAccessibilitySelectorAllowed(decrement))
        XCTAssertFalse(rows[1].isAccessibilitySelectorAllowed(increment))
        XCTAssertTrue(rows[0].accessibilityPerformIncrement())
        XCTAssertTrue(rows[0].accessibilityPerformIncrement())
        XCTAssertTrue(rows[0].accessibilityPerformDecrement())
        XCTAssertEqual(slider.level, 1)
        XCTAssertEqual(rows[0].accessibilityValue() as? String, "1")
        let standIn = TableRowViewAccessibilityElement(view: rows[0] as! TableRowView)
        XCTAssertTrue(standIn.isAccessibilitySelectorAllowed(increment))
        XCTAssertTrue(standIn.accessibilityPerformIncrement())
        XCTAssertEqual(slider.level, 2)
        let virtual = TableRowAccessibilityElement(table: table.tableView, item: slider)
        XCTAssertTrue(virtual.accessibilityActionNames().contains(.increment))
        virtual.accessibilityPerformAction(.decrement)
        XCTAssertEqual(slider.level, 1)
        XCTAssertTrue(virtual.isAccessibilitySelectorAllowed(increment))
        let plainVirtual = TableRowAccessibilityElement(table: table.tableView, item: plain)
        XCTAssertFalse(plainVirtual.accessibilityActionNames().contains(.increment))
        XCTAssertFalse(plainVirtual.isAccessibilitySelectorAllowed(increment))
        XCTAssertFalse(plainVirtual.isAccessibilitySelectorAllowed(decrement))
    }

    func testRowDoesNotRepeatItsPrimaryControlAsAnAction() {
        let table = TableView(frame: NSMakeRect(0, 0, 400, 400))
        host(table)
        _ = table.addItem(item: SameNameRowItem(NSMakeSize(400, 60), stableId: 0, buttonWidth: 280))
        _ = table.addItem(item: SameNameRowItem(NSMakeSize(400, 60), stableId: 1, buttonWidth: 60))
        table.layoutSubtreeIfNeeded()
        let rows = table.tableView.accessibilityRowViews()
        XCTAssertEqual(rows.count, 2)
        XCTAssertNil(rows[0].accessibilityCustomActions())
        XCTAssertNil(rows[1].accessibilityCustomActions())
    }

    func testResortableRowsCanBeMovedWithoutDragging() {
        let table = TableView(frame: NSMakeRect(0, 0, 400, 400))
        host(table)
        let items = (0 ..< 4).map { LabeledRowItem(NSMakeSize(400, 60), title: "Row \($0)", stableId: $0) }
        for item in items {
            _ = table.addItem(item: item)
        }
        var moves: [[Int]] = []
        table.resortController = TableResortController(resortRange: NSMakeRange(1, 3), start: { _ in }, resort: { _ in }, complete: { from, to in
            moves.append([from, to])
        })
        table.layoutSubtreeIfNeeded()
        let names: (Int) -> [String] = { index in
            (table.tableView.accessibilityRowViews()[index].accessibilityCustomActions() ?? []).map { $0.name }
        }
        XCTAssertEqual(names(0), [])
        XCTAssertEqual(names(1), ["Move Down"])
        XCTAssertEqual(names(2), ["Move Up", "Move Down"])
        XCTAssertEqual(names(3), ["Move Up"])
        XCTAssertTrue(table.accessibilityMoveItem(items[1], by: 1))
        XCTAssertEqual(moves, [[1, 2]])
        XCTAssertEqual(table.index(of: items[1]), 2)
        XCTAssertEqual(table.index(of: items[2]), 1)
        XCTAssertFalse(table.accessibilityMoveItem(items[0], by: 1))
        XCTAssertFalse(table.accessibilityMoveItem(items[3], by: 1))
        let virtual = TableRowAccessibilityElement(table: table.tableView, item: items[3])
        XCTAssertEqual((virtual.accessibilityCustomActions() ?? []).map { $0.name }, ["Move Up"])
        XCTAssertEqual(moves.count, 1)
    }

    func testAccessibilityPressIsRememberedForPopovers() {
        let button = iconButton()
        button.setAccessibilityLabel("Emoji")
        button.set(handler: { _ in }, for: .Click)
        host(button)
        XCTAssertFalse(button.wasRecentlyPressedByAccessibility)
        XCTAssertTrue(button.accessibilityPerformPress())
        XCTAssertTrue(button.wasRecentlyPressedByAccessibility)
    }

    func testSegmentStripBecomesANamedTabGroupWhenLabeled() {
        let segment = ScrollableSegmentView(frame: NSMakeRect(0, 0, 300, 40))
        host(segment)
        segment.updateItems([ScrollableSegmentItem(title: "Chats", index: 0, uniqueId: 0, selected: true, insets: NSEdgeInsets(), icon: nil, theme: segment.theme, equatable: nil), ScrollableSegmentItem(title: "Files", index: 1, uniqueId: 1, selected: false, insets: NSEdgeInsets(), icon: nil, theme: segment.theme, equatable: nil)], animated: false)
        XCTAssertFalse(segment.isAccessibilityElement())
        segment.accessibilityGroupLabel = "Search Filters"
        XCTAssertTrue(segment.isAccessibilityElement())
        XCTAssertEqual(segment.accessibilityRole(), .tabGroup)
        XCTAssertEqual(segment.accessibilityLabel(), "Search Filters")
        XCTAssertFalse(segment.accessibilityIsIgnored())
        let radios = (segment.accessibilityChildren() ?? []).compactMap { $0 as? NSView }.filter { $0.accessibilityRole() == .radioButton }
        XCTAssertEqual(radios.count, 2)
        XCTAssertTrue(radios.allSatisfy { ($0.accessibilityParent() as AnyObject?) === segment })
        XCTAssertEqual(AccessibilityAudit.audit(window), [])
    }

    func testUnlabeledTextFieldIsReported() {
        let field = NSTextField(frame: NSMakeRect(0, 0, 200, 24))
        host(field)
        let reported = AccessibilityAudit.audit(window)
        XCTAssertFalse(reported.isEmpty)
        XCTAssertTrue(reported.allSatisfy { $0.kind == .unlabeledControl })
        XCTAssertTrue(reported.contains { $0.path.contains("NSTextField") })
        let fields = AccessibilityAudit.elements(window).filter { $0.accessibilityRole() == .textField }
        XCTAssertFalse(fields.isEmpty)
        let setter = NSSelectorFromString("setAccessibilityLabel:")
        for element in fields {
            let object = element as AnyObject
            if object.responds(to: setter) {
                _ = object.perform(setter, with: "Search")
            }
        }
        XCTAssertEqual(AccessibilityAudit.audit(window).filter { $0.kind == .unlabeledControl }, [])
    }
}

private final class CheckMarkDrawable: View, AppMenuItemImageDrawable {
    private let checked: Bool

    init(checked: Bool) {
        self.checked = checked
        super.init(frame: NSMakeRect(0, 0, 18, 18))
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    var indicatesChecked: Bool {
        return checked
    }

    func updateState(_ controlState: ControlState) {
    }

    func setColor(_ color: NSColor) {
    }

    func isEqual(to other: ContextMenuItem) -> Bool {
        return false
    }
}
