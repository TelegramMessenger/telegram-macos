import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class ModalOptionSetFlowTests: XCTestCase {
    private final class Picker {
        private final class Results {
            var values: [Value] = []
        }

        let runtime: LoomRuntime
        let returnHandler: String
        private let received = Results()
        var results: [Value] { received.values }

        init(single: Bool, selection: [Bool] = [false, true, false, false]) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("InputDataUI/Sources/InputDataUI/Loom/input.options.loom")
            let source = try String(contentsOf: url, encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: url.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
            XCTAssertEqual(document.meta["analytics"], .string("app.option_picker"))
            returnHandler = try XCTUnwrap(document.meta["returnKey"]?.asString)
            libraries.implementAction("ui.done") { [weak received] args, _ in
                received?.values.append(args[0])
            }
            let options: [Value] = [
                .record(["title": .string("Duplicate"), "editable": .bool(true)]),
                .record(["title": .string("Duplicate"), "editable": .bool(false)]),
                .record(["title": .string("Other"), "editable": .bool(true)]),
                .record(["title": .string("Unavailable"), "editable": .bool(false)]),
            ]
            runtime = LoomRuntime(document: document, initialState: [
                "options": .list(options),
                "selection": .list(selection.map(Value.bool)),
                "selectOne": .bool(single),
                "heading": .string("Additional actions"),
            ], libraries: libraries, trust: .app)
        }

        var selection: Value? { runtime.value(of: "selection") }

        private func element(_ id: String, under node: Element) -> Element? {
            if node.style.id == id { return node }
            for child in node.children {
                if let found = element(id, under: child) { return found }
            }
            return nil
        }

        func tap(_ index: Int, disabled: Bool = false) throws {
            _ = runtime.flush()
            let row = try XCTUnwrap(element("option-\(index)", under: runtime.root))
            XCTAssertEqual(row.style.disabled, disabled)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        }
    }

    func testSingleSelectionKeepsTheActiveChoiceAndReturnSubmitsOnce() throws {
        let picker = try Picker(single: true)
        try picker.tap(1, disabled: true)
        XCTAssertEqual(picker.selection, .list([.bool(false), .bool(true), .bool(false), .bool(false)]))
        try picker.tap(2)
        try picker.tap(2)
        try picker.tap(3, disabled: true)
        XCTAssertTrue(picker.runtime.handle(picker.returnHandler))
        XCTAssertTrue(picker.runtime.handle("primary"))
        try picker.tap(0)
        let expected: Value = .list([.bool(false), .bool(false), .bool(true), .bool(false)])
        XCTAssertEqual(picker.results, [expected])
        XCTAssertEqual(picker.selection, expected)
    }

    func testMultipleSelectionPreservesInputOrderAndDisabledRows() throws {
        let picker = try Picker(single: false)
        try picker.tap(2)
        try picker.tap(0)
        try picker.tap(2)
        try picker.tap(1, disabled: true)
        try picker.tap(3, disabled: true)
        XCTAssertTrue(picker.runtime.handle("primary"))
        XCTAssertTrue(picker.runtime.handle(picker.returnHandler))
        XCTAssertEqual(picker.results, [.list([.bool(true), .bool(true), .bool(false), .bool(false)])])
    }

    func testDismissalFallsThroughToTheModalWithoutSubmitting() throws {
        let picker = try Picker(single: false)
        try picker.tap(0)
        XCTAssertFalse(picker.runtime.handle("close"))
        XCTAssertTrue(picker.results.isEmpty)
    }
}
