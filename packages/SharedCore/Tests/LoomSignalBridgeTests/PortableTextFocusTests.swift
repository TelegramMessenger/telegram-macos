#if !os(macOS)
import Foundation
import LoomCompiler
import LoomCore
import LoomUI
import PlatformServices
import PlatformTestSupport
import XCTest
@testable import LoomNavigation
@testable import LoomSignalBridge

final class PortableTextFocusTests: XCTestCase {
    private let nowhere = NSRange(location: NSNotFound, length: 0)

    private func makeEditor(in window: PortableWindow) -> (LoomTypesetEditor, LoomView) {
        let view = LoomView(document: Document(nodes: [Node(kind: .spacer)]), frame: CGRect(x: 0, y: 0, width: 200, height: 40), trust: .app), editor = LoomTypesetEditor()
        editor.attach(to: view)
        window.root.addSubview(view)
        return (editor, view)
    }

    private final class Rules: PlatformTextEditorHost {}

    private final class System: DesktopAccessibility {
        var caret: TimeInterval?
        override var caretBlinkInterval: TimeInterval? { caret }
    }

    func testTheCaretTakesTheSpeedOfTheSystemAtEachFocusAndEachReturnToTheProgram() {
        let previous = Platform.current, system = System(source: StandInAccessibility()), input = LoomPortableInput.shared, rules = Rules()
        Platform.install(Platform.headless(accessibility: system))
        defer { Platform.install(previous) }
        let window = PortableWindow(size: CGSize(width: 200, height: 100)), editor = PortableTextEditor(size: CGSize(width: 200, height: 40), attributes: [:], rules: rules)
        editor.view.frame = CGRect(x: 0, y: 0, width: 200, height: 40)
        window.root.addSubview(editor.view)
        window.isKeyWindow = true
        let focus = { [nil, editor.view].forEach { window.makeFirstResponder($0) } }, comeBack = { [false, true].forEach { input.isActive = $0 } }
        for (arrive, answer, milliseconds) in [(focus, 1.2, 1200), (focus, 0, nil), (comeBack, 0.8, 800), (comeBack, 0, nil), (comeBack, nil, 500)] as [(() -> Void, TimeInterval?, Double?)] {
            system.caret = answer
            arrive()
            XCTAssertEqual(editor.view.subviews.count, 2)
            XCTAssertEqual(editor.view.subviews.last?.blink.map { (($0.upperBound - $0.lowerBound) * 1000).rounded() }, milliseconds)
        }
    }

    func testAWindowComposesOnlyWhileTheFocusedEditorHoldsMarkedText() {
        let window = PortableWindow(size: CGSize(width: 200, height: 100)), (editor, view) = makeEditor(in: window)
        XCTAssertFalse(window.isComposingText)
        window.makeFirstResponder(view)
        editor.insert("a", replacing: nowhere)
        XCTAssertFalse(window.isComposingText)

        editor.mark("ni", selecting: NSRange(location: 2, length: 0), replacing: nowhere)
        XCTAssertEqual(editor.markedRange, NSRange(location: 1, length: 2))
        XCTAssertTrue(window.isComposingText)
        editor.insert("你", replacing: nowhere)
        XCTAssertEqual(editor.string, "a你")
        XCTAssertFalse(window.isComposingText)

        editor.mark("ha", selecting: NSRange(location: 2, length: 0), replacing: nowhere)
        XCTAssertTrue(window.isComposingText)
        window.makeFirstResponder(nil)
        XCTAssertFalse(window.isComposingText)
    }

    func testTheFocusedEditorCountsAsTextWhileItMayBeEdited() {
        let window = PortableWindow(size: CGSize(width: 200, height: 100)), (editor, view) = makeEditor(in: window)
        XCTAssertFalse(window.hasEditableTextResponder || window.hasTextResponder || window.isEditingText)
        window.makeFirstResponder(view)
        XCTAssertTrue(window.hasEditableTextResponder && window.hasTextResponder && window.isEditingText)

        editor.isEditable = false
        XCTAssertFalse(window.hasEditableTextResponder || window.hasTextResponder || window.isEditingText)
        editor.isEditable = true
        window.makeFirstResponder(window.root)
        XCTAssertFalse(window.hasEditableTextResponder || window.hasTextResponder || window.isEditingText)
    }

    func testAFieldOfADocumentStillCountsAsText() throws {
        let window = PortableWindow(size: CGSize(width: 200, height: 100))
        let view = LoomView(document: try LoomCompiler.compile("state text = \"\"\nVStack {\nTextField(\"Name\", text: $text).id(\"field\")\nSearchField(\"Name\", text: $text).id(\"search\")\n}"), frame: CGRect(x: 0, y: 0, width: 200, height: 80), trust: .app)
        window.root.addSubview(view)
        view.updateNow()
        window.makeFirstResponder(view)
        XCTAssertFalse(window.hasEditableTextResponder || window.hasTextResponder)
        XCTAssertTrue(view.focusField(id: "field"))
        XCTAssertTrue(window.hasEditableTextResponder && window.hasTextResponder && window.isEditingText)
        XCTAssertFalse(window.isComposingText || window.hasSearchFieldResponder)
        XCTAssertTrue(view.focusField(id: "search") && window.hasSearchFieldResponder)
    }
}
#endif
