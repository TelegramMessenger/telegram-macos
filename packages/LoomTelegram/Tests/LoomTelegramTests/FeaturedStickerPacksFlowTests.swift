import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class FeaturedStickerPacksFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("StickerSettingsUI/Sources/StickerSettingsUI/Loom/stickers.featured.loom"), encoding: .utf8)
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

    private static func pack(_ id: String, thumbnail: String = "") -> Value {
        .record(["id": .string(id), "collectionKey": .string("0:" + id), "title": .string("Pack " + id), "shortName": .string("short" + id), "count": .int(24), "thumbnail": .string(thumbnail)])
    }

    private static func packs(_ items: [Value], installedIds: [String: Value] = [:]) -> Value {
        .record(["ready": .bool(true), "items": .list(items), "installedIds": .record(installedIds)])
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("featuredStickers.packs") { [unowned self] _, _, update in
                self.push = update
                return { self.push = nil }
            }
            libraries.implementAction("featuredStickers.open") { [unowned self] args, _ in
                self.calls.append("open " + args[0].text)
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

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testRowsInServerOrderWithTheInstallStateIcon() throws {
        let h = Harness()
        let runtime = try runtime(h)
        XCTAssertEqual(ids(runtime), [])
        h.push?(Self.packs([Self.pack("1", thumbnail: "sticker:5"), Self.pack("2"), Self.pack("3")], installedIds: ["0:2": .bool(true), "1:3": .bool(true)]))
        XCTAssertEqual(ids(runtime), ["pack-1", "add-1", "pack-2", "add-2", "pack-3", "add-3"])
        XCTAssertEqual(elements(runtime, { $0.kind == .image && $0.style.id.hasPrefix("add-") }).map { $0.style.image }, ["icon.stickersAddFeatured", "icon.stickersAddedFeatured", "icon.stickersAddFeatured"])
        XCTAssertEqual(elements(runtime, { $0.kind == .media }).map { $0.style.image }, ["sticker:5"])
        let texts = elements(runtime, { $0.kind == .text }).map { $0.style.text }
        XCTAssertTrue(texts.contains("Pack 2"))
        XCTAssertTrue(texts.contains("Stickers.Set.Count1_other"))
    }

    func testEmptyListShowsNoCard() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.packs([]))
        XCTAssertEqual(ids(runtime), [])
        XCTAssertTrue(elements(runtime, { $0.kind == .text }).isEmpty)
    }

    func testTappingAPackOpensItsPreview() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.packs([Self.pack("1"), Self.pack("2")], installedIds: ["0:2": .bool(true)]))
        try tap(runtime, "pack-2")
        try tap(runtime, "pack-1")
        XCTAssertEqual(h.calls, ["open short2", "open short1"])
    }
}
