import Foundation
import LoomUI
import PlatformServices
@testable import LoomSignalBridge
import XCTest

final class PortableCutTests: XCTestCase {
    private final class Field: PlatformTextEditorHost {
        var copiesItself = true
        var copied: [String] = []
        weak var editor: PlatformTextEditor?

        func copySelection(native: () -> Void) {
            guard copiesItself, let editor else { return native() }
            copied.append((editor.string as NSString).substring(with: editor.selectedRange()))
        }
    }

    private let field = Field()
    private var plain: [String] = []
    private var editor: PlatformTextEditor!

    override func setUp() {
        super.setUp()
        editor = PortableTextEditors().makeEditor(size: CGSize(width: 300, height: 80), attributes: [:], rules: .none)
        editor.host = field
        field.editor = editor
        LoomTypesetEditor.copiesText = { [weak self] in self?.plain.append($0); return true }
        editor.insertText("bold words", replacementRange: NSRange(location: 0, length: 0))
        editor.setSelectedRange(NSRange(location: 0, length: 4))
    }

    override func tearDown() {
        LoomTypesetEditor.copiesText = { _ in false }
        super.tearDown()
    }

    private func perform(_ command: String) {
        _ = (editor.surface as? any LoomPageView)?.documentTextInput?.performCommand(command)
    }

    func testACutIsCopiedByTheField() {
        perform("cut:")
        XCTAssertEqual(field.copied, ["bold"])
        XCTAssertEqual(plain, [])
        XCTAssertEqual(editor.string, " words")
        perform("undo:")
        XCTAssertEqual(editor.string, "bold words")
    }

    func testACutThatTheFieldDoesNotTakeIsPlainText() {
        field.copiesItself = false
        perform("cut:")
        XCTAssertEqual(plain, ["bold"])
        XCTAssertEqual(editor.string, " words")
    }

    func testACopyGoesToOnePlace() {
        perform("copy:")
        XCTAssertEqual(field.copied, ["bold"])
        XCTAssertEqual(plain, [])
        field.copiesItself = false
        perform("copy:")
        XCTAssertEqual(field.copied, ["bold"])
        XCTAssertEqual(plain, ["bold"])
        XCTAssertEqual(editor.string, "bold words")
    }

    func testACutWithNothingSelectedChangesNothing() {
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        perform("cut:")
        XCTAssertEqual(field.copied, [])
        XCTAssertEqual(plain, [])
        XCTAssertEqual(editor.string, "bold words")
    }
}
