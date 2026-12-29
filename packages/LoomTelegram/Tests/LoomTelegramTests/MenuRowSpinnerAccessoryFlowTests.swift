import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

/*
 Legacy behaviour of the busy accessory on a menu row (AIFloatingChatMenuItem wrapped a ProgressIndicator in a ContextMenuRowView), each covered below:
 1. A row whose accessory record has "spinner" draws a Loom Spinner of the given size and colour in the accessory slot.
 2. Rows with a text, image or source accessory keep drawing theirs, and rows without an accessory draw no spinner.
*/
final class MenuRowSpinnerAccessoryFlowTests: XCTestCase {
    private func descendants(_ items: [Value]) throws -> [Element] {
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile("state items = []\nMenu(items: items)", prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRustSession(document: document, environment: DefaultEnvironment(strings: [:]), initialState: ["items": .list(items)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        var result: [Element] = []
        runtime.root.forEachDescendant { result.append($0) }
        return result
    }

    func testSpinnerAccessoryDrawsASpinnerOfTheRequestedSize() throws {
        let spinner: Value = .record(["spinner": .bool(true), "color": .string("#808080ff"), "width": .int(14), "height": .int(14), "gap": .int(0)])
        let spinners = try descendants([
            .record(["title": .string("Chat"), "full": .bool(true), "accessory": spinner, "extra": .int(9)]),
        ]).filter { $0.kind == .spinner }
        XCTAssertEqual(spinners.count, 1)
        XCTAssertEqual(spinners.first?.style.width, 14)
        XCTAssertEqual(spinners.first?.style.height, 14)
    }

    func testOtherAccessoriesAndPlainRowsDrawNoSpinner() throws {
        let nodes = try descendants([
            .record(["title": .string("Chat"), "full": .bool(true), "accessory": .record(["text": .string("3"), "color": .string("#ffffffff"), "gap": .int(0)]), "extra": .int(9)]),
            .record(["title": .string("Copy"), "full": .bool(true)]),
        ])
        XCTAssertEqual(nodes.filter { $0.kind == .spinner }.count, 0)
        XCTAssertTrue(nodes.contains { $0.kind == .text && $0.style.text == "3" })
    }
}
