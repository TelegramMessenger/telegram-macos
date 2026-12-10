import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ArchivedStickerPacksFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("StickerSettingsUI/Sources/StickerSettingsUI/Loom/stickers.archived.loom"), encoding: .utf8)
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { !$0.style.id.isEmpty }).map { $0.style.id }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(elements(runtime, { $0.style.id == id }).first, id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private static func pack(_ id: String) -> Value {
        .record(["id": .string(id), "collectionKey": .string("0:" + id), "title": .string("Pack " + id), "shortName": .string("short" + id), "count": .int(24), "thumbnail": .string("")])
    }

    private static func packs(_ items: [Value], installedIds: [String: Value] = [:], removingIds: [String: Value] = [:]) -> Value {
        .record(["items": .list(items), "installedIds": .record(installedIds), "removingIds": .record(removingIds)])
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var confirm: (() -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("archivedStickers.packs") { [unowned self] _, _, update in
                self.push = update
                return { self.push = nil }
            }
            libraries.implementAction("archivedStickers.open") { [unowned self] args, _ in
                self.calls.append("open " + args[0].text)
            }
            libraries.implementAction("archivedStickers.remove") { [unowned self] args, _ in
                self.calls.append("remove " + args[0].text)
            }
            libraries.implementAction("ui.confirm") { [unowned self] args, call in
                self.calls.append("confirm " + (args[1] == .null ? "nil" : args[1].text) + " " + args[2].text)
                self.confirm = { call.send(args[0].text, []) }
            }
        }
    }

    private func runtime(_ h: Harness) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, initialState: [:], lazy: false, libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        elements(runtime, { $0.kind == .text }).map { $0.style.text }
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testLoadingThenEmptyThenList() throws {
        let h = Harness()
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), [])
        XCTAssertEqual(elements(runtime, { $0.kind == .spinner }).count, 1)
        h.push?(Self.packs([]))
        XCTAssertEqual(elements(runtime, { $0.kind == .spinner }).count, 0)
        XCTAssertTrue(texts(runtime).contains("ArchivedStickers.Empty"))
        h.push?(Self.packs([Self.pack("1"), Self.pack("2")]))
        XCTAssertEqual(ids(runtime), ["pack-1", "remove-1", "pack-2", "remove-2"])
        XCTAssertTrue(texts(runtime).contains("ArchivedStickers.Description"))
        XCTAssertFalse(texts(runtime).contains("ArchivedStickers.Empty"))
    }

    func testEmptyContentUsesFullWindowHeightBelowNavigation() throws {
        let h = Harness()
        let runtime = try runtime(h)
        let layout = LayoutEngine(measurer: FixedMeasurer())
        let navigationInset: CGFloat = 50
        let loading = try XCTUnwrap(elements(runtime, { $0.kind == .scroll }).first)
        loading.contentInsetTop = navigationInset
        layout.layout(runtime.root, in: CGSize(width: 640, height: 620))
        XCTAssertEqual(loading.maxScrollOffset, 0)

        h.push?(Self.packs([]))
        let empty = try XCTUnwrap(elements(runtime, { $0.kind == .scroll }).first)
        empty.contentInsetTop = navigationInset
        for height in [620, 768] {
            runtime.set("viewportHeight", .int(height))
            _ = runtime.flush()
            layout.layout(runtime.root, in: CGSize(width: 640, height: height))
            XCTAssertEqual(empty.maxScrollOffset, navigationInset)
        }
    }

    func testRestoringLastPackShowsEmptyArchiveAndRemovingInstallationRestoresRows() throws {
        let h = Harness()
        let runtime = try runtime(h)
        let packs = [Self.pack("1"), Self.pack("2")]
        h.push?(Self.packs(packs))
        XCTAssertEqual(ids(runtime), ["pack-1", "remove-1", "pack-2", "remove-2"])
        h.push?(Self.packs(packs, installedIds: ["0:1": .bool(true)]))
        XCTAssertEqual(ids(runtime), ["pack-2", "remove-2"])
        XCTAssertTrue(texts(runtime).contains("ArchivedStickers.Description"))
        XCTAssertFalse(texts(runtime).contains("ArchivedStickers.Empty"))
        h.push?(Self.packs(packs, installedIds: ["0:1": .bool(true), "0:2": .bool(true)]))
        XCTAssertEqual(ids(runtime), [])
        XCTAssertTrue(texts(runtime).contains("ArchivedStickers.Empty"))
        XCTAssertFalse(texts(runtime).contains("ArchivedStickers.Description"))
        XCTAssertEqual(elements(runtime, { $0.kind == .spinner }).count, 0)
        h.push?(Self.packs(packs, installedIds: ["0:2": .bool(true)]))
        XCTAssertEqual(ids(runtime), ["pack-1", "remove-1"])
        XCTAssertFalse(texts(runtime).contains("ArchivedStickers.Empty"))
        h.push?(.null)
        XCTAssertEqual(elements(runtime, { $0.kind == .spinner }).count, 1)
    }

    func testTapOpensAndRemoveAsksFirst() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.packs([Self.pack("1"), Self.pack("2")]))
        try tap(runtime, "pack-1")
        try tap(runtime, "remove-2")
        XCTAssertEqual(h.calls, ["open short1", "confirm nil Chat.Confirm.ActionUndonable"])
        try XCTUnwrap(h.confirm)()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(h.calls.last, "remove 2")
        XCTAssertEqual(runtime.value(of: "removing"), .string(""))
    }

    func testRemovingRowIsDisabled() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.packs([Self.pack("1")], removingIds: ["0:1": .bool(true)]))
        try tap(runtime, "pack-1")
        try tap(runtime, "remove-1")
        XCTAssertEqual(h.calls, [])
    }
}
