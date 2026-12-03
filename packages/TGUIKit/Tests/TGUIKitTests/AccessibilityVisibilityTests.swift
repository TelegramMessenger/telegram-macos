import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

private final class LegacyRecordingControl: Control {
    var legacyReads = 0
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        if attribute == .description || attribute == .value {
            legacyReads += 1
        }
        return super.accessibilityAttributeValue(attribute)
    }
}

private final class LegacyRecordingImageView: ImageView {
    var legacyReads = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        if attribute == .description {
            legacyReads += 1
        }
        return super.accessibilityAttributeValue(attribute)
    }
}

final class AccessibilityVisibilityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    private func labeledControl() -> Control {
        let control = Control(frame: NSMakeRect(0, 0, 24, 24))
        control.setAccessibilityLabel("Discard")
        return control
    }

    func testVisibleLabeledControlIsAnElement() {
        let parent = View(frame: NSMakeRect(0, 0, 100, 100))
        let control = labeledControl()
        parent.addSubview(control)
        XCTAssertTrue(control.isAccessibilityElement())
    }

    func testTransparentControlIsNotAnElement() {
        let control = labeledControl()
        control.layer?.opacity = 0
        XCTAssertFalse(control.isAccessibilityElement(), "a control faded out with opacity 0 is invisible, so VoiceOver must not read it")
        control.layer?.opacity = 1
        control.alphaValue = 0
        XCTAssertFalse(control.isAccessibilityElement())
    }

    func testControlInsideTransparentParentIsNotAnElement() {
        let parent = View(frame: NSMakeRect(0, 0, 100, 100))
        let control = labeledControl()
        parent.addSubview(control)
        parent.layer?.opacity = 0
        XCTAssertFalse(control.isAccessibilityElement())
        parent.layer?.opacity = 1
        XCTAssertTrue(control.isAccessibilityElement())
    }

    func testTransparentTextAndImagesAreNotElements() {
        let text = TextView(frame: NSMakeRect(0, 0, 100, 20))
        let layout = TextViewLayout(NSAttributedString(string: "Today"))
        layout.measure(width: 100)
        text.update(layout)
        XCTAssertTrue(text.isAccessibilityElement())
        text.layer?.opacity = 0
        XCTAssertFalse(text.isAccessibilityElement())

        let image = ImageView(frame: NSMakeRect(0, 0, 20, 20))
        image.setAccessibilityLabel("Verified")
        XCTAssertTrue(image.isAccessibilityElement())
        image.alphaValue = 0
        XCTAssertFalse(image.isAccessibilityElement())
    }

    func testDecorativeTextIsNotAnElement() {
        let text = TextView(frame: NSMakeRect(0, 0, 100, 20))
        let layout = TextViewLayout(NSAttributedString(string: "Write a message..."))
        layout.measure(width: 100)
        text.update(layout)
        text.isAccessibilityDecorative = true
        XCTAssertFalse(text.isAccessibilityElement())
    }

    func testMenuOnlyControlIsCalledMore() {
        let control = Control(frame: NSMakeRect(0, 0, 40, 40))
        control.contextMenu = {
            return ContextMenu()
        }
        XCTAssertEqual(control.accessibilityLabel(), localizedString("VoiceOver.Common.More"))
        control.setAccessibilityLabel("Theme")
        XCTAssertEqual(control.accessibilityLabel(), "Theme")
    }

    func testSearchFieldReadsItsPlaceholder() {
        let search = SearchView(frame: NSMakeRect(0, 0, 200, 30))
        let placeholder = search.input.accessibilityPlaceholderValue()
        XCTAssertNotNil(placeholder)
        XCTAssertEqual(placeholder, search.input.accessibilityLabel())
    }

    func testSettingTheSearchValueThroughAccessibilityRunsTheSearch() {
        let search = SearchView(frame: NSMakeRect(0, 0, 200, 30))
        var requests: [String] = []
        let disposable = search.searchValue.start(next: { requests.append($0.request) })
        search.input.setAccessibilityValue("pass\ncode")
        XCTAssertEqual(search.input.string, "pass code")
        XCTAssertEqual(requests.last, "pass code")
        search.input.accessibilitySetValue("lock", forAttribute: .value)
        XCTAssertEqual(requests.last, "lock")
        search.setAccessibilityValue("folders")
        XCTAssertEqual(search.input.string, "folders")
        XCTAssertEqual(requests.last, "folders")
        disposable.dispose()
    }

    func testTextViewKeepsItsLabelAndPlaceholder() {
        let text = BaseTextView(frame: NSMakeRect(0, 0, 200, 30))
        text.setAccessibilityLabel("Message")
        text.setAccessibilityPlaceholderValue("Write a message...")
        XCTAssertEqual(text.accessibilityLabel(), "Message")
        XCTAssertEqual(text.accessibilityPlaceholderValue(), "Write a message...")
    }

    private func text(_ string: String) -> TextView {
        let view = TextView(frame: NSMakeRect(0, 0, 100, 20))
        let layout = TextViewLayout(NSAttributedString(string: string))
        layout.measure(width: 100)
        view.update(layout)
        return view
    }

    func testButtonReadsItsTextOnceAndKeepsTheRestAsValue() {
        let button = Control(frame: NSMakeRect(0, 0, 200, 30))
        button.set(handler: { _ in }, for: .Click)
        button.setAccessibilityLabel("Recents")
        button.addSubview(text("Recents"))
        button.addSubview(text("46"))
        XCTAssertEqual(button.accessibilityRole(), .button)
        XCTAssertEqual(button.accessibilityChildren()?.count, 0, "the title must not be read a second time as a child")
        XCTAssertEqual(button.accessibilityValue() as? String, "46")
        XCTAssertTrue((button.accessibilityHitTest(NSMakePoint(10, 10)) as AnyObject?) === button)
    }

    func testUnlabeledButtonIsNamedByItsText() {
        let button = Control(frame: NSMakeRect(0, 0, 80, 30))
        button.set(handler: { _ in }, for: .Click)
        button.addSubview(text("Profile"))
        XCTAssertEqual(button.accessibilityRole(), .button)
        XCTAssertEqual(button.accessibilityLabel(), "Profile")
        XCTAssertEqual(button.accessibilityChildren()?.count, 0)
        XCTAssertNil(button.accessibilityValue())
    }

    func testButtonWithAListIsNotNamedByItsText() {
        let button = Control(frame: NSMakeRect(0, 0, 300, 300))
        button.set(handler: { _ in }, for: .Click)
        button.addSubview(text("Unlimited posting"))
        let list = NSView(frame: NSMakeRect(0, 40, 300, 200))
        list.setAccessibilityElement(true)
        list.setAccessibilityRole(.list)
        button.addSubview(list)
        XCTAssertNil(button.accessibilityLabel(), "a long description of a whole panel is not a button name")
    }

    func testGroupWithControlsKeepsItsChildren() {
        let group = Control(frame: NSMakeRect(0, 0, 200, 30))
        group.setAccessibilityLabel("Your file")
        let download = Control(frame: NSMakeRect(0, 0, 20, 20))
        download.setAccessibilityLabel("Download")
        group.addSubview(download)
        group.addSubview(text("1.8 MB"))
        XCTAssertEqual(group.accessibilityRole(), .group)
        XCTAssertEqual(group.accessibilityChildren()?.count, 2)
        XCTAssertNil(group.accessibilityValue())
    }

    func testReadingUnsetLabelsNeverFallsBackToTheLegacyGetter() {
        let control = LegacyRecordingControl(frame: NSMakeRect(0, 0, 20, 20))
        let image = LegacyRecordingImageView(frame: NSMakeRect(0, 0, 20, 20))
        _ = control.isAccessibilityElement()
        _ = control.accessibilityLabel()
        _ = control.accessibilityValue()
        _ = image.isAccessibilityElement()
        _ = image.accessibilityLabel()
        XCTAssertEqual(control.legacyReads + image.legacyReads, 0, "the legacy getter records an unimplemented-attribute error that fails the whole remote query, so VoiceOver sees an empty list")
        control.setAccessibilityLabel("Search")
        control.setAccessibilityValue("3")
        image.setAccessibilityLabel("Verified")
        XCTAssertEqual(control.accessibilityLabel(), "Search")
        XCTAssertEqual(control.accessibilityValue() as? String, "3")
        XCTAssertTrue(image.isAccessibilityElement())
        XCTAssertEqual(image.accessibilityLabel(), "Verified")
    }

    func testEmbeddedIconsAreNotSpoken() {
        let string = NSMutableAttributedString(string: "🤡 Durov")
        string.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: NSMakeRange(0, ("🤡" as NSString).length))
        XCTAssertEqual(TGUIKitAccessibility.spokenText(string), "Durov")
        let view = TextView(frame: NSMakeRect(0, 0, 100, 20))
        let layout = TextViewLayout(string)
        layout.measure(width: 100)
        view.update(layout)
        XCTAssertEqual(view.accessibilityValue() as? String ?? view.accessibilityLabel(), "Durov")
        let iconOnly = NSMutableAttributedString(string: "🤡")
        iconOnly.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: iconOnly.range)
        XCTAssertEqual(TGUIKitAccessibility.spokenText(iconOnly), "")
        XCTAssertEqual(TGUIKitAccessibility.spokenText(NSAttributedString(string: "🤡 party")), "🤡 party", "a real emoji typed as text stays spoken")
    }

    func testEmbeddedIconsWithSpokenTextAreSpoken() {
        let string = NSMutableAttributedString(string: "Balance\n🤡\u{2009}82,984")
        let icon = NSMakeRange(("Balance\n" as NSString).length, ("🤡" as NSString).length)
        string.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: icon)
        string.addAttribute(TGUIKitAccessibility.spokenTextAttribute, value: "Stars", range: icon)
        XCTAssertEqual(TGUIKitAccessibility.spokenText(string), "Balance\nStars 82,984")
        let glued = NSMutableAttributedString(string: "🤡100")
        glued.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: NSMakeRange(0, ("🤡" as NSString).length))
        glued.addAttribute(TGUIKitAccessibility.spokenTextAttribute, value: "Stars", range: NSMakeRange(0, ("🤡" as NSString).length))
        XCTAssertEqual(TGUIKitAccessibility.spokenText(glued), "Stars 100")
        let named = NSMutableAttributedString(string: "🤡 100 Stars")
        named.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: NSMakeRange(0, ("🤡" as NSString).length))
        named.addAttribute(TGUIKitAccessibility.spokenTextAttribute, value: "Stars", range: NSMakeRange(0, ("🤡" as NSString).length))
        XCTAssertEqual(TGUIKitAccessibility.spokenText(named), "100 Stars")
        let inline = NSMutableAttributedString(string: "1612 🤡 for sale")
        inline.addAttribute(TextInputAttributes.embedded, value: NSNull(), range: NSMakeRange(5, ("🤡" as NSString).length))
        XCTAssertEqual(TGUIKitAccessibility.spokenText(inline), "1612 for sale")
    }

    func testGroupDropsTextThatRepeatsItsName() {
        let group = Control(frame: NSMakeRect(0, 0, 200, 30))
        group.setAccessibilityLabel("THIS DEVICE")
        let rename = Control(frame: NSMakeRect(0, 0, 20, 20))
        rename.setAccessibilityLabel("Rename")
        group.addSubview(text("THIS DEVICE"))
        group.addSubview(text("56 stickers"))
        group.addSubview(rename)
        let children = group.accessibilityChildren() ?? []
        XCTAssertEqual(children.count, 2)
        XCTAssertFalse(children.contains { ($0 as? NSAccessibilityProtocol)?.accessibilityValue() as? String == "THIS DEVICE" })
    }
}

