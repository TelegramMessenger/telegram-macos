import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram
import LoomUI

final class SelectGiftsFlowTests: XCTestCase {
    private static let legacyBehaviors = [
        "Show the profile's gifts three per row, gifts already in the collection checked",
        "Clicking a gift outside the collection adds it, clicking it again drops it; past the collection limit show Limit Reached and add nothing",
        "Clicking a gift in the collection marks it for removal, clicking it again keeps it",
        "The more menu sorts by value or date and toggles the type and visibility filters, keeping at least one type and one visibility",
        "Scrolling to the bottom loads the next page",
        "Add Gifts hands the added and removed gifts to the caller and closes; the close button closes without a result",
    ]

    private final class Fixture {
        var calls: [(String, [Value])] = []
        var update: ((Value) -> Void)?
    }

    private func gift(_ key: String, collectionIds: Value = .null) -> Value {
        ["id": .string("gift." + key), "key": .string(key), "collectionIds": collectionIds, "height": 130, "toggle": false, "label": .string(key), "glass": false, "surface": "#ffffff", "sticker": "", "backdrop": "", "text": .null, "price": .null, "starsLine": .null, "ribbon": .null, "avatar": "", "premiumBorder": "", "priceBadge": .null, "ton": .null]
    }

    private func state(limit: Int = 500, sorting: String = "date", filter: [String: Value]? = nil) -> Value {
        let all: [String: Value] = ["unlimited": true, "limitedNonUpgradable": true, "limitedUpgradable": true, "unique": true, "displayed": true, "hidden": true]
        return [
            "ready": true,
            "gifts": .list([gift("a"), gift("b", collectionIds: [1, 42]), gift("c", collectionIds: []), gift("d", collectionIds: [3])]),
            "collectionId": 42,
            "sorting": .string(sorting),
            "filter": .record(filter ?? all),
            "limit": .int(limit),
        ]
    }

    private func screen(_ fixture: Fixture, limit: Int = 500, sorting: String = "date", filter: [String: Value]? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.select_gifts.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let initial = state(limit: limit, sorting: sorting, filter: filter)
        libraries.implementSource("selectGifts.state") { _, _, update in
            fixture.update = update
            update(initial)
            return { fixture.update = nil }
        }
        for name in ["selectGifts.loadMore", "selectGifts.sort", "selectGifts.setFilter", "selectGifts.apply", "ui.menu", "ui.done", "ui.toast"] {
            libraries.implementAction(name) { args, _ in
                fixture.calls.append((name, args))
            }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Select.Gifts.Accept"))
        XCTAssertEqual(document.meta["rightButton"], .string("more"))
        XCTAssertEqual(document.meta["analytics"], .string("gifts.collection_picker"))
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(), initialState: [:], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.handle("appear")
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ element: Element) -> [Element] {
        [element] + element.children.flatMap(elements)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        _ = runtime.flush()
        let element = try XCTUnwrap(elements(runtime.root).first { $0.style.id == id }, id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
        _ = runtime.flush()
    }

    private func calls(_ fixture: Fixture, _ name: String) -> [[Value]] {
        fixture.calls.filter { $0.0 == name }.map(\.1)
    }

    func testGiftsShowInRowsOfThree() throws {
        let runtime = try screen(Fixture())
        LayoutEngine(measurer: TextSystem(theme: .light)).layout(runtime.root, in: CGSize(width: 380, height: 400))
        XCTAssertNotNil(elements(runtime.root).first { $0.style.id == "gifts.0" })
        XCTAssertNotNil(elements(runtime.root).first { $0.style.id == "gifts.1" })
        XCTAssertNil(elements(runtime.root).first { $0.style.id == "gifts.2" })
        XCTAssertNotNil(elements(runtime.root).first { $0.style.id == "gift.d" })
        let first = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "gift.a" })
        func horizontalPosition(_ element: Element) -> CGFloat {
            element.frame.minX + (element.parent.map(horizontalPosition) ?? 0)
        }
        XCTAssertEqual(first.frame.width, 106)
        XCTAssertEqual(horizontalPosition(first), 20)
    }

    func testTogglingAddsAndRemovesAndApplyReturnsBoth() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture)
        try tap(runtime, "gift.a")
        try tap(runtime, "gift.c")
        try tap(runtime, "gift.c")
        try tap(runtime, "gift.b")
        XCTAssertEqual(runtime.value(of: "selected"), ["a"])
        XCTAssertEqual(runtime.value(of: "unselected"), ["b"])
        try tap(runtime, "gift.b")
        XCTAssertEqual(runtime.value(of: "unselected"), [])
        try tap(runtime, "gift.b")
        runtime.handle("primary")
        XCTAssertEqual(calls(fixture, "selectGifts.apply").last, [["a"], ["b"]])
        XCTAssertEqual(calls(fixture, "ui.done").count, 1)
        runtime.handle("closeButton")
        XCTAssertEqual(calls(fixture, "ui.done").count, 2)
        XCTAssertEqual(calls(fixture, "selectGifts.apply").count, 1)
    }

    func testLimitShowsToastAndAddsNothing() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, limit: 1)
        try tap(runtime, "gift.a")
        try tap(runtime, "gift.c")
        XCTAssertEqual(runtime.value(of: "selected"), ["a"])
        XCTAssertEqual(calls(fixture, "ui.toast").count, 1)
        try tap(runtime, "gift.b")
        XCTAssertEqual(runtime.value(of: "unselected"), ["b"])
    }

    func testMenuSortsAndKeepsAFilterOfEachKind() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture, sorting: "value", filter: ["unlimited": true, "limitedNonUpgradable": false, "limitedUpgradable": false, "unique": false, "displayed": true, "hidden": false])
        runtime.handle("rightButton")
        XCTAssertEqual(calls(fixture, "ui.menu").last?.first, .string("menuPicked"))
        runtime.handle("menuPicked", ["sort"])
        XCTAssertEqual(calls(fixture, "selectGifts.sort").last, ["date"])
        runtime.handle("menuPicked", ["unlimited"])
        guard case let .record(first)? = calls(fixture, "selectGifts.setFilter").last?.first else { return XCTFail("filter") }
        XCTAssertEqual(first["unlimited"], .bool(true))
        runtime.handle("menuPicked", ["displayed"])
        guard case let .record(second)? = calls(fixture, "selectGifts.setFilter").last?.first else { return XCTFail("filter") }
        XCTAssertEqual(second["displayed"], .bool(false))
        XCTAssertEqual(second["hidden"], .bool(true))
        runtime.handle("menuPicked", ["unique"])
        guard case let .record(third)? = calls(fixture, "selectGifts.setFilter").last?.first else { return XCTFail("filter") }
        XCTAssertEqual(third["unique"], .bool(true))
        XCTAssertEqual(third["unlimited"], .bool(true))
    }

    func testScrollEndLoadsMore() throws {
        let fixture = Fixture()
        let runtime = try screen(fixture)
        runtime.handle("loadMore", [.string("list")])
        XCTAssertEqual(calls(fixture, "selectGifts.loadMore").count, 1)
    }
}
