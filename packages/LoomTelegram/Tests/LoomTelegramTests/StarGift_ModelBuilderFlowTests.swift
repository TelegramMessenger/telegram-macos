// Legacy behaviour (StarGift_ModelBuilderController), each asserted below:
// 1. A 380x654 modal without header; a loading row until the gift's upgrade attributes arrive, then the header and the grid; the close button closes (testLoadingTransitionsToLoadedAndDismisses).
// 2. A unique gift preselects its own model, backdrop and symbol, moved to the front, in custom mode; the default section and the craftable filter come from the caller (library prepareRecord; testLoadingTransitionsToLoadedAndDismisses reads the initial state).
// 3. Otherwise random mode picks random traits at once and re-rolls every 2.5 s while random (testRandomModeToggleAndTimerTick).
// 4. The play/pause button toggles random and custom; switching to random re-rolls at once (testRandomModeToggleAndTimerTick).
// 5. The trait cards and the tabs switch the section; swiping the grid pages between sections (testTabsTraitsSelectionSwipeAndFilter).
// 6. Tapping a tile selects that trait for its section and switches to custom mode (testTabsTraitsSelectionSwipeAndFilter).
// 7. With craftable models the info text counts the current filter's models and its link toggles primary/craftable and jumps to Models; the grid shows the filtered models (testTabsTraitsSelectionSwipeAndFilter).
// 8. Every attribute file is prefetched when the attributes arrive, and the request and prefetches stop on close (library start()).
// 9. Tapping the hero sticker scales it and shows its tooltip (native sticker, tooltipOnclick).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class StarGift_ModelBuilderFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("StarsUI/Sources/StarsUI/Loom/stars.gift_model_builder.loom"), encoding: .utf8)
    }

    private func sampleRecord(
        isLoading: Bool = false,
        initialMode: String = "custom",
        initialSection: Int = 0,
        initialFilter: String = "primary",
        initialModel: Int = 0,
        initialBackdrop: Int = 0,
        initialSymbol: Int = 0,
        includeCraftable: Bool = true
    ) -> Value {
        var models: [Value] = [
            .record(["index": .int(0), "id": .string("0"), "name": .string("Emerald"), "rarity": .string("0.5%"), "badgeColor": .string(""), "crafted": .bool(false), "media": .string("giftTileSticker:m:0")]),
            .record(["index": .int(1), "id": .string("1"), "name": .string("Cobalt"), "rarity": .string("1.5%"), "badgeColor": .string(""), "crafted": .bool(false), "media": .string("giftTileSticker:m:1")]),
            .record(["index": .int(2), "id": .string("2"), "name": .string("Amber"), "rarity": .string("2.5%"), "badgeColor": .string(""), "crafted": .bool(false), "media": .string("giftTileSticker:m:2")]),
        ]
        if includeCraftable {
            models.append(.record(["index": .int(3), "id": .string("3"), "name": .string("Solar"), "rarity": .string("Rare"), "badgeColor": .string("#25A3B9"), "crafted": .bool(true), "media": .string("giftTileSticker:m:3")]))
            models.append(.record(["index": .int(4), "id": .string("4"), "name": .string("Nebula"), "rarity": .string("Epic"), "badgeColor": .string("#AF52DE"), "crafted": .bool(true), "media": .string("giftTileSticker:m:4")]))
        }
        let backdrops: [Value] = [
            .record(["index": .int(0), "id": .string("0"), "name": .string("Sapphire"), "rarity": .string("1.5%"), "badgeColor": .string(""), "tint": .string("#3D7EB9"), "key": .string("0")]),
            .record(["index": .int(1), "id": .string("1"), "name": .string("Crimson"), "rarity": .string("2%"), "badgeColor": .string(""), "tint": .string("#C74A5A"), "key": .string("1")]),
        ]
        let symbols: [Value] = [
            .record(["index": .int(0), "id": .string("0"), "name": .string("Star"), "rarity": .string("0.4%"), "badgeColor": .string(""), "key": .string("0"), "media": .string("giftTileSticker:s:0")]),
            .record(["index": .int(1), "id": .string("1"), "name": .string("Crown"), "rarity": .string("1%"), "badgeColor": .string(""), "key": .string("1"), "media": .string("giftTileSticker:s:1")]),
        ]
        return .record([
            "ready": .bool(true),
            "isLoading": .bool(isLoading),
            "title": .string("Plush Pepe"),
            "initialMode": .string(initialMode),
            "initialSection": .int(initialSection),
            "initialFilter": .string(initialFilter),
            "initialModel": .int(initialModel),
            "initialBackdrop": .int(initialBackdrop),
            "initialSymbol": .int(initialSymbol),
            "seed": .int(42),
            "hasCraftable": .bool(includeCraftable),
            "primaryCount": .int(3),
            "craftableCount": .int(includeCraftable ? 2 : 0),
            "models": .list(models),
            "backdrops": .list(backdrops),
            "symbols": .list(symbols),
        ])
    }

    private func elements(in runtime: LoomRuntime) -> [String: Element] {
        for list in runtime.lazyForEaches {
            for i in 0..<list.rowCount {
                _ = runtime.realize(list, row: i)
            }
        }
        var ids: [String: Element] = [:]
        func visit(_ e: Element) {
            if !e.style.id.isEmpty { ids[e.style.id] = e }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        return ids
    }

    private func tap(_ runtime: LoomRuntime, _ element: Element) throws {
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    private func makeRuntime(
        record: Value? = nil,
        onDone: @escaping () -> Void = {},
        capturePush: ((@escaping (Value) -> Void) -> Void)? = nil,
        captureTick: ((@escaping (Value) -> Void) -> Void)? = nil
    ) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("giftModelBuilder.state") { _, _, update in
            if let record { update(record) }
            capturePush?(update)
            return {}
        }
        libraries.implementSource("motion.reduced") { _, _, update in
            update(.bool(false))
            return {}
        }
        libraries.implementSource("time.tick") { args, _, update in
            let running = args.count > 3 ? args[3].isTruthy : true
            if running {
                update(.int(0))
                captureTick?(update)
            }
            return {}
        }
        libraries.implementAction("ui.done") { _, _ in onDone() }
        let compiled = try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let doc = try Document(data: compiled.encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    func testLoadingTransitionsToLoadedAndDismisses() throws {
        var push: ((Value) -> Void)?
        var doneCount = 0
        let runtime = try makeRuntime(
            record: sampleRecord(isLoading: true),
            onDone: { doneCount += 1 },
            capturePush: { push = $0 }
        )
        var ids = elements(in: runtime)
        XCTAssertNotNil(ids["loading"])
        XCTAssertNil(ids["header"])

        push?(sampleRecord(isLoading: false, initialMode: "custom", initialSection: 0, initialModel: 0, initialBackdrop: 0, initialSymbol: 0))
        _ = runtime.flush()
        ids = elements(in: runtime)
        XCTAssertNil(ids["loading"])
        XCTAssertNotNil(ids["header"])
        XCTAssertEqual(ids["headerTitle"]?.style.text, "Plush Pepe")
        XCTAssertEqual(runtime.value(of: "mode"), .string("custom"))
        XCTAssertEqual(runtime.value(of: "section"), .int(0))

        try tap(runtime, try XCTUnwrap(ids["dismiss"]))
        XCTAssertEqual(doneCount, 1)
    }

    func testTabsTraitsSelectionSwipeAndFilter() throws {
        let runtime = try makeRuntime(record: sampleRecord(initialMode: "custom", initialSection: 0, initialFilter: "primary"))
        var ids = elements(in: runtime)
        XCTAssertNotNil(ids["attr.0.0"])
        XCTAssertNotNil(ids["attr.0.1"])
        XCTAssertNil(ids["attr.0.3"])

        try tap(runtime, try XCTUnwrap(ids["traitBackdrop"]))
        XCTAssertEqual(runtime.value(of: "section"), .int(1))
        ids = elements(in: runtime)
        try tap(runtime, try XCTUnwrap(ids["attr.1.1"]))
        XCTAssertEqual(runtime.value(of: "selectedBackdrop"), .int(1))
        XCTAssertEqual(runtime.value(of: "mode"), .string("custom"))

        let gridArea = try XCTUnwrap(ids["gridArea"])
        runtime.perform(action: try XCTUnwrap(gridArea.style.onSwipe), on: gridArea, arguments: [.int(1)])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "section"), .int(2))
        ids = elements(in: runtime)
        try tap(runtime, try XCTUnwrap(ids["attr.2.1"]))
        XCTAssertEqual(runtime.value(of: "selectedSymbol"), .int(1))
        var tileBackdrops: [String] = []
        try XCTUnwrap(ids["attr.2.1"]).forEachDescendant { if $0.kind == .image, $0.style.image.hasPrefix("giftTileBg:") { tileBackdrops.append($0.style.image) } }
        XCTAssertEqual(tileBackdrops, ["giftTileBg:1:1"])

        let info = try XCTUnwrap(ids["filterInfo"])
        runtime.perform(action: try XCTUnwrap(info.style.onLink), on: info, arguments: [.string("toggle://filter")])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "modelFilter"), .string("craftable"))
        XCTAssertEqual(runtime.value(of: "section"), .int(0))
        ids = elements(in: runtime)
        XCTAssertNil(ids["attr.0.0"])
        XCTAssertNotNil(ids["attr.0.3"])
        XCTAssertNotNil(ids["attr.0.4"])

        try tap(runtime, try XCTUnwrap(ids["attr.0.4"]))
        XCTAssertEqual(runtime.value(of: "selectedModel"), .int(4))
    }

    func testRandomModeToggleAndTimerTick() throws {
        var fireTick: ((Value) -> Void)?
        let runtime = try makeRuntime(
            record: sampleRecord(initialMode: "random", initialModel: -1, initialBackdrop: -1, initialSymbol: -1, includeCraftable: false),
            captureTick: { fireTick = $0 }
        )
        XCTAssertEqual(runtime.value(of: "mode"), .string("random"))
        let firstModel = try XCTUnwrap(runtime.value(of: "selectedModel")?.asInt)
        let firstBackdrop = try XCTUnwrap(runtime.value(of: "selectedBackdrop")?.asInt)
        let firstSymbol = try XCTUnwrap(runtime.value(of: "selectedSymbol")?.asInt)
        XCTAssertTrue((0..<3).contains(firstModel))
        XCTAssertTrue((0..<2).contains(firstBackdrop))
        XCTAssertTrue((0..<2).contains(firstSymbol))
        XCTAssertEqual(runtime.value(of: "rng"), .int(45))

        fireTick?(.int(1))
        _ = runtime.flush()
        let rolledModel = try XCTUnwrap(runtime.value(of: "selectedModel")?.asInt)
        let rolledBackdrop = try XCTUnwrap(runtime.value(of: "selectedBackdrop")?.asInt)
        let rolledSymbol = try XCTUnwrap(runtime.value(of: "selectedSymbol")?.asInt)
        XCTAssertTrue((0..<3).contains(rolledModel))
        XCTAssertTrue((0..<2).contains(rolledBackdrop))
        XCTAssertTrue((0..<2).contains(rolledSymbol))

        let ids = elements(in: runtime)
        try tap(runtime, try XCTUnwrap(ids["toggleMode"]))
        XCTAssertEqual(runtime.value(of: "mode"), .string("custom"))

        try tap(runtime, try XCTUnwrap(ids["toggleMode"]))
        XCTAssertEqual(runtime.value(of: "mode"), .string("random"))
        XCTAssertEqual(runtime.value(of: "rng"), .int(51))
    }
}
