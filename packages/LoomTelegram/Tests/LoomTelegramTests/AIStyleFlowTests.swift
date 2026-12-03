import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class AIStyleFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the icon circle (pick a custom emoji through the sticker picker), the name field (title limit) and the instructions field (prompt limit)",
        "Save validates in legacy order: empty name shakes the name, empty instructions shake the instructions, no icon shakes the icon",
        "the display-author switch",
        "Save sends name, instructions, display author and icon; a failure keeps the modal, success closes it",
        "editing an existing style shows Delete Style, which asks for confirmation before deleting",
    ]

    private final class Calls {
        var shakes: [String] = []
        var picks: [[Value]] = []
        var saves: [[Value]] = []
        var deletes: [Value] = []
        var confirmations: [[Value]] = []
        var done = 0
    }

    private func screen(_ calls: Calls, _ state: [String: Value] = [:]) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("TranslateUI/Sources/TranslateUI/Loom/ai.style.edit.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("aiStyle.pickEmoji") { args, _ in calls.picks.append(args) }
        libraries.implementAction("aiStyle.save") { args, _ in calls.saves.append(args) }
        libraries.implementAction("aiStyle.delete") { args, _ in calls.deletes.append(args[0]) }
        libraries.implementAction("ui.shake") { args, _ in calls.shakes.append(args[0].text) }
        libraries.implementAction("ui.confirmOption") { args, _ in calls.confirmations.append(args) }
        libraries.implementAction("ui.done") { _, _ in calls.done += 1 }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["analytics"], .string("chat.ai_editor.style"))
        XCTAssertEqual(document.meta["width"], .int(360))
        let runtime = LoomRuntime(document: document, initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    func testValidationOrderAndCreate() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertNil(element(runtime, "delete"))
        XCTAssertNotNil(element(runtime, "icon"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.shakes, ["name"])
        runtime.set("name", .string("  Pirate "))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.shakes, ["name", "instructions"])
        runtime.set("instructions", .string("Arr\n"))
        XCTAssertTrue(runtime.handle("submit", [.string("name")]))
        XCTAssertEqual(calls.shakes, ["name", "instructions", "icon"])
        XCTAssertTrue(runtime.handle("pickIcon"))
        XCTAssertEqual(calls.picks, [[.string("picked"), .string("icon")]])
        XCTAssertTrue(runtime.handle("picked", [.string("123")]))
        XCTAssertTrue(runtime.handle("toggle", [.string("displayAuthor")]))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.saves, [[.string("saved"), .string("Pirate"), .string("Arr"), .bool(true), .string("123")]])
        XCTAssertTrue(runtime.handle("saved", [.bool(false)]))
        XCTAssertEqual(calls.done, 0)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.saves.count, 2)
        XCTAssertTrue(runtime.handle("saved", [.bool(true)]))
        XCTAssertEqual(calls.done, 1)
    }

    func testEditAndDelete() throws {
        let calls = Calls()
        let runtime = try screen(calls, ["name": .string("Pirate"), "instructions": .string("Arr"), "fileId": .string("5"), "displayAuthor": .bool(true), "canDelete": .bool(true), "button": .record(["title": .string("AIStyleModal.Save")])])
        XCTAssertNotNil(element(runtime, "delete"))
        XCTAssertTrue(runtime.handle("open", [.string("delete")]))
        XCTAssertEqual(calls.confirmations.count, 1)
        XCTAssertEqual(calls.confirmations.first?.first, .string("deleteConfirmed"))
        XCTAssertEqual(calls.confirmations.first?.last, .bool(true))
        XCTAssertEqual(calls.confirmations.first?.count, 6)
        XCTAssertTrue(runtime.handle("deleteConfirmed", [.bool(false)]))
        XCTAssertEqual(calls.deletes, [.bool(false)])
        XCTAssertEqual(calls.done, 1)
        XCTAssertTrue(runtime.handle("toggle", [.string("displayAuthor")]))
        XCTAssertEqual(runtime.value(of: "displayAuthor"), .bool(false))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.saves.first?[3], .bool(false))
        XCTAssertEqual(calls.shakes, [])
    }
}
