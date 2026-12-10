import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram
import LoomUI

/*
 Legacy behaviour of the plain chat folder captions in the generic AppMenu bridge (ChatListRowItem "Add to Folder" submenu, ChatListRowLoomMenu.folderCaption), each covered below:
 1. A plain folder title was a native caption view centred in the row, 1 pt higher than the menu's attributed-title text; the folder item now sends its title as spans with "spansTop": 0, so the text keeps the caption's position.
 2. Other attributed menu titles keep their 2 pt top padding, and plain titles keep "textTop".
*/
final class MenuFolderCaptionFlowTests: XCTestCase {
    private func texts(_ items: [Value]) throws -> [Element] {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let source = try String(contentsOf: packages.appendingPathComponent("InputDataUI/Sources/InputDataUI/Loom/ui.menu.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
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

    func testEmojiPackFooterRendersTwoLinesWithALinkStyledPackCount() throws {
        let title = "This message contains\nemoji from 1 pack"
        let footerSpans: Value = .list([
            .record(["text": .string("This message contains\nemoji from ")]),
            .record(["text": .string("1 pack"), "color": .string("#168acdff"), "weight": .string("bold")]),
        ])
        let rows = try texts([
            .record(["title": .string("Reply"), "full": .bool(true), "spans": spans("Reply")]),
            .record(["separator": .bool(true)]),
            .record(["title": .string(title), "full": .bool(true), "spans": footerSpans, "lottie": .string("menu_smile"),
                     "height": .int(39), "wrap": .int(0), "textTop": .int(4)]),
        ])
        XCTAssertEqual(rows.count, 2)
        let reply = try XCTUnwrap(rows.first)
        let footer = try XCTUnwrap(rows.last)
        let textSystem = TextSystem(theme: .light)
        let singleLineHeight = textSystem.measureText(reply, maxWidth: 250).height
        XCTAssertEqual(reply.style.lineLimit, 1)
        XCTAssertEqual(footer.style.spans, footerSpans)
        XCTAssertEqual(textSystem.measureText(footer, maxWidth: 250).height, 2 * singleLineHeight)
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
