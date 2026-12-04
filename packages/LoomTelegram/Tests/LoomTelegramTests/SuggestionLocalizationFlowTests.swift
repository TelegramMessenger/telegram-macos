import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class SuggestionLocalizationFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "header: the suggestion header in the suggested language over the same header in the app language",
        "rows: English and the suggested language as radio rows, title in its own language, subtitle in English, swapped first for nl/es/it/de/pt",
        "initial pick: the suggested language when swapped, otherwise English; the picked row shows the check",
        "row click: picks that language and moves the check",
        "OK: closes, marks the suggestion seen, and downloads and applies the picked language behind the progress modal",
        "Other: closes, marks the suggestion seen and pushes the language list",
        "not closable: Escape and outside clicks leave it open",
    ]
    private var calls: [String] = []

    private func row(_ id: String, _ code: String) -> Value {
        .record(["id": .string(id), "code": .string(code), "title": .string(id + " title"), "subtitle": .string(id + " subtitle")])
    }

    private func makeRuntime(initial: String, swap: Bool) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.language.suggestion.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let rows = [row("en", "en"), row("current", "de")]
        let state: Value = .record([
            "ready": .bool(true), "title": .string("Sprache wählen"), "subtitle": .string("Choose your language"),
            "rows": .list(swap ? rows.reversed() : rows), "initial": .string(initial), "other": row("other", ""),
        ])
        libraries.implementSource("suggestLanguage.state") { _, _, update in
            update(state)
            return {}
        }
        libraries.implementAction("suggestLanguage.apply") { [unowned self] args, _ in self.calls.append("apply:" + args[0].text) }
        libraries.implementAction("suggestLanguage.other") { [unowned self] _, _ in self.calls.append("other") }
        libraries.implementAction("ui.done") { [unowned self] _, _ in self.calls.append("done") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("app.language_suggestion"))
        XCTAssertEqual(doc.meta["closable"], .bool(false))
        XCTAssertEqual(doc.meta["returnKeyPassthrough"], .bool(true))
        XCTAssertEqual(doc.meta["button"], .string("Modal.OK"))
        XCTAssertEqual(doc.meta["header"], .bool(false))
        XCTAssertEqual(doc.meta["size"], .string("fixed"))
        XCTAssertNil(doc.meta["contentFlowsBehind"])
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return found
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    private func checked(_ runtime: LoomRuntime, _ id: String) -> Bool {
        guard let row = find(runtime, id) else { return false }
        var found = false
        func visit(_ e: Element) { if e.kind == .image && e.style.image == "icon.generalSelect" { found = true }; e.children.forEach(visit) }
        visit(row)
        return found
    }

    func testHeaderRowsAndTheInitialCheck() throws {
        XCTAssertEqual(Self.legacyBehaviour.count, 7)
        let swapped = try makeRuntime(initial: "de", swap: true)
        var texts: [String] = []
        func collect(_ e: Element) { if e.kind == .text { texts.append(e.style.text) }; e.children.forEach(collect) }
        collect(swapped.root)
        XCTAssertTrue(texts.contains("Sprache wählen"))
        XCTAssertTrue(texts.contains("Choose your language"))
        XCTAssertTrue(texts.contains("current title"))
        XCTAssertTrue(texts.contains("en subtitle"))
        XCTAssertTrue(checked(swapped, "current"))
        XCTAssertFalse(checked(swapped, "en"))
        XCTAssertFalse(checked(swapped, "other"))
        let english = try makeRuntime(initial: "en", swap: false)
        XCTAssertTrue(checked(english, "en"))
        XCTAssertFalse(checked(english, "current"))
    }

    func testPickingMovesTheCheck() throws {
        let runtime = try makeRuntime(initial: "en", swap: false)
        try tap(runtime, "current")
        XCTAssertTrue(checked(runtime, "current"))
        XCTAssertFalse(checked(runtime, "en"))
        XCTAssertTrue(calls.isEmpty)
    }

    func testOkAppliesTheInitialLanguage() throws {
        let runtime = try makeRuntime(initial: "de", swap: true)
        XCTAssertNotNil(find(runtime, "en"))
        XCTAssertNotNil(find(runtime, "current"))
        XCTAssertNotNil(find(runtime, "other"))
        XCTAssertTrue(runtime.handle("primary", []))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["done", "apply:de"])
    }

    func testPickingARowChangesWhatOkApplies() throws {
        let runtime = try makeRuntime(initial: "en", swap: false)
        try tap(runtime, "current")
        XCTAssertTrue(runtime.handle("primary", []))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["done", "apply:de"])
    }

    func testOtherOpensTheLanguageListAndCloses() throws {
        let runtime = try makeRuntime(initial: "en", swap: false)
        try tap(runtime, "other")
        XCTAssertEqual(calls, ["done", "other"])
    }
}