final class AccessibilityModalTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    func testOpenModalHidesTheContentBehindIt() {
        let window = Window(contentRect: NSMakeRect(0, 0, 800, 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = FlippableView(frame: NSMakeRect(0, 0, 800, 600))
        window.contentView = content
        let behind = Control(frame: NSMakeRect(10, 10, 100, 30))
        behind.set(handler: { _ in }, for: .Click)
        behind.setAccessibilityLabel("Behind")
        content.addSubview(behind)
        func labels() -> [String] {
            return (content.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityProtocol)?.accessibilityLabel() }
        }
        XCTAssertTrue(labels().contains("Behind"))

        let controller = ModalViewController(frame: NSMakeRect(0, 0, 300, 200))
        controller.loadViewIfNeeded()
        let inside = Control(frame: NSMakeRect(10, 10, 100, 30))
        inside.set(handler: { _ in }, for: .Click)
        inside.setAccessibilityLabel("Inside")
        controller.view.addSubview(inside)
        controller.readyOnce()
        showModal(with: controller, for: window, animated: false)
        let shown = expectation(description: "modal shown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { shown.fulfill() }
        wait(for: [shown], timeout: 2)

        let elements = AccessibilityAudit.elements(content).compactMap { $0.accessibilityLabel() }
        XCTAssertTrue(elements.contains("Inside"), "the modal itself must stay reachable")
        XCTAssertFalse(labels().contains("Behind"), "VoiceOver must not wander behind an open modal")

        closeAllModals(window: window)
        let closed = expectation(description: "modal closed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { closed.fulfill() }
        wait(for: [closed], timeout: 2)
        XCTAssertTrue(labels().contains("Behind"))
        window.close()
    }
}

private final class HeaderedModalController: ModalViewController {
    override var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        return (left: nil, center: ModalHeaderData(title: "Make Link"), right: nil)
    }
}

private final class TwoButtonModalController: ModalViewController {
    override var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
        let image = NSImage(size: NSMakeSize(20, 20)).cgImage(forProposedRect: nil, context: nil, hints: nil) ?? generateImage(NSMakeSize(20, 20), rotatedContext: { _, _ in })!
        return (left: ModalHeaderData(image: image, handler: {}, isCloseButton: false, accessibilityLabel: "Close"), center: ModalHeaderData(title: "Calendar"), right: ModalHeaderData(title: "Select", handler: {}))
    }
}

final class AccessibilityModalHeaderOrderTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    func testModalTitleIsReadBeforeItsContent() {
        let window = Window(contentRect: NSMakeRect(0, 0, 800, 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = FlippableView(frame: NSMakeRect(0, 0, 800, 600))
        window.contentView = content
        let controller = HeaderedModalController(frame: NSMakeRect(0, 0, 300, 200))
        controller.loadViewIfNeeded()
        let list = NSScrollView(frame: NSMakeRect(0, 100, 300, 100))
        list.setAccessibilityLabel("List")
        controller.view.addSubview(list)
        let field = Control(frame: NSMakeRect(10, 60, 200, 30))
        field.set(handler: { _ in }, for: .Click)
        field.setAccessibilityLabel("Field")
        controller.view.addSubview(field)
        controller.readyOnce()
        showModal(with: controller, for: window, animated: false)
        let shown = expectation(description: "modal shown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { shown.fulfill() }
        wait(for: [shown], timeout: 2)

        var spoken: [String] = []
        func walk(_ element: Any, depth: Int) {
            guard depth < 30, let element = element as? NSAccessibilityProtocol else { return }
            if let text = element.accessibilityLabel() ?? (element.accessibilityValue() as? String), !text.isEmpty {
                spoken.append(text)
            }
            for child in element.accessibilityChildren() ?? [] {
                walk(child, depth: depth + 1)
            }
        }
        for child in content.accessibilityChildren() ?? [] {
            walk(child, depth: 0)
        }
        let title = spoken.firstIndex(where: { $0.contains("Make Link") })
        let body = spoken.firstIndex(of: "Field")
        XCTAssertNotNil(title)
        XCTAssertNotNil(body)
        if let title, let body {
            XCTAssertLessThan(title, body, "the header floats over the content but is read first")
        }
        closeAllModals(window: window)
        window.close()
    }

    func testHeaderReadsLeftTitleRight() {
        let window = Window(contentRect: NSMakeRect(0, 0, 800, 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = FlippableView(frame: NSMakeRect(0, 0, 800, 600))
        window.contentView = content
        let controller = TwoButtonModalController(frame: NSMakeRect(0, 0, 300, 200))
        controller.loadViewIfNeeded()
        controller.readyOnce()
        showModal(with: controller, for: window, animated: false)
        let shown = expectation(description: "modal shown")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { shown.fulfill() }
        wait(for: [shown], timeout: 2)

        var spoken: [String] = []
        func walk(_ element: Any, depth: Int) {
            guard depth < 30, let element = element as? NSAccessibilityProtocol else { return }
            if let text = element.accessibilityLabel() ?? (element.accessibilityValue() as? String), !text.isEmpty {
                spoken.append(text)
            }
            for child in element.accessibilityChildren() ?? [] {
                walk(child, depth: depth + 1)
            }
        }
        for child in content.accessibilityChildren() ?? [] {
            walk(child, depth: 0)
        }
        let order = spoken.filter { ["Close", "Calendar", "Select"].contains($0) }
        XCTAssertEqual(Array(order.prefix(3)), ["Close", "Calendar", "Select"])
        closeAllModals(window: window)
        window.close()
    }
}

private final class TestSlide: View, SlideViewProtocol {
    func willAppear() {}
    func willDisappear() {}
}

final class AccessibilitySliderTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    func testSliderIsAPageGroupWithNamedDots() {
        let slider = SliderView(frame: NSMakeRect(0, 0, 300, 300))
        for _ in 0 ..< 3 {
            slider.addSlide(TestSlide(frame: NSMakeRect(0, 0, 300, 300)))
        }
        XCTAssertEqual(slider.accessibilityRole(), .group)
        XCTAssertEqual(slider.accessibilityLabel(), "Page 1 of 3")
        XCTAssertFalse(slider.isAccessibilitySelectorAllowed(#selector(NSAccessibilityProtocol.accessibilityPerformPress)))
        let dots = AccessibilityAudit.elements(slider).filter { $0.accessibilityRole() == .button }
        XCTAssertEqual(dots.compactMap { $0.accessibilityLabel() }, ["Page 1 of 3", "Page 2 of 3", "Page 3 of 3"])
        XCTAssertEqual(dots.map { $0.isAccessibilitySelected() }, [true, false, false])
    }

    func testSliderTurnsPagesWithNextAndPreviousActions() {
        let slider = SliderView(frame: NSMakeRect(0, 0, 300, 300))
        for _ in 0 ..< 3 {
            slider.addSlide(TestSlide(frame: NSMakeRect(0, 0, 300, 300)))
        }
        let actions = slider.accessibilityCustomActions() ?? []
        XCTAssertEqual(actions.map(\.name), ["Previous", "Next"])
        XCTAssertTrue(actions[1].handler?() ?? false)
        XCTAssertEqual(slider.accessibilityLabel(), "Page 2 of 3")
        XCTAssertTrue(actions[0].handler?() ?? false)
        XCTAssertTrue(actions[0].handler?() ?? false)
        XCTAssertEqual(slider.accessibilityLabel(), "Page 3 of 3")
    }
}

final class AccessibilityRadialProgressTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    func testDownloadedFileIconIsNotAnUnnamedButton() {
        let view = RadialProgressView()
        view.fetchControls = FetchControls(fetch: {})
        view.state = .Remote
        XCTAssertTrue(view.isAccessibilityElement())
        XCTAssertEqual(view.accessibilityLabel(), "Download")
        view.state = .None
        view.userInteractionEnabled = false
        XCTAssertFalse(view.isAccessibilityElement())
        view.userInteractionEnabled = true
        view.setAccessibilityLabel("Open")
        XCTAssertTrue(view.isAccessibilityElement())
    }
}

final class AccessibilityTextPrefixTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    func testPrefixNamesWhatTheTextDescribes() {
        let textView = TextView(frame: NSMakeRect(0, 0, 200, 20))
        let layout = TextViewLayout(NSAttributedString(string: "43.4 KB"))
        layout.measure(width: 200)
        textView.update(layout)
        XCTAssertEqual(textView.accessibilityValue() as? String, "43.4 KB")
        textView.accessibilityPrefix = "report.docx"
        XCTAssertEqual(textView.accessibilityValue() as? String, "report.docx, 43.4 KB")
    }
}
