import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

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

    func testSwitchOffRestoresTheOldDetachedTree() {
        let button = iconButton()
        button.setAccessibilityLabel("Send")
        button.set(handler: { _ in }, for: .Click)
        host(button)
        TGUIKitAccessibility.isEnabled = false
        XCTAssertFalse(button.isAccessibilityElement())
        XCTAssertNil(button.accessibilityParent())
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

    func testAccessibilityPressIsRememberedForPopovers() {
        let button = iconButton()
        button.setAccessibilityLabel("Emoji")
        button.set(handler: { _ in }, for: .Click)
        host(button)
        XCTAssertFalse(button.wasRecentlyPressedByAccessibility)
        XCTAssertTrue(button.accessibilityPerformPress())
        XCTAssertTrue(button.wasRecentlyPressedByAccessibility)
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
