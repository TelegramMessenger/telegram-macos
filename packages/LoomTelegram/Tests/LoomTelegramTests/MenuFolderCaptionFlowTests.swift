import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

/*
 Legacy behaviour of the plain chat folder captions in the generic AppMenu bridge (ChatListRowItem "Add to Folder" submenu, ChatListRowLoomMenu.folderCaption), each covered below:
 1. A plain folder title was a native caption view centred in the row, 1 pt higher than the menu's attributed-title text; the folder item now sends its title as spans with "spansTop": 0, so the text keeps the caption's position.
 2. Other attributed menu titles keep their 2 pt top padding, and plain titles keep "textTop".
*/
final class MenuFolderCaptionFlowTests: XCTestCase {
    private func texts(_ items: [Value]) throws -> [Element] {
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile("state items = []\nMenu(items: items)", prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), initialState: ["items": .list(items)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        var result: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == .text { result.append($0) } }
        return result
    }

    private func spans(_ text: String) -> Value {
        .list([.record(["text": .string(text)])])
    }

    func testFolderCaptionSpansKeepTheNativeCaptionPosition() throws {
        let rows = try texts([
            .record(["title": .string("Work"), "full": .bool(true), "spans": spans("Work"), "spansTop": .int(0), "checked": .bool(true)]),
            .record(["title": .string("Reply"), "full": .bool(true), "spans": spans("Reply")]),
            .record(["title": .string("Copy"), "full": .bool(true)]),
        ])
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].style.padding.top, 0)
        XCTAssertEqual(rows[1].style.padding.top, 2)
        XCTAssertEqual(rows[2].style.padding.top, 2)
    }
}
