import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class PremiumStatusFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Status loads the selected file or clear option, shows expiry and returns the tapped file or collectible with the tile origin.",
        "The status menu offers five timeouts and the debug Focus Filter. Clear has no timer menu.",
        "Quick reaction taps return any builtin or custom choice and close the picker; the caller shows the Premium notice for a non-Premium custom choice after the picker closes.",
        "Quick reaction context menus save the default (custom emoji too, without a Premium check) or copy the emoji while leaving the picker open. Clearing recent reactions refreshes from the source.",
        "Pack tabs scroll to their section. Show more expands the status or pack section. Install and unlock differ for free and Premium packs. A pack can be removed from its tab menu.",
        "Installed pack tabs can be reordered. Featured pack tabs cannot.",
        "Typed search and category search refresh the list. Reset restores browsing. Escape resets search first and dismisses from browsing.",
        "Abandoned choices and duplicate taps do not produce a second selection."
    ]

    private final class Calls {
        var actions: [(String, [Value])] = []
        var searches: [[Value]] = []
        var searchStops = 0
        var catalogStops = 0
        var rejectsChoice = false
        var catalogUpdates: ((Value) -> Void)?

        func arguments(_ name: String) -> [[Value]] {
            actions.filter { $0.0 == name }.map { $0.1 }
        }
    }

    private func runtime(mode: String = "status", premium: Bool = true, expiry: Int = 0) throws -> (LoomRuntime, Calls) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("EntertainmentUI/Sources/EntertainmentUI/Loom/premium.status.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let calls = Calls()
        let libraries = LoomTelegramLibraries.registry()
        let sections = mode == "status" ? [
            section("recent", [item("clear", selected: expiry == 0, clear: true), item("emoji", selected: expiry > 0)] + (0..<39).map { item("status\($0)") }, expiry: expiry),
            section("collectibles", [item("gift")], title: "COLLECTIBLES")
        ] : [
            section("recent", [item("builtin", custom: false)]),
            section("recentlyUsed", [item("custom")], title: "RECENTLY USED", clearRecent: true)
        ]
        let packs: [Value] = [
            section("one", [item("one")], title: "One", pack: true),
            section("two", [item("two")], title: "Two", pack: true),
            section("featured", (0..<25).map { item("featured\($0)") }, title: "Featured", pack: true, installed: false),
            section("locked", [item("locked")], title: "Locked", pack: true, locked: true)
        ]
        libraries.implementSource("premiumStatus.catalog") { _, _, update in
            calls.catalogUpdates = update
            update(.record([
                "ready": true,
                "premium": .bool(premium),
                "focusFilter": true,
                "recentTab": true,
                "focusTitle": "Apply for Focus Filter",
                "focusNotice": "Focus Filter notice",
                "sections": .list(sections + packs),
                "packs": .list(packs),
                "categories": [["id": "love", "title": "Love", "emoji": "❤️"]]
            ]))
            return { calls.catalogStops += 1 }
        }
        libraries.implementSource("premiumStatus.search") { args, _, update in
            calls.searches.append(args)
            let matches = args == ["heart", ""] || args == ["", "love"]
            update(.record(["loading": .bool(args == ["pending", ""]), "items": matches ? [self.item("match")] : []]))
            return { calls.searchStops += 1 }
        }
        libraries.implementSource("motion.reduced") { _, _, update in
            update(false)
            return {}
        }
        libraries.implement("premiumStatus.duration") { args in .string("duration:" + args[0].text) }
        libraries.implementAction("premiumStatus.choose") { args, call in
            calls.actions.append(("premiumStatus.choose", args))
            call.send(args[0].text, [calls.rejectsChoice ? .null : .string("choice:" + args[1].text)])
        }
        for name in ["premiumStatus.setQuick", "premiumStatus.copy", "premiumStatus.clearRecent", "premiumStatus.install",
                     "premiumStatus.movePack", "premiumStatus.removePack", "premiumStatus.openPremium", "premiumStatus.applyFocus",
                     "ui.alert", "ui.menu", "ui.done", "ui.focus", "ui.reveal", "ui.pass"] {
            libraries.implementAction(name) { args, _ in calls.actions.append((name, args)) }
        }
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let document = try Document(data: compiled.encoded())
        let runtime = LoomRuntime(document: document, initialState: ["mode": .string(mode)], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, calls)
    }

    private func item(_ id: String, custom: Bool = true, selected: Bool = false, clear: Bool = false) -> Value {
        ["id": .string(id), "media": .string("sticker:" + id), "label": .string(id), "custom": .bool(custom),
         "selected": .bool(selected), "clear": .bool(clear), "locked": false]
    }

    private func section(
        _ id: String, _ items: [Value], title: String = "", expiry: Int? = nil, clearRecent: Bool = false,
        pack: Bool = false, installed: Bool = true, locked: Bool = false
    ) -> Value {
        ["id": .string(id), "items": .list(items), "title": .string(title), "expiry": expiry.map(Value.int) ?? .null,
         "pack": .bool(pack), "installed": .bool(installed), "locked": .bool(locked), "collapsed": .bool(!installed || locked),
         "clearRecent": .bool(clearRecent), "media": "sticker:tab"]
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    private func interact(_ runtime: LoomRuntime, _ id: String, menu: Bool = false) throws {
        let element = try XCTUnwrap(element(runtime, id), id)
        let action = try XCTUnwrap(menu ? element.style.onMenu : element.style.onTap, id)
        runtime.perform(action: action, on: element)
        drainReplies(runtime)
    }

    private func event(_ runtime: LoomRuntime, _ name: String, _ args: [Value] = []) {
        XCTAssertTrue(runtime.handle(name, args))
        drainReplies(runtime)
    }

    private func drainReplies(_ runtime: LoomRuntime) {
        let drained = expectation(description: "Loom action replies")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
        _ = runtime.flush()
    }

    func testRejectedSelectionCanBeRetriedWithoutDismissing() throws {
        let (runtime, calls) = try runtime()
        calls.rejectsChoice = true
        try interact(runtime, "emoji.recent.emoji")
        XCTAssertEqual(runtime.value(of: "choosing"), false)
        XCTAssertTrue(calls.arguments("ui.done").isEmpty)
        calls.rejectsChoice = false
        try interact(runtime, "emoji.recent.emoji")
        XCTAssertEqual(calls.arguments("ui.done"), [["choice:emoji"]], legacyBehaviors[7])
    }

    func testStatusSelectionAndCollectibleResult() throws {
        for (expiry, choice, section) in [(0, "clear", "recent"), (7200, "emoji", "recent"), (0, "gift", "collectibles")] {
            let (runtime, calls) = try runtime(expiry: expiry)
            let tile = "emoji.\(section).\(choice)"
            XCTAssertEqual(element(runtime, "emoji.recent." + (expiry > 0 ? "emoji" : "clear"))?.style.accessibilityValue, "1", legacyBehaviors[0])
            var labels: [String] = []
            runtime.root.forEachDescendant { if $0.kind == .text { labels.append($0.style.text) } }
            XCTAssertTrue(labels.contains(expiry > 0 ? "CUSTOMSTATUS.EXPIRES" : "CUSTOMSTATUS.EXPIRES.PROMO"), legacyBehaviors[0])
            try interact(runtime, tile)
            try interact(runtime, tile)
            XCTAssertEqual(calls.arguments("premiumStatus.choose"), [["chosen", .string(choice), .null, .string(tile)]])
            XCTAssertEqual(calls.arguments("ui.done"), [[.string("choice:" + choice)]], legacyBehaviors[7])
            XCTAssertEqual(runtime.value(of: "finishing"), true)
        }
    }

    func testStatusMenuTimersFocusAndClear() throws {
        let timers: [Value] = [3600, 7200, 28800, 86400, 172800]
        for timeout in timers {
            let (runtime, calls) = try runtime()
            try interact(runtime, "emoji.recent.clear", menu: true)
            XCTAssertTrue(calls.arguments("ui.menu").isEmpty, legacyBehaviors[1])
            try interact(runtime, "emoji.recent.emoji", menu: true)
            let menu = try XCTUnwrap(calls.arguments("ui.menu").first)
            XCTAssertEqual(LoomMenuItem.parse(menu[1]).filter { !$0.separator }.map(\.reply), timers + ["focus"])
            event(runtime, "statusMenu", [1])
            XCTAssertTrue(calls.arguments("premiumStatus.choose").isEmpty)
            try interact(runtime, "emoji.recent.emoji", menu: true)
            event(runtime, "statusMenu", [timeout])
            XCTAssertEqual(calls.arguments("premiumStatus.choose"), [["chosen", "emoji", timeout, "emoji.recent.emoji"]])
            XCTAssertEqual(calls.arguments("ui.done"), [["choice:emoji"]])
            XCTAssertEqual(runtime.value(of: "menuItem"), .null)
        }

        let (runtime, calls) = try runtime()
        try interact(runtime, "emoji.recent.emoji", menu: true)
        event(runtime, "statusMenu", ["focus"])
        XCTAssertEqual(calls.arguments("premiumStatus.applyFocus"), [["emoji"]])
        XCTAssertEqual(calls.arguments("ui.alert"), [["Focus Filter notice"]])
        XCTAssertTrue(calls.arguments("ui.done").isEmpty)
    }

    func testQuickReactionChoicesCloseThePicker() throws {
        for (premium, section, choice) in [(false, "recent", "builtin"), (true, "recentlyUsed", "custom"), (false, "recentlyUsed", "custom")] {
            let (runtime, calls) = try runtime(mode: "reaction", premium: premium)
            try interact(runtime, "emoji.\(section).\(choice)")
            XCTAssertEqual(calls.arguments("premiumStatus.choose"), [["chosen", .string(choice), .null, .string("emoji.\(section).\(choice)")]], legacyBehaviors[2])
            XCTAssertEqual(calls.arguments("ui.done"), [[.string("choice:" + choice)]], legacyBehaviors[2])
            XCTAssertTrue(calls.arguments("ui.alert").isEmpty)
            XCTAssertTrue(calls.arguments("premiumStatus.openPremium").isEmpty)
        }
    }

    func testQuickReactionContextActionsAndClearRecent() throws {
        let (runtime, calls) = try runtime(mode: "reaction")
        let tile = "emoji.recent.builtin"
        try interact(runtime, tile, menu: true)
        let menu = try XCTUnwrap(calls.arguments("ui.menu").first)
        XCTAssertEqual(LoomMenuItem.parse(menu[1]).map(\.reply), ["quick", "copy"])
        event(runtime, "reactionMenu", ["quick"])
        XCTAssertEqual(calls.arguments("premiumStatus.setQuick"), [["builtin"]], legacyBehaviors[3])
        try interact(runtime, "emoji.recentlyUsed.custom", menu: true)
        event(runtime, "reactionMenu", ["copy"])
        XCTAssertEqual(calls.arguments("premiumStatus.copy"), [["custom"]])
        try interact(runtime, "clearRecent")
        XCTAssertEqual(calls.arguments("premiumStatus.clearRecent"), [[]])
        calls.catalogUpdates?(["ready": true, "premium": true, "sections": [section("recent", [item("builtin")])], "packs": [], "categories": []])
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "clearRecent"))
        XCTAssertTrue(calls.arguments("ui.done").isEmpty)

        let (freeRuntime, freeCalls) = try self.runtime(mode: "reaction", premium: false)
        try interact(freeRuntime, "emoji.recentlyUsed.custom", menu: true)
        event(freeRuntime, "reactionMenu", ["quick"])
        XCTAssertEqual(freeCalls.arguments("premiumStatus.setQuick"), [["custom"]], legacyBehaviors[3])
        XCTAssertTrue(freeCalls.arguments("ui.alert").isEmpty)
        XCTAssertTrue(freeCalls.arguments("ui.done").isEmpty)
    }

    func testTabsExpandInstallAndUnlockPacks() throws {
        let (runtime, calls) = try runtime()
        try interact(runtime, "tab.featured")
        XCTAssertEqual(runtime.value(of: "activeTab"), "featured")
        XCTAssertEqual(calls.arguments("ui.reveal"), [["section.featured", false]], legacyBehaviors[4])
        XCTAssertNil(element(runtime, "emoji.featured.featured24"))
        try interact(runtime, "more.featured")
        XCTAssertNotNil(element(runtime, "emoji.featured.featured24"))
        XCTAssertNil(element(runtime, "emoji.recent.status38"))
        try interact(runtime, "more.recent")
        XCTAssertNotNil(element(runtime, "emoji.recent.status38"))
        try interact(runtime, "packAction.featured")
        XCTAssertEqual(calls.arguments("premiumStatus.install"), [["featured"]])
        try interact(runtime, "tab.one", menu: true)
        event(runtime, "packMenuPicked", ["remove"])
        XCTAssertEqual(calls.arguments("premiumStatus.removePack"), [["one"]])
        XCTAssertTrue(calls.arguments("ui.done").isEmpty)
        try interact(runtime, "packAction.locked")
        XCTAssertEqual(calls.arguments("premiumStatus.openPremium"), [["pack"]])
        XCTAssertEqual(calls.arguments("ui.done"), [[]])
    }

    func testReorderInstalledTabsOnly() throws {
        let (runtime, calls) = try runtime()
        let tile = try XCTUnwrap(element(runtime, "tab.one"))
        let loop = try XCTUnwrap(tile.parent?.parent)
        XCTAssertNotNil(loop.style.onMove)
        runtime.performMove(loop, from: 0, to: 1)
        _ = runtime.flush()
        runtime.performMove(loop, from: 0, to: 2)
        runtime.performMove(loop, from: 0, to: 0)
        XCTAssertEqual(calls.arguments("premiumStatus.movePack"), [["one", "two"]], legacyBehaviors[5])
        XCTAssertTrue(try XCTUnwrap(element(runtime, "tab.featured")).style.moveDisabled)
    }

    func testSearchLoadingResultsCategoryAndEscape() throws {
        let (runtime, calls) = try runtime()
        XCTAssertEqual(calls.searches, [["", ""]])
        runtime.set("query", "pending")
        _ = runtime.flush()
        guard case let .record(search)? = runtime.value(of: "search") else {
            return XCTFail("Missing search state")
        }
        XCTAssertEqual(search["loading"], true)
        runtime.set("query", "heart")
        _ = runtime.flush()
        XCTAssertNotNil(element(runtime, "emoji.matches.match"), legacyBehaviors[6])
        XCTAssertNil(element(runtime, "emoji.recent.clear"))
        event(runtime, "key", ["escape"])
        XCTAssertEqual(runtime.value(of: "query"), "")
        XCTAssertTrue(calls.arguments("ui.done").isEmpty)
        XCTAssertNotNil(element(runtime, "emoji.recent.clear"))
        try interact(runtime, "category.love")
        XCTAssertEqual(calls.searches.last, ["", "love"])
        XCTAssertNotNil(element(runtime, "emoji.matches.match"))
        try interact(runtime, "clearCategory")
        XCTAssertEqual(runtime.value(of: "category"), "")
        event(runtime, "key", ["search"])
        XCTAssertEqual(calls.arguments("ui.focus"), [["query"]])
        event(runtime, "key", ["escape"])
        XCTAssertEqual(runtime.value(of: "searchOpen"), false)
        event(runtime, "key", ["escape"])
        XCTAssertEqual(calls.arguments("ui.done"), [[]])
        event(runtime, "key", ["return"])
        XCTAssertEqual(calls.arguments("ui.pass"), [[]])
        runtime.stopSources()
        XCTAssertEqual(calls.catalogStops, 1)
        XCTAssertEqual(calls.searchStops, calls.searches.count)
    }
}
