import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class SettingsSearchFlowTests: XCTestCase {
    private func item(_ id: Int, _ title: String, _ breadcrumbs: [String], _ icon: String) -> Value {
        return .record(["id": .string(String(id)), "title": .string(title), "breadcrumbs": .list(breadcrumbs.map(Value.string)), "icon": .string(icon)])
    }

    func testSearchScreenShowsResultsOpensAndClearsThroughTheLibrary() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.root.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        var calls: [String] = []
        libraries.implementSource("settingsSearch.results") { _, _, update in
            push = update
            return {}
        }
        libraries.implementAction("settingsSearch.open") { args, _ in calls.append("open \(args[0].text)") }
        libraries.implementAction("settingsSearch.clearRecent") { _, _ in calls.append("clear") }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["structuralAnimation"]?.asDouble, 0.2)
        XCTAssertEqual(doc.meta["background"]?.asString, "clear")
        XCTAssertEqual(doc.meta["acceptsFocus"]?.isTruthy, false)
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertNil(runtime.root.firstDescendant { $0.style.id == "search-results" })
        runtime.set("searching", .bool(true))
        _ = runtime.flush()

        func overlay() throws -> Element {
            try XCTUnwrap(runtime.root.firstDescendant { $0.style.id == "search-results" })
        }
        func find(_ id: String) -> Element? {
            guard let overlay = try? overlay() else { return nil }
            return overlay.firstDescendant { $0.style.id == id }
        }
        func all(_ match: (Element) -> Bool) -> [Element] {
            guard let overlay = try? overlay() else { return [] }
            var out: [Element] = []
            func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
            visit(overlay)
            return out
        }
        func tap(_ id: String) throws {
            let e = try XCTUnwrap(find(id), id)
            runtime.perform(action: try XCTUnwrap(e.style.onTap), on: e)
        }
        func placeholder() throws -> Element {
            let text = try XCTUnwrap(all { $0.kind == .text && $0.style.text.contains("SettingsSearch.EmptyItem") }.first)
            return try XCTUnwrap(text.parent)
        }

        XCTAssertEqual(try placeholder().style.opacity, 1)
        XCTAssertEqual(try placeholder().style.animation, 0)

        push?(.record(["items": .list([
            item(1, "Edit Profile", [], "profile"),
            item(2, "Username", ["Edit Profile"], "profile"),
            item(3, "Saved Messages", [], "savedMessages"),
            item(4, "Privacy and Security", [], "privacy"),
        ]), "recentIds": .list(["1", "2", "3", "4"]), "sequence": .int(1)]))
        _ = runtime.flush()
        let rows = try XCTUnwrap(runtime.lazyForEaches.first)
        XCTAssertEqual(rows.rowCount, 4)
        XCTAssertTrue(rows.children.isEmpty)
        runtime.realizeFixtureRows()

        XCTAssertEqual(try placeholder().style.opacity, 0)
        XCTAssertEqual(try placeholder().style.offsetY, 25)
        XCTAssertEqual(try placeholder().style.animation, 0)
        XCTAssertNotNil(find("clear"))
        XCTAssertEqual(all { $0.kind == .image }.map { $0.style.image }, ["icon.settingsProfile", "icon.settingsPrivacy"])
        let titles = all { $0.kind == .text && $0.style.padding.top == 10 }
        XCTAssertEqual(titles.map { $0.style.padding.leading }, [38, 28, 5, 38])
        XCTAssertEqual(titles.map { $0.style.padding.trailing }, [46, 12, 35, 46])

        try tap("2")
        try tap("clear")
        XCTAssertEqual(calls, ["open 2", "clear"])

        push?(.record(["items": .list([item(5, "Notifications and Sounds", [], "notifications")]), "sequence": .int(2)]))
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        XCTAssertNil(find("clear"))
        XCTAssertNil(find("1"))
        XCTAssertNotNil(find("5"))
        let viewport = try XCTUnwrap(all { $0.kind == .scroll }.first)
        let resultList = try XCTUnwrap(viewport.children.first)
        XCTAssertEqual(viewport.style.opacity, 1)
        XCTAssertEqual(viewport.style.animation, 0.2, accuracy: 0.0001)
        XCTAssertEqual(resultList.style.animation, 0)

        let order: Value = .list(["4", "1", "3", "3", "99", "42949672961"])
        push?(.record(["recentIds": order, "sequence": .int(2)]))
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        XCTAssertNotNil(find("5"))

        push?(.record(["items": .list([
            item(4, "Privacy and Security", [], "privacy"),
            item(3, "Saved Messages", [], "savedMessages"),
            item(1, "Edit Profile", [], "profile"),
            item(42_949_672_961, "Arabic", [], "language"),
        ]), "recentIds": order, "sequence": .int(3)]))
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        XCTAssertEqual(all { ["1", "3", "4", "99", "42949672961"].contains($0.style.id) }.map { $0.style.id }, ["1", "3", "4"])
        XCTAssertNotNil(find("clear"))

        push?(.record(["items": .list([]), "sequence": .int(4)]))
        _ = runtime.flush()
        XCTAssertNil(find("5"))
        XCTAssertEqual(viewport.style.opacity, 0)
        XCTAssertEqual(try placeholder().style.opacity, 1)
        XCTAssertEqual(try placeholder().style.offsetY, 0)
        XCTAssertEqual(try placeholder().style.animation, 0.2, accuracy: 0.0001)

        runtime.set("searching", .bool(false))
        _ = runtime.flush()
        XCTAssertNil(runtime.root.firstDescendant { $0.style.id == "search-results" })
    }
}

private extension Element {
    func firstDescendant(_ match: (Element) -> Bool) -> Element? {
        if match(self) { return self }
        for child in children {
            if let found = child.firstDescendant(match) { return found }
        }
        return nil
    }
}
