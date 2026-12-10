import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class NewThemeFlowTests: XCTestCase {
    private final class Calls {
        var events: [String] = []
        var creation: ((Value) -> Void)?
        var close: ((Value) -> Void)?
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.newtheme.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("newTheme.suggestedName") { _, _, update in
            calls.events.append("suggestedName")
            update(.record([
                "adjective": .string("Azure"),
                "accent": .record(["r": .int(100), "g": .int(170), "b": .int(225)]),
                "colors": .list([.record(["name": .string("Sky"), "r": .int(100), "g": .int(170), "b": .int(225)])]),
            ]))
            return {}
        }
        libraries.implementSource("newTheme.create") { args, _, update in
            guard !args[0].text.isEmpty else {
                update(.string("idle"))
                return {}
            }
            calls.events.append("create \(args[0].text) \(args[1].text)")
            calls.creation = update
            return { calls.creation = nil }
        }
        libraries.implementAction("newTheme.export") { args, _ in calls.events.append("export \(args[0].text)") }
        libraries.implementAction("ui.shake") { args, _ in calls.events.append("shake \(args[0].text)") }
        libraries.implementAction("ui.info") { args, _ in calls.events.append("info \(args[0].text)") }
        libraries.implementAction("ui.done") { _, _ in calls.events.append("done") }
        libraries.implementSource("ui.after") { args, _, update in
            update(.bool(false))
            if args[0].asDouble == 0.2 {
                calls.events.append("after 0.2")
                calls.close = update
                return { calls.close = nil }
            }
            update(.bool(true))
            return {}
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "NewTheme.Title")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["analytics"], .string("settings.appearance.theme_creation"))
        XCTAssertEqual(document.meta["button"], .string("NewTheme.Create"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(in element: Element, matching: (Element) -> Bool) -> [Element] {
        var result: [Element] = []
        func visit(_ current: Element) {
            if matching(current) { result.append(current) }
            current.children.forEach(visit)
        }
        visit(element)
        return result
    }

    private func find(in element: Element, matching: (Element) -> Bool) -> Element? {
        if matching(element) { return element }
        for child in element.children {
            if let match = find(in: child, matching: matching) { return match }
        }
        return nil
    }

    private func nameField(_ runtime: LoomRuntime) throws -> Element {
        try XCTUnwrap(find(in: runtime.root) { $0.style.id == "name" })
    }

    private func edit(_ runtime: LoomRuntime, _ text: String) throws {
        runtime.writeBinding(try nameField(runtime), .string(text))
        _ = runtime.flush()
    }

    private func submitField(_ runtime: LoomRuntime) throws {
        let field = try nameField(runtime)
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
        _ = runtime.flush()
    }

    func testSuggestedNameAndFooter() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let field = try nameField(runtime)
        XCTAssertEqual(field.style.placeholder, "NewTheme.Placeholder")
        XCTAssertEqual(runtime.value(of: "name"), .string("Azure Sky"))
        XCTAssertNotNil(find(in: runtime.root) { $0.style.text == "NewTheme.Desc" })
        XCTAssertEqual(calls.events, ["suggestedName"])
    }

    func testEmptyNameShowsAnInlineErrorAndEditingClearsIt() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try edit(runtime, "")
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "invalid"), .bool(true))
        XCTAssertNotNil(find(in: runtime.root) { $0.style.text == "NewTheme.EmptyTextError" })
        try edit(runtime, " \t")
        try submitField(runtime)
        XCTAssertEqual(runtime.value(of: "submittedName"), .string(""))
        XCTAssertEqual(calls.events, ["suggestedName", "shake name", "shake name"])
        try edit(runtime, "A real name")
        XCTAssertEqual(runtime.value(of: "invalid"), .bool(false))
        XCTAssertNil(find(in: runtime.root) { $0.style.text == "NewTheme.EmptyTextError" })
    }

    func testSuccessfulCreateExportsTheSubmittedNameAndThenCloses() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try edit(runtime, "Evening Sky")
        try submitField(runtime)
        XCTAssertTrue(runtime.handle("primary"))
        try edit(runtime, "Another Name")
        XCTAssertEqual(runtime.value(of: "submittedName"), .string("Evening Sky"))
        XCTAssertEqual(calls.events, ["suggestedName", "create Evening Sky 1"])

        try XCTUnwrap(calls.creation)(.string("created"))
        _ = runtime.flush()
        XCTAssertEqual(calls.events, ["suggestedName", "create Evening Sky 1", "export Evening Sky", "after 0.2"])
        XCTAssertEqual(runtime.value(of: "creation"), .string("created"))
        XCTAssertEqual(runtime.value(of: "closeReady"), .bool(false))
        try XCTUnwrap(calls.close)(.bool(true))
        _ = runtime.flush()
        XCTAssertEqual(calls.events.last, "done")
        XCTAssertEqual(runtime.value(of: "closeReady"), .bool(true))
    }

    func testFailedCreateShowsTheErrorAndCanRetryTheSameName() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        try XCTUnwrap(calls.creation)(.string("failed"))
        XCTAssertEqual(runtime.value(of: "submittedName"), .string(""))
        XCTAssertEqual(calls.events, ["suggestedName", "create Azure Sky 1", "info UnknownError"])

        try submitField(runtime)
        XCTAssertEqual(runtime.value(of: "submittedName"), .string("Azure Sky"))
        XCTAssertEqual(calls.events.last, "create Azure Sky 2")
        try XCTUnwrap(calls.creation)(.string("failed"))
        XCTAssertEqual(runtime.value(of: "submittedName"), .string(""))
        XCTAssertEqual(calls.events.suffix(2), ["create Azure Sky 2", "info UnknownError"])
    }

    func testCancelledProgressLeavesTheFormOpenWithoutAnError() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try submitField(runtime)
        try XCTUnwrap(calls.creation)(.string("cancelled"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "name"), .string("Azure Sky"))
        XCTAssertEqual(runtime.value(of: "submittedName"), .string(""))
        XCTAssertEqual(runtime.value(of: "creation"), .string("idle"))
        XCTAssertEqual(calls.events, ["suggestedName", "create Azure Sky 1"])
    }

    func testFormMatchesLegacyKeysLimitCounterAndOrder() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let initial = elements(in: runtime.root) { $0.kind == .textField || $0.kind == .text }
        XCTAssertEqual(initial.map(\.kind), [.textField, .text])
        XCTAssertEqual(initial[0].style.id, "name")
        XCTAssertFalse(initial[0].style.secure)
        XCTAssertEqual(initial[0].style.placeholder, "NewTheme.Placeholder")
        XCTAssertEqual(initial[1].style.text, "NewTheme.Desc")

        try edit(runtime, "")
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        let invalid = elements(in: runtime.root) { $0.kind == .textField || $0.kind == .text }
        XCTAssertEqual(invalid.map(\.kind), [.textField, .text, .text])
        XCTAssertEqual(invalid[1].style.text, "NewTheme.EmptyTextError")
        XCTAssertEqual(invalid[2].style.text, "NewTheme.Desc")

        try edit(runtime, String(repeating: "a", count: 70))
        let nearLimit = elements(in: runtime.root) { $0.kind == .textField || $0.kind == .text }
        XCTAssertEqual(nearLimit.map(\.kind), [.textField, .text, .text])
        XCTAssertEqual(nearLimit[1].style.text, "30")
        XCTAssertEqual(nearLimit[2].style.text, "NewTheme.Desc")
    }
}
