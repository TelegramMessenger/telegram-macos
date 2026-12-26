#if os(macOS)
import AppKit
import LoomAppKit
#else
import Foundation
import LoomSignalBridge
#endif
import InputView
import LoomCore
import LoomNavigation
@testable import LoomUI
import Colors; import FoundationUtils
import PlatformServices
import XCTest
@testable import InputTextView

final class LoomRichInputCounterTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func field(_ text: String, limit: Int = 13, emoji: Bool = false) -> Element {
        let document = Document(nodes: [Node(kind: .textField, props: [
            Prop(.id, .constant(.string("rich-input"))),
            Prop(.text, .constant(.string(text))),
            Prop(.limit, .constant(.int(limit))),
            Prop(.rich, .constant(.record(["counter": .bool(true), "emoji": .bool(emoji)]))),
        ])])
        return LoomRuntime(document: document).root
    }

    private func mount(_ control: LoomRichInputControl, element: Element) throws -> (EditorWindow, LoomView) {
        let window = EditorWindow(size: CGSize(width: 300, height: 100))
        control.view.frame = control.frame(for: CGRect(x: 5, y: 10, width: 280, height: 42))
        window.add(control.view)
        control.update(element, theme: .light, animated: false)
        let editor = try XCTUnwrap(control.focusTarget as? LoomView)
        window.focus(editor)
        return (window, editor)
    }

    private func text(of editor: LoomView) throws -> PlatformTextEditor { try XCTUnwrap(ChatInputTextView.owner(of: editor)).textView }

    private func counter(_ control: LoomRichInputControl) -> LoomView? {
        control.view.subviews.compactMap { $0 as? LoomView }.first { $0.runtime.root.style.id == "rich-input-counter" }
    }

    private func counterText(_ control: LoomRichInputControl) -> String? {
        counter(control)?.runtime.value(of: "counterVisibleText")?.asString
    }

    func testFieldColorsFollowTheDocumentAcrossMountAndReuse() throws {
        let node = Node(kind: .textField, props: [
            Prop(.id, .constant(.string("rich-input"))),
            Prop(.rich, .constant(.record([
                "foreground": .string("#ffffff"), "selectionTint": .string("#17456b"),
                "linkTint": .string("#ebf5ff"), "caret": .string("#ebf5ff"),
                "placeholderTint": .string("#ffffff"), "surface": .string("#00000000")
            ])))
        ])
        let element = try XCTUnwrap(LoomRuntime(document: Document(nodes: [node])).root)
        let control = LoomRichInputControl(element, changed: { _ in })
        let (window, editor) = try mount(control, element: element)
        defer { withExtendedLifetime(window) {} }
        let input = try XCTUnwrap(ChatInputTextView.owner(of: editor)?.delegate as? InputEditingSession)
        XCTAssertEqual(input.inputTheme.textColor.sRGB.redComponent ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(input.inputTheme.selectingColor.sRGB.greenComponent ?? 0, 69.0 / 255, accuracy: 0.01)
        XCTAssertEqual(input.inputTheme.indicatorColor, input.inputTheme.accentColor)
        XCTAssertEqual(input.inputTheme.backgroundColor.alphaComponent, 0)
        let selection = input.inputTheme.selectingColor
        control.update(field("Reset"), theme: .light, animated: false)
        XCTAssertNotEqual(input.inputTheme.selectingColor, selection)
    }

    func testResizeKeepsTheEditorFocusedAndComposing() throws {
        let initial = field("abcdefgh")
        let control = LoomRichInputControl(initial, changed: { _ in })
        let (window, editor) = try mount(control, element: initial)
        let surface = try XCTUnwrap(control.view as? LoomView)
        let mounted = try XCTUnwrap(ChatInputTextView.owner(of: editor)).scrollView, input = try text(of: editor)
        XCTAssertIdentical(window.content.flatMap { LoomRichInputControl.find(in: $0, id: "rich-input") }, control)
        XCTAssertFalse(clips(surface))
        #if os(macOS)
        XCTAssertEqual(editor.accessibilityRole(), .textArea)
        #endif
        let originalScrollWidth = mounted.frame.width
        let originalCounterX = try XCTUnwrap(counter(control)).frame.minX

        input.setSelectedRange(NSRange(location: 8, length: 0))
        input.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: input.selectedRange())
        let markedRange = input.markedRange()
        surface.frame = control.frame(for: CGRect(x: 5, y: 10, width: 220, height: 42))

        XCTAssertLessThan(mounted.frame.width, originalScrollWidth)
        XCTAssertLessThan(try XCTUnwrap(counter(control)).frame.minX, originalCounterX)
        XCTAssertTrue(input.hasMarkedText())
        XCTAssertEqual(input.markedRange(), markedRange)
        XCTAssertIdentical(window.focused, editor)
        let parent = try XCTUnwrap(surface.superview)
        let hitPoint = parent.convert(CGPoint(x: 10, y: 10), from: editor)
        XCTAssertIdentical(surface.hitTest(hitPoint), editor)
    }

    func testResponderAndDraftCallbacksReceiveTheEditingSession() throws {
        let initial = field("abc")
        let control = LoomRichInputControl(initial, changed: { _ in })
        var responders: [InputEditingSession] = []
        var drafts: [(InputEditingSession, String)] = []
        control.onResponderChange = { responders.append($0) }
        control.onInputStateChange = { drafts.append(($0, $1.string)) }
        let (window, editor) = try mount(control, element: initial)
        let session = try XCTUnwrap(ChatInputTextView.owner(of: editor)?.delegate as? InputEditingSession)
        window.focus(nil)
        window.focus(editor)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertFalse(responders.isEmpty)
        XCTAssertTrue(responders.allSatisfy { $0 === session })

        let input = try text(of: editor)
        input.setSelectedRange(NSRange(location: 3, length: 0))
        input.insertText("d", replacementRange: input.selectedRange())
        XCTAssertIdentical(drafts.last?.0, session)
        XCTAssertEqual(drafts.last?.1, "abcd")
    }

    func testLoomSurfaceMountsTheEditorWithoutItsNativeAdapter() throws {
        let initial = field("abcdefgh")
        let control = LoomRichInputControl(initial, changed: { _ in })
        let (window, editor) = try mount(control, element: initial)
        let surface = try XCTUnwrap(control.view as? LoomView)
        let mounted = try XCTUnwrap(surface.element(withId: "rich-input-editor").flatMap { surface.nativeView(for: $0) } as? LoomView)
        let owner = try XCTUnwrap(ChatInputTextView.owner(of: editor))
        let session = try XCTUnwrap(owner.delegate as? InputEditingSession), input = owner.textView
        XCTAssertIdentical(session.inputView, input)
        #if os(macOS)
        let foreignRoot = NSView()
        let foreignEditor = NSTextView()
        foreignRoot.addSubview(foreignEditor)
        XCTAssertNil(LoomRichInputControl.find(in: foreignRoot, id: "rich-input"))
        XCTAssertEqual(editor.accessibilityRole(), .textArea)
        #endif
        XCTAssertTrue(sequence(first: editor, next: \.superview).contains { $0 === mounted })
        XCTAssertIdentical(mounted.superview, surface)
        XCTAssertIdentical(window.content.flatMap { LoomRichInputControl.find(in: $0, id: "rich-input") }, control)
        XCTAssertEqual(counterText(control), "5")

        let width = mounted.frame.width
        input.setSelectedRange(NSRange(location: 8, length: 0))
        input.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: input.selectedRange())
        let markedRange = input.markedRange()
        surface.frame = control.frame(for: CGRect(x: 5, y: 10, width: 220, height: 42))
        XCTAssertLessThan(mounted.frame.width, width)
        XCTAssertEqual(input.markedRange(), markedRange)
        XCTAssertIdentical(window.focused, editor)
    }

    func testEmojiPickerIsAPaintedButtonBesideTheNativeEditor() throws {
        let initial = field("abcdefgh", emoji: true)
        let direct = LoomRichInputControl(initial, changed: { _ in })
        let (window, editor) = try mount(direct, element: initial)

        let surface = try XCTUnwrap(direct.view as? LoomView)
        let button = try XCTUnwrap(surface.element(id: "rich-input-emoji"))
        XCTAssertNil(surface.nativeView(for: button))
        XCTAssertEqual(button.style.pressScale, 1.03)
        XCTAssertFalse(surface.subviews.contains { $0 is LoomAttributedText })
        let origin = try XCTUnwrap(surface.runtime.value(of: "emojiOrigin")?.asList)
        let frame = surface.rect(of: button)
        XCTAssertEqual(frame.minX, CGFloat(try XCTUnwrap(origin.first?.asDouble)), accuracy: 0.5)
        XCTAssertEqual(frame.minY, CGFloat(try XCTUnwrap(origin.last?.asDouble)), accuracy: 0.5)
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertLessThanOrEqual(frame.maxX, surface.bounds.width)

        XCTAssertTrue(surface.takesClick(at: CGPoint(x: frame.midX, y: frame.midY)))
        #if os(macOS)
        let children = surface.accessibilityChildren() ?? []
        let accessible = children.compactMap { $0 as? NSAccessibilityProtocol }.first { $0.accessibilityRole() == .button }
        XCTAssertEqual(accessible?.accessibilityLabel(), L.voiceOver.commonEmoji)
        XCTAssertTrue(accessible?.accessibilityPerformPress() == true)
        XCTAssertEqual(editor.accessibilityRole(), .textArea)
        #endif
        XCTAssertTrue(window.focused === editor)

        let updated = field("abcdefgh")
        direct.update(updated, theme: .light, animated: false)
        XCTAssertNil(surface.element(id: "rich-input-emoji"))
        XCTAssertTrue(window.focused === editor)
        XCTAssertTrue(surface.usesAppKitAccessibility)
    }

    func testCommittedTextAndPasteFollowTheCurrentRichFieldFilter() throws {
        func filtered(_ option: String) -> Element {
            let rich = Prop(.rich, .constant(.record([option: .bool(true)])))
            return LoomRuntime(document: Document(nodes: [Node(kind: .textField, props: [rich])])).root
        }
        let reactions = filtered("reactions")
        let control = LoomRichInputControl(reactions, changed: { _ in })
        let (window, editor) = try mount(control, element: reactions)
        defer { withExtendedLifetime(window) {} }
        let input = try text(of: editor)
        func type(_ text: String) { input.insertText(text, replacementRange: input.selectedRange()) }
        type("👍")
        input.setSelectedRange(NSRange(location: 0, length: 2))
        type("abc")
        XCTAssertEqual(input.string, "👍")
        type("")
        XCTAssertEqual(input.string, "")
        control.update(filtered("digits"), theme: .light, animated: false)
        try paste("12", into: editor)
        type("3a")
        XCTAssertEqual(input.string, "12")
        control.update(field(""), theme: .light, animated: false)
        type("abc")
        XCTAssertEqual(input.string, "abc")
    }

    func testPasteCountsTheNativeUTF16ValueWithoutAddingAnAccessibilityStop() throws {
        let initial = field("abcdefgh")
        var published: Value?
        let control = LoomRichInputControl(initial, changed: { published = $0 })
        let (window, editor) = try mount(control, element: initial)
        XCTAssertEqual(counterText(control), "5")

        try text(of: editor).setSelectedRange(NSRange(location: 8, length: 0))
        try paste("🙂e\u{301}", into: editor)

        guard case let .record(last)? = published else { return XCTFail("Expected native paste to publish the draft") }
        let pasted = try XCTUnwrap(last["text"]?.asString)
        XCTAssertEqual(Array(pasted.utf16), Array("abcdefgh🙂e\u{301}".utf16))
        control.update(field(pasted), theme: .light, animated: false)

        let label = try XCTUnwrap(counter(control))
        XCTAssertEqual(counterText(control), "1")
        #if os(macOS)
        XCTAssertFalse(label.isAccessibilityElement())
        XCTAssertFalse(label.acceptsFirstResponder)
        XCTAssertEqual(label.accessibilityChildren()?.count, 0)
        #endif
        XCTAssertFalse(label.takesClick(at: CGPoint(x: label.bounds.midX, y: label.bounds.midY)))
        XCTAssertFalse(control.view.subviews.contains { $0 is LoomAttributedText })
        XCTAssertTrue(window.focused === editor)
    }

    func testMarkedTextCanCommitWithoutLosingTheCaretOrOverLimitWarning() throws {
        let initial = field("abcdefgh")
        var published: Value?
        let control = LoomRichInputControl(initial, changed: { published = $0 })
        let (window, editor) = try mount(control, element: initial)
        let input = try text(of: editor)
        input.setSelectedRange(NSRange(location: 8, length: 0))
        input.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: input.selectedRange())
        XCTAssertTrue(input.hasMarkedText())

        input.insertText("日本語入力法", replacementRange: input.markedRange())
        XCTAssertFalse(input.hasMarkedText())
        XCTAssertEqual(input.selectedRange(), NSRange(location: 14, length: 0))
        guard case let .record(last)? = published else { return XCTFail("Expected composition to publish the committed draft") }
        control.update(field(try XCTUnwrap(last["text"]?.asString)), theme: .light, animated: false)

        XCTAssertEqual(counterText(control), "-1")
        XCTAssertTrue(window.focused === editor)
    }

    func testPlainGrowingEditsAnimateTheEditorIntoItsSurfaceSlot() throws {
        let props = [
            Prop(.id, .constant(.string("growing-input"))),
            Prop(.text, .constant(.string(""))),
            Prop(.rich, .constant(.record(["plainGrowing": .bool(true)]))),
        ]
        let element = try XCTUnwrap(LoomRuntime(document: Document(nodes: [Node(kind: .textField, props: props)])).root)
        let control = LoomRichInputControl(element, changed: { _ in })
        let (window, editor) = try mount(control, element: element)
        let surface = try XCTUnwrap(control.view as? LoomView)
        let scroll = try XCTUnwrap(ChatInputTextView.owner(of: editor)).scrollView
        let slot: () throws -> CGRect = { surface.rect(of: try XCTUnwrap(surface.element(id: "rich-input-editor"))) }
        XCTAssertEqual(scroll.frame, try slot())

        let input = try text(of: editor)
        input.insertText("first\nsecond\nthird", replacementRange: input.selectedRange())
        XCTAssertEqual(scroll.frame, try slot())
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(scroll.frame, try slot())
        XCTAssertIdentical(window.focused, editor)
    }

    func testShortDraftDoesNotMountTheCounter() throws {
        let initial = field("abc")
        let control = LoomRichInputControl(initial, changed: { _ in })
        let (window, _) = try mount(control, element: initial)
        XCTAssertNil(counter(control))
        _ = window
    }
}
