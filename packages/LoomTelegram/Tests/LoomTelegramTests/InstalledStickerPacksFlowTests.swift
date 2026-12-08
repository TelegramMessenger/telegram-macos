import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class InstalledStickerPacksFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("StickerSettingsUI/Sources/StickerSettingsUI/Loom/stickers.installed.loom"), encoding: .utf8)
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

    private static func state(suggest: String = "installed", featuredCount: Int = 3, featuredUnread: Int = 2, hasEmoji: Bool = true, quick: String = "emoji:5", packs: [String] = ["1", "2", "3"]) -> Value {
        .record([
            "ready": .bool(true), "suggest": .string(suggest), "loop": .bool(true), "dynamicOrder": .bool(false),
            "featuredCount": .int(featuredCount), "featuredUnread": .int(featuredUnread), "hasEmoji": .bool(hasEmoji),
            "quick": .string(quick), "quickLabel": .string(""),
            "packs": .list(packs.map { .record(["id": .string($0), "title": .string("Pack " + $0), "shortName": .string("s" + $0), "count": .int(10), "thumbnail": .string("")]) }),
        ])
    }

    private final class Harness {
        var calls: [String] = []
        var push: ((Value) -> Void)?
        var confirm: (() -> Void)?
        var menu: ((Value) -> Void)?
        let libraries = LoomTelegramLibraries.registry()

        init() {
            libraries.implementSource("installedStickers.state") { [unowned self] _, _, update in
                self.push = update
                return { self.push = nil }
            }
            for name in ["setSuggest", "setLoop", "toggleDynamicOrder", "openFeatured", "openArchived", "openCustomEmoji", "setupQuickReaction", "openPack", "removePack", "movePack"] {
                libraries.implementAction("installedStickers." + name) { [unowned self] args, _ in
                    self.calls.append(([name] + args.map { $0.text }).joined(separator: " "))
                }
            }
            libraries.implementAction("ui.confirm") { [unowned self] args, call in
                self.calls.append("confirm " + args[2].text + " " + args[3].text)
                self.confirm = { call.send(args[0].text, []) }
            }
            libraries.implementAction("ui.menu") { [unowned self] args, call in
                let choices = (args[1].asList ?? []).compactMap { item -> String? in
                    guard case let .record(fields) = item else { return nil }
                    return fields["title"]?.asString
                }
                self.calls.append("menu " + choices.joined(separator: ", "))
                self.menu = { value in call.send(args[0].text, [value]) }
            }
            libraries.implementAction("ui.reveal") { [unowned self] args, _ in
                self.calls.append("reveal " + args[0].text)
            }
        }
    }

    private func runtime(_ h: Harness, focus: String = "") throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: h.libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, environment: try EnglishFlowEnvironment(), initialState: ["focus": .string(focus)], lazy: false, libraries: h.libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func pump(_ runtime: LoomRuntime) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
    }

    func testCompilesOnlyForApps() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testPaintsStaticRowsAndSkeletonBeforeSourceEmits() throws {
        let h = Harness()
        let runtime = try runtime(h)
        XCTAssertEqual(renderedFlowTexts(runtime), [
            "Suggest Stickers by Emoji", "All Sets", "Loop Animated Stickers", "Trending Stickers",
            "Archived Stickers", "Custom Emoji", "Quick Reaction", "Dynamic Pack Order",
            "Recently used sticker sets will be displayed above the older ones.", "STICKER SETS",
            "Create your own sticker sets using the @stickers bot.\n\nClick on a sticker to view and add the whole set.",
        ])
        let before = ids(runtime)
        XCTAssertTrue(before.contains("suggest"))
        XCTAssertTrue(before.contains("loopAnimatedStickers"))
        XCTAssertTrue(before.contains("trending"))
        XCTAssertTrue(before.contains("trendingLoading"))
        XCTAssertTrue(before.contains("archived"))
        XCTAssertTrue(before.contains("customEmoji"))
        XCTAssertTrue(before.contains("quickReaction"))
        XCTAssertTrue(before.contains("quickReactionLoading"))
        XCTAssertTrue(before.contains("dynamicPackOrder"))
        XCTAssertEqual(before.filter { $0.hasPrefix("pack-skeleton-") }, ["pack-skeleton-0", "pack-skeleton-1", "pack-skeleton-2", "pack-skeleton-3", "pack-skeleton-4"])
        XCTAssertFalse(elements(runtime, { if case let .record(r) = $0.style.gradient { return r["type"] == .string("shimmer") }; return false }).isEmpty)
        try tap(runtime, "quickReaction")
        pump(runtime)
        XCTAssertEqual(h.calls, [])
    }

    func testRowsFollowTheState() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state())
        let all = ids(runtime)
        XCTAssertEqual(all.filter { !$0.hasPrefix("remove-") }, ["suggest", "loopAnimatedStickers", "trending", "archived", "customEmoji", "quickReaction", "quickReactionIcon", "dynamicPackOrder", "pack-1", "pack-2", "pack-3"])
        let orderInfo = "Recently used sticker sets will be displayed above the older ones."
        let packInfo = "Create your own sticker sets using the @stickers bot.\n\nClick on a sticker to view and add the whole set."
        XCTAssertEqual(renderedFlowTexts(runtime), [
            "Suggest Stickers by Emoji", "My Sets", "Loop Animated Stickers", "Trending Stickers", "2",
            "Archived Stickers", "Custom Emoji", "Quick Reaction", "Dynamic Pack Order", orderInfo, "STICKER SETS",
            "Pack 1", "10 stickers", "Pack 2", "10 stickers", "Pack 3", "10 stickers", packInfo,
        ])
        h.push?(Self.state(suggest: "none", featuredCount: 0, hasEmoji: false, quick: "", packs: []))
        XCTAssertEqual(ids(runtime), ["suggest", "loopAnimatedStickers", "archived", "dynamicPackOrder"])
        XCTAssertEqual(renderedFlowTexts(runtime), [
            "Suggest Stickers by Emoji", "None", "Loop Animated Stickers", "Archived Stickers",
            "Dynamic Pack Order", orderInfo, "STICKER SETS", packInfo,
        ])
        h.push?(Self.state(featuredUnread: -1))
        XCTAssertEqual(elements(runtime, { $0.style.id == "trendingLoading" }).count, 1)
    }

    func testActions() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state())
        for id in ["loopAnimatedStickers", "trending", "archived", "customEmoji", "quickReaction", "dynamicPackOrder", "pack-2"] {
            try tap(runtime, id)
        }
        pump(runtime)
        XCTAssertEqual(h.calls, ["setLoop false", "openFeatured", "openArchived", "openCustomEmoji", "setupQuickReaction quickReactionIcon", "toggleDynamicOrder", "openPack s2"])
        h.calls = []
        try tap(runtime, "suggest")
        pump(runtime)
        XCTAssertEqual(h.calls, ["menu All Sets, My Sets, None"])
        try XCTUnwrap(h.menu)(.string("none"))
        pump(runtime)
        XCTAssertEqual(h.calls.last, "setSuggest none")
    }

    func testRemoveAsksAndReorderMoves() throws {
        let h = Harness()
        let runtime = try runtime(h)
        h.push?(Self.state())
        try tap(runtime, "remove-3")
        pump(runtime)
        XCTAssertEqual(h.calls, ["confirm This sticker set will be archived. You can quickly restore it later from the Archived Stickers section. Delete"])
        try XCTUnwrap(h.confirm)()
        pump(runtime)
        XCTAssertEqual(h.calls.last, "removePack 3")
        XCTAssertTrue(runtime.handle("reorder", [.int(0), .int(2)]))
        pump(runtime)
        XCTAssertEqual(h.calls.last, "movePack 1 3 true")
        XCTAssertEqual(ids(runtime).filter { $0.hasPrefix("pack-") }, ["pack-2", "pack-3", "pack-1"])
    }

    func testFocusRevealsTheRow() throws {
        let h = Harness()
        let runtime = try runtime(h, focus: "suggest")
        h.push?(Self.state())
        _ = runtime.handle("appear")
        pump(runtime)
        XCTAssertTrue(h.calls.contains("reveal suggest"))
    }
}
