import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChatHistoryFlowTests: XCTestCase {
    static let listBehaviour = [
        "chat.history.list is a bottom-anchored ScrollView with one lazy List; it owns scrolling, so there are no TableView placeholder rows and no window shifts",
        "ChatLoomHistoryList sends every item oldest first (the TableView's order reversed), keyed by a stable id per TableRowItem.stableId, at the item's height rounded up",
        "every row is Media(\"chathistory:<key>\") hosting the legacy row view of that item, reused from a per-class pool",
        "structural animation 0.2 s: inserts and resizes animate as additive residuals around the E-138 anchor; the bottom pin follows new and growing rows",
    ]

    private func row(_ key: Int, _ height: Double) -> Value {
        .record(["k": .int(key), "h": .double(height)])
    }

    private func media(_ runtime: LoomRuntime) -> [Element] {
        _ = runtime.flush()
        var found: [Element] = []
        runtime.root.forEachDescendant { if $0.style.image.hasPrefix("chathistory:") { found.append($0) } }
        return found
    }

    private func listScreen() throws -> LoomRuntime {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let source = try String(contentsOf: packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.history.list.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["background"], .string("clear"))
        XCTAssertEqual(document.meta["structuralAnimation"]?.asDouble, 0.2)
        XCTAssertEqual(document.meta["acceptsFocus"], .bool(false))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func realizedList(_ runtime: LoomRuntime) throws -> Element {
        _ = runtime.flush()
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        for i in 0..<list.rowCount { _ = runtime.realize(list, row: i) }
        return list
    }

    func testTheListIsABottomAnchoredScrollViewWithOneLazyList() throws {
        let runtime = try listScreen()
        runtime.set("rows", .list([row(1, 44), row(2, 120.5), row(3, 30)]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.root.kind, .scroll)
        XCTAssertEqual(runtime.lazyForEaches.count, 1)
        XCTAssertEqual(runtime.lazyForEaches.first?.rowCount, 3)
    }

    func testListRowsAreHostedRowsWithTheirHeights() throws {
        let runtime = try listScreen()
        runtime.set("rows", .list([row(1, 44), row(2, 120.5), row(3, 30)]))
        _ = try realizedList(runtime)
        let rows = media(runtime)
        XCTAssertEqual(rows.map(\.style.image), ["chathistory:1", "chathistory:2", "chathistory:3"])
        XCTAssertEqual(rows.map(\.style.id), ["m1", "m2", "m3"])
        XCTAssertEqual(rows.map { $0.style.height.map(Double.init) }, [44, 120.5, 30])
    }

    func testAnInsertAtTheBottomKeepsTheRealizedRowsOfTheOthers() throws {
        let runtime = try listScreen()
        runtime.set("rows", .list([row(1, 44), row(2, 50)]))
        _ = try realizedList(runtime)
        let before = media(runtime)
        runtime.set("rows", .list([row(1, 44), row(2, 50), row(3, 30)]))
        let list = try realizedList(runtime)
        XCTAssertEqual(list.rowCount, 3)
        let after = media(runtime)
        XCTAssertEqual(after.map(\.style.image), ["chathistory:1", "chathistory:2", "chathistory:3"])
        XCTAssertTrue(after[0] === before[0])
        XCTAssertTrue(after[1] === before[1])
    }
}
