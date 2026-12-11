import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

/*
 Legacy behaviour of WidgetStickersController (WidgetStickersController.swift), each covered below:
 1. A Suggest Stickers By Emoji title over None, My Sets and All Sets buttons; the button of the current mode is selected (accent text, active icon) and each button sets its mode.
 2. A Trending Stickers title over up to three random featured packs, each an animated thumbnail with the pack title, sharing the width.
 3. Clicking a pack previews it (the library then swaps that pack for another random one).
 4. The description's Trending Stickers link opens the featured packs.
*/
final class WidgetStickersFlowTests: XCTestCase {
    private final class Calls {
        var update: ((Value) -> Void)?
        var actions: [String] = []
    }

    private func screen(_ calls: Calls) throws -> (LoomRuntime, Document) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("WidgetUI/Sources/WidgetUI/Loom/widget.stickers.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("widgetStickers.state") { _, _, update in
            calls.update = update
            return { calls.actions.append("stopped") }
        }
        libraries.implementAction("widgetStickers.setMode") { args, _ in calls.actions.append("mode:" + args[0].text) }
        libraries.implementAction("widgetStickers.preview") { args, _ in calls.actions.append("preview:" + args[0].text) }
        libraries.implementAction("widgetStickers.openTrending") { _, _ in calls.actions.append("trending") }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let strings = ["EmptyChat.Stickers": "Suggest Stickers By Emoji", "EmptyChat.Stickers.None": "None", "EmptyChat.Stickers.MySets": "My Sets", "EmptyChat.Stickers.AllSets": "All Sets", "EmptyChat.Stickers.Trending": "Trending Stickers"]
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), initialState: [:], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, document)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(element(id, in: runtime))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func texts(in runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var result: [String] = []
        runtime.root.forEachDescendant { if $0.kind == .text { result.append($0.style.text) } }
        return result
    }

    private func images(in runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var result: [String] = []
        runtime.root.forEachDescendant { if !$0.style.image.isEmpty { result.append($0.style.image) } }
        return result
    }

    private func pack(_ id: Int) -> Value {
        .record(["id": .int(id), "title": .string("Pack \(id)"), "nativeKey": .int(id)])
    }

    private func state(mode: Int, packs: [Int], randomOrder: [Int]? = nil) -> Value {
        .record([
            "mode": .int(mode),
            "packs": .list(packs.map(pack)),
            "randomOrder": .list((randomOrder ?? Array(packs.indices)).map(Value.int)),
        ])
    }

    func testModes() throws {
        let calls = Calls()
        let (runtime, document) = try screen(calls)
        XCTAssertEqual(document.meta["analytics"], .string("widget.stickers"))
        XCTAssertEqual(document.meta["ready"], .string("data"))
        XCTAssertTrue(texts(in: runtime).contains("Suggest Stickers By Emoji"))
        XCTAssertNil(element("none", in: runtime))
        calls.update?(state(mode: 2, packs: [1, 2, 3]))
        for text in ["None", "My Sets", "All Sets", "Trending Stickers"] {
            XCTAssertTrue(texts(in: runtime).contains(text), text)
        }
        XCTAssertEqual(Array(images(in: runtime).prefix(3)), ["widgetStickers.none", "widgetStickers.mysets.active", "widgetStickers.allsets"])
        XCTAssertEqual(element("installed", in: runtime)?.style.accessibilityLabel, "My Sets")
        try tap("none", in: runtime)
        try tap("installed", in: runtime)
        try tap("all", in: runtime)
        XCTAssertEqual(calls.actions, ["mode:none", "mode:installed", "mode:all"])
        calls.update?(state(mode: 1, packs: [1, 2, 3]))
        XCTAssertEqual(Array(images(in: runtime).prefix(3)), ["widgetStickers.none", "widgetStickers.mysets", "widgetStickers.allsets.active"])
    }

    func testPacksAndPreview() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls)
        calls.update?(state(mode: 1, packs: [1, 2, 3, 4], randomOrder: [1, 0, 2, 3]))
        for id in ["1", "2", "3"] {
            XCTAssertNotNil(element("pack." + id, in: runtime), id)
            XCTAssertTrue(texts(in: runtime).contains("Pack " + id))
        }
        XCTAssertNil(element("pack.4", in: runtime))
        XCTAssertEqual(images(in: runtime).filter { $0.hasPrefix("widgetStickers:") }, ["widgetStickers:2", "widgetStickers:1", "widgetStickers:3"])
        try tap("pack.2", in: runtime)
        XCTAssertEqual(calls.actions, ["preview:2"])
        calls.update?(state(mode: 1, packs: [5]))
        XCTAssertNotNil(element("pack.2", in: runtime))
        XCTAssertNil(element("pack.5", in: runtime))
        XCTAssertTrue(runtime.handle("packAdded", [.string("2"), pack(5)]))
        XCTAssertNil(element("pack.2", in: runtime))
        XCTAssertNotNil(element("pack.5", in: runtime))
        XCTAssertEqual(images(in: runtime).filter { $0.hasPrefix("widgetStickers:") }, ["widgetStickers:5", "widgetStickers:1", "widgetStickers:3"])
    }

    func testTrendingLink() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls)
        XCTAssertNotNil(element("desc", in: runtime))
        XCTAssertTrue(runtime.handle("link", [.string("trending")]))
        XCTAssertEqual(calls.actions, ["trending"])
    }
}
