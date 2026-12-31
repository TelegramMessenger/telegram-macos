#if os(macOS)
import AppKit
import LoomAppKit
#else
import Foundation
import LoomSignalBridge
#endif
import InputView
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomNavigation
@testable import LoomUI
import Colors; import FoundationUtils; import TelegramTheme
import PlatformServices
import XCTest
@testable import InputTextView

final class LoomRichInputCounterTests: InputEditorTestCase {
    private func field(_ text: String, limit: Int = 13, emoji: Bool = false) -> Element {
        let document = Document(nodes: [Node(kind: .textField, props: [
            Prop(.id, .constant(.string("rich-input"))),
            Prop(.text, .constant(.string(text))),
            Prop(.limit, .constant(.int(limit))),
            Prop(.rich, .constant(.record(["counter": .bool(true), "emoji": .bool(emoji)]))),
        ])])
        return LoomRustSession(document: document).root
    }

    private func mount(_ element: Element, changed: @escaping (Value) -> Void = { _ in }) throws -> (LoomRichInputControl, EditorWindow, LoomView) {
        let control = LoomRichInputControl(element, changed: changed)
        let window = EditorWindow(size: CGSize(width: 300, height: 100))
        control.view.frame = control.frame(for: CGRect(x: 5, y: 10, width: 280, height: 42))
        window.add(control.view)
        control.update(element, theme: .light, animated: false)
        let editor = try XCTUnwrap(control.focusTarget as? LoomView)
        window.focus(editor)
        return (control, window, editor)
    }

    private func text(of editor: LoomView) throws -> PlatformTextEditor { try XCTUnwrap(ChatInputTextView.owner(of: editor)).textView }

    private struct Page {
        let view: LoomView
        let window: EditorWindow
        let control: LoomRichInputControl
        let editor: LoomView
        var counter: Element? { view.element(id: "rich-input.counter") }
    }

    private func page(_ text: String, width: CGFloat = 300) throws -> Page {
        UITestBootstrap.install()
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.hostTextFields()
        let source = """
        state text = "\(text.replacingOccurrences(of: "\n", with: "\\n"))"
        VStack { RichInputRow(text: $text, id: "rich-input", limit: 13, counter: true) }
        """
        let view = LoomView(document: try LoomCompiler.compile(source, prelude: LoomPrelude.telegram), context: context,
                            frame: CGRect(x: 0, y: 0, width: width, height: 200), trust: .app)
        let window = EditorWindow(size: CGSize(width: width, height: 200))
        window.add(view)
        view.updateNow()
        let control = try XCTUnwrap(LoomRichInputControl.find(in: view, id: "rich-input"))
        let editor = try XCTUnwrap(control.focusTarget as? LoomView)
        window.focus(editor)
        return Page(view: view, window: window, control: control, editor: editor)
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
        let (control, window, editor) = try mount(LoomRustSession(document: Document(nodes: [node])).root)
        defer { withExtendedLifetime(window) {} }
        let input = try XCTUnwrap(ChatInputTextView.owner(of: editor)?.delegate as? InputEditingSession)
        XCTAssertEqual(input.inputTheme.textColor.sRGB.redComponent ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(input.inputTheme.selectingColor.sRGB.greenComponent ?? 0, 69.0 / 255, accuracy: 0.01)
        XCTAssertEqual(input.inputTheme.indicatorColor, input.inputTheme.accentColor)
        XCTAssertEqual(input.inputTheme.backgroundColor.alphaComponent, 0)
        for (appearance, look) in [(LoomTheme.light, theme.inputTheme), (.dark, darkAppearance.inputTheme)] {
            control.update(field("Reset"), theme: appearance, animated: false)
            XCTAssertEqual([input.inputTheme.textColor, input.inputTheme.selectingColor], [look.textColor, look.selectingColor])
        }
    }

    private func checkResize(_ control: LoomRichInputControl, surface: LoomView, mounted: LoomView, input: PlatformTextEditor) {
        let width = mounted.frame.width
        input.setSelectedRange(NSRange(location: 8, length: 0))
        input.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: input.selectedRange())
        let markedRange = input.markedRange()
        surface.frame = control.frame(for: CGRect(x: 5, y: 10, width: 220, height: 42))
        XCTAssertLessThan(mounted.frame.width, width)
        XCTAssertEqual(input.markedRange(), markedRange)
        XCTAssertTrue(input.hasMarkedText())
    }

    func testResizeKeepsTheEditorFocusedAndComposing() throws {
        let (control, window, editor) = try mount(field("abcdefgh"))
        let surface = try XCTUnwrap(control.view as? LoomView)
        let mounted = try XCTUnwrap(ChatInputTextView.owner(of: editor)).scrollView, input = try text(of: editor)
        XCTAssertIdentical(window.content.flatMap { LoomRichInputControl.find(in: $0, id: "rich-input") }, control)
        XCTAssertFalse(clips(surface))
        #if os(macOS)
        XCTAssertEqual(editor.accessibilityRole(), .textArea)
        #endif
        checkResize(control, surface: surface, mounted: mounted, input: input)
        XCTAssertIdentical(window.focused, editor)
        let parent = try XCTUnwrap(surface.superview)
        let hitPoint = parent.convert(CGPoint(x: 10, y: 10), from: editor)
        XCTAssertIdentical(surface.hitTest(hitPoint), editor)
    }

