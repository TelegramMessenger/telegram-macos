import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class DownloadsFlowTests: XCTestCase {
    private func file(_ id: String, status: String, progress: Double = 0, copyProtected: Bool = false, canForward: Bool = true) -> Value {
        .record([
            "id": .string(id), "fileName": .string("\(id).pdf"), "sizeText": .string("1 MB"), "date": .string("Nov 14"),
            "thumb": .string("media:\(id)"), "previewCount": .int(0), "status": .string(status), "progress": .double(progress),
            "copyProtected": .bool(copyProtected), "canForward": .bool(canForward),
        ])
    }

    private func ids(_ value: Value) -> String? {
        if case let .record(record) = value { return record["id"]?.asString }
        return nil
    }

    private func find(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        for child in root.children {
            if let found = find(id, in: child) { return found }
        }
        return nil
    }

    private func count(_ id: String, in root: Element) -> Int {
        (root.style.id == id ? 1 : 0) + root.children.reduce(0) { $0 + count(id, in: $1) }
    }

    func testDownloadsRowsControlsMenusAndClear() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/chatlist.downloads.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        var calls: [String] = []
        var menus: [Value] = []
        var replies: [String: LoomCall] = [:]
        libraries.implementSource("downloads.items") { _, _, update in
            push = update
            return {}
        }
        for name in ["control", "finder", "save", "forward", "goto", "delete"] {
            libraries.implementAction("downloads." + name) { args, _ in calls.append("\(name) \(args[0].text)") }
        }
        libraries.implementAction("downloads.clearRecent") { _, _ in calls.append("clearRecent") }
        libraries.implementAction("ui.menu") { args, call in
            menus.append(args[1])
            replies[args[0].text] = call
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertNil(find("recentHeader", in: runtime.root))

        push?(.record(["ready": .bool(true), "active": .list([file("d1", status: "fetching", progress: 0.4)]), "recent": .list([file("r1", status: "local"), file("r2", status: "local", copyProtected: true, canForward: false)])]))
        _ = runtime.flush()
        XCTAssertNotNil(find("recentHeader", in: runtime.root))
        XCTAssertEqual(count("d1", in: runtime.root), 1)
        XCTAssertEqual(count("r2", in: runtime.root), 1)

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(find(id, in: runtime.root), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        }
        func menu(_ id: String) throws {
            let element = try XCTUnwrap(find(id, in: runtime.root), id)
            runtime.perform(action: try XCTUnwrap(element.style.onMenu, id), on: element)
        }
        try tap("d1")
        try tap("r1")
        try tap("thumb_r1")
        try tap("thumb_d1")
        XCTAssertEqual(calls, ["control d1", "control r1", "control d1"])

        calls = []
        for id in ["d1", "r1", "r2"] {
            let row = try XCTUnwrap(find(id, in: runtime.root))
            XCTAssertEqual(row.style.accessibilityRole, "button")
            XCTAssertEqual(row.style.accessibilityLabel, "\(id).pdf")
            XCTAssertEqual(row.style.accessibilityValue, .string("1 MB • Nov 14"))
            runtime.perform(action: try XCTUnwrap(row.style.onAccessibilityPress), on: row)
        }
        XCTAssertEqual(calls, ["control d1", "control r1", "control r2"])
        XCTAssertTrue(try XCTUnwrap(find("d1", in: runtime.root)).style.accessibilityAction.isEmpty)

        calls = []
        for id in ["r1", "r2"] {
            let row = try XCTUnwrap(find(id, in: runtime.root))
            XCTAssertFalse(row.style.accessibilityAction.isEmpty)
            runtime.perform(action: try XCTUnwrap(row.style.onAccessibilityAction), on: row, arguments: [.int(0)])
        }
        XCTAssertEqual(calls, ["finder r1", "finder r2"])

        calls = []
        try menu("r1")
        let items = try XCTUnwrap(menus.last?.asList)
        let ids = items.compactMap { self.ids($0) }
        XCTAssertEqual(ids, ["save", "finder", "forward", "goto", "delete"])
        replies["rowMenu"]?.send("rowMenu", [.string("finder")])
        replies["rowMenu"]?.send("rowMenu", [.string("delete")])
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(calls, ["finder r1", "delete r1"])

        try menu("r2")
        let restricted = try XCTUnwrap(menus.last?.asList).compactMap { self.ids($0) }
        XCTAssertEqual(restricted, ["goto", "delete"])

        try menu("d1")
        let active = try XCTUnwrap(menus.last?.asList).compactMap { self.ids($0) }
        XCTAssertEqual(active, ["save", "forward", "goto", "delete"])

        calls = []
        let header = try XCTUnwrap(find("recentHeader", in: runtime.root))
        var clear: Element?
        func visit(_ e: Element) { if clear == nil, e.style.onTap != nil { clear = e } else { e.children.forEach(visit) } }
        visit(header)
        runtime.perform(action: try XCTUnwrap(clear?.style.onTap), on: clear)
        XCTAssertEqual(calls, ["clearRecent"])

        push?(.record(["ready": .bool(true), "active": .list([]), "recent": .list([])]))
        _ = runtime.flush()
        XCTAssertNil(find("recentHeader", in: runtime.root))
        XCTAssertNil(find("r1", in: runtime.root))
    }
}
