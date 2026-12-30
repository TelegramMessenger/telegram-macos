#if !os(macOS)
import Foundation
@testable import LoomSignalBridge
import PlatformServices
import XCTest

final class PortableTextEditorLayoutTests: XCTestCase {
    private final class Owner: PlatformTextEditorHost {
        var voided = 0
        func editorLayoutInvalidated() { voided += 1 }
    }

    func testTheOwnerOfATextEditorHearsThatANewWidthVoidsItsLines() {
        let owner = Owner(), editor = PortableTextEditor(size: CGSize(width: 300, height: 80), attributes: [:], rules: .none)
        editor.host = owner
        editor.insertText("a hidden word in a draft", replacementRange: NSRange(location: NSNotFound, length: 0))
        let lines = editor.layout.lineCount
        owner.voided = 0
        editor.redraw(afterEdit: true)
        XCTAssertEqual(owner.voided, 0)
        editor.layout.size = CGSize(width: 60, height: 80)
        XCTAssertGreaterThan(editor.layout.lineCount, lines)
        XCTAssertEqual(owner.voided, 1)
        editor.layout.size = CGSize(width: 60, height: 500)
        XCTAssertEqual(owner.voided, 1)
        editor.layout.invalidate()
        XCTAssertEqual(owner.voided, 2)
        editor.redraw(afterEdit: false)
        XCTAssertEqual(owner.voided, 3)
    }
}
#endif