    func testResponderAndDraftCallbacksReceiveTheEditingSession() throws {
        let initial = field("abc")
        var responders: [InputEditingSession] = []
        var drafts: [(InputEditingSession, String)] = []
        var shown: LoomRichInputControl?
        let corrected = field("abcd")
        let (control, window, editor) = try mount(initial, changed: { _ in shown?.update(corrected, theme: .light, animated: false) })
        control.onResponderChange = { responders.append($0) }
        control.onInputStateChange = { drafts.append(($0, $1.string)) }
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
        shown = control; input.setSelectedRange(NSRange(location: 1, length: 0))
        input.insertText("9", replacementRange: input.selectedRange())
        XCTAssertEqual([input.string, "\(input.selectedRange().location)"], ["abcd", "1"])
    }

    func testLoomSurfaceMountsTheEditorWithoutItsNativeAdapter() throws {
        let (control, window, editor) = try mount(field("abcdefgh"))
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
        checkResize(control, surface: surface, mounted: mounted, input: input)
        XCTAssertIdentical(window.focused, editor)
    }

    func testEmojiPickerIsAPaintedButtonBesideTheNativeEditor() throws {
        let (direct, window, editor) = try mount(field("abcdefgh", emoji: true))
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
        window.focus(nil)
        try window.press(surface, at: CGPoint(x: frame.midX, y: frame.maxY - 1))
        XCTAssertFalse(window.focused === editor)
        try window.press(surface, at: CGPoint(x: 10, y: surface.bounds.maxY - 1))
        XCTAssertTrue(window.focused === editor)

        direct.update(field("abcdefgh"), theme: .light, animated: false)
        XCTAssertNil(surface.element(id: "rich-input-emoji"))
        XCTAssertTrue(window.focused === editor)
        XCTAssertTrue(surface.usesAppKitAccessibility)
    }

    func testCommittedTextAndPasteFollowTheCurrentRichFieldFilter() throws {
        func filtered(_ option: String) -> Element {
            let rich = Prop(.rich, .constant(.record([option: .bool(true)])))
            return LoomRustSession(document: Document(nodes: [Node(kind: .textField, props: [rich])])).root
        }
        let reactions = filtered("reactions")
        let (control, window, editor) = try mount(reactions)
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
        let page = try page("abcde\nfg")
        XCTAssertEqual(page.counter?.style.text, "5")

        let input = try text(of: page.editor)
        input.setSelectedRange(NSRange(location: 8, length: 0))
        try paste("🙂e\u{301}", into: page.editor)
        page.view.updateNow()

        let pasted = try XCTUnwrap(page.view.runtime.value(of: "text")?.asString)
        XCTAssertEqual(Array(pasted.utf16), Array("abcde\nfg🙂e\u{301}".utf16))
        let label = try XCTUnwrap(page.counter)
        XCTAssertEqual(label.style.text, "1")
        XCTAssertEqual(label.style.accessibilityRole, "none")
        XCTAssertNil(page.view.nativeView(for: label))
        XCTAssertFalse(page.control.view.subviews.contains { $0 is LoomAttributedText })
        XCTAssertTrue(page.window.focused === page.editor)
    }

    func testMarkedTextCanCommitWithoutLosingTheCaretOrOverLimitWarning() throws {
        let page = try page("abcdefgh")
        let input = try text(of: page.editor)
        input.setSelectedRange(NSRange(location: 8, length: 0))
        input.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: input.selectedRange())
        XCTAssertTrue(input.hasMarkedText())

        input.insertText("日本語入力法", replacementRange: input.markedRange())
        page.view.updateNow()
        XCTAssertFalse(input.hasMarkedText())
        XCTAssertEqual(input.selectedRange(), NSRange(location: 14, length: 0))
        XCTAssertEqual(page.counter?.style.text, "-1")
        XCTAssertTrue(page.window.focused === page.editor)
    }

    func testTheCounterFollowsTheRealFieldsLineCountAndWidth() throws {
        let line = try page("abcdefghij")
        XCTAssertLessThanOrEqual(try XCTUnwrap(line.view.element(id: "rich-input")).frame.height, 16)
        XCTAssertNil(line.counter)

        let wrapped = try page("abcde\nfg")
        let field = try XCTUnwrap(wrapped.view.element(id: "rich-input"))
        XCTAssertGreaterThan(field.frame.height, 16)
        for width in [300, 220] as [CGFloat] {
            wrapped.view.frame.size.width = width
            wrapped.view.updateNow()
            let label = wrapped.view.rect(of: try XCTUnwrap(wrapped.counter)), input = wrapped.view.rect(of: field)
            XCTAssertEqual(label.maxX, input.maxX + 4, accuracy: 0.5)
            XCTAssertEqual(label.maxY, input.maxY, accuracy: 0.5)
        }
    }

    func testPlainGrowingEditsAnimateTheEditorIntoItsSurfaceSlot() throws {
        let props = [
            Prop(.id, .constant(.string("growing-input"))),
            Prop(.text, .constant(.string(""))),
            Prop(.rich, .constant(.record(["plainGrowing": .bool(true)]))),
        ]
        let element = try XCTUnwrap(LoomRustSession(document: Document(nodes: [Node(kind: .textField, props: props)])).root)
        let (control, window, editor) = try mount(element)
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
        let page = try page("abc")
        XCTAssertNil(page.counter)
    }
}
