import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class MenuRowSpinnerAccessoryFlowTests: XCTestCase {
    private func descendants(_ items: [Value], keys label: @escaping (String) -> String = LoomKeyNames.label) throws -> [Element] {
        let libraries = LoomTelegramLibraries.registry().merged(with: LoomLibraries([LoomLibrary(name: "keys", summary: "", functions: [LoomFunction("label", ["text"], summary: "")])]))
        libraries.implement("keys.label") { .string(label($0[0].text)) }
        let prelude = LoomPrelude.telegram.replacingOccurrences(of: "keyLabel(", with: "keys.label(")
        let document = try Document(data: LoomCompiler.compile("import keys\nstate items = []\nMenu(items: items)", prelude: prelude, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), initialState: ["items": .list(items)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        var result: [Element] = []
        runtime.root.forEachDescendant { result.append($0) }
        return result
    }

    func testSpinnerAccessoryDrawsASpinnerOfTheRequestedSize() throws {
        let spinner: Value = .record(["spinner": .bool(true), "color": .string("#808080ff"), "width": .int(14), "height": .int(14), "gap": .int(0)])
        let spinners = try descendants([.record(["title": .string("Chat"), "full": .bool(true), "accessory": spinner, "extra": .int(9)])]).filter { $0.kind == .spinner }
        XCTAssertEqual(spinners.map { [$0.style.width, $0.style.height] }, [[14, 14]])
    }

    func testOtherAccessoriesAndPlainRowsDrawNoSpinner() throws {
        let nodes = try descendants([.record(["title": .string("Chat"), "full": .bool(true), "accessory": .record(["text": .string("3"), "color": .string("#ffffffff"), "gap": .int(0)]), "extra": .int(9)]),
            .record(["title": .string("Copy"), "full": .bool(true)])])
        XCTAssertEqual(nodes.filter { $0.kind == .spinner }.count, 0)
        XCTAssertTrue(nodes.contains { $0.kind == .text && $0.style.text == "3" })
    }

    func testAPhoneRowKeepsNoPlaceForAnyShortcut() throws {
        XCTAssertEqual(LoomKeyNames.touchLabel("(⌘)"), "")
        for (key, label) in ["⌘C", "⇧⌘↩", "⌃⌥⌫", "⌦", "↩", "→", "F5", "R", "Space"].flatMap({ key in [LoomKeyNames.touchLabel, LoomKeyNames.controlLabel, LoomKeyNames.label].map { (key, $0) } }) {
            let rows = try [key, ""].map { key in try descendants([.record(["title": .string("Copy"), "key": .string(key), "full": .bool(true)])], keys: label).map { [$0.style.text ?? "", "\($0.style.minWidth ?? 0)"] } }
            XCTAssertEqual(rows[0] == rows[1], label("(⌘)") == "", key)
            XCTAssertEqual(rows[0].contains { $0[0] == label(key) } && rows[0].contains { $0[1] == "20.0" }, label("(⌘)") != "", key)
        }
    }
}
