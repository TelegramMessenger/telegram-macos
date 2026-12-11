import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class ReactionsFlowTests: XCTestCase {
    private struct Harness {
        let runtime: LoomRuntime
        let calls: () -> [String]
        let sourceArgs: () -> [Value]
        let publish: () -> Void

        func find(_ id: String) -> Element? {
            var found: Element?
            func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
            visit(runtime.root)
            return found
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(find(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
            _ = runtime.flush()
        }

        func switchOn(_ id: String) -> Bool? {
            guard let row = find(id) else { return nil }
            var value: Bool?
            row.forEachDescendant { if $0.kind == .toggle { value = $0.style.value > 0.5 } }
            return value
        }

        var on: [String] {
            ["👍", "👎", "❤", "🔥"].filter { id in
                guard let row = find(id) else { return false }
                var checked = false
                row.forEachDescendant { if $0.kind == .image && $0.style.image == "check" && !$0.style.hidden { checked = true } }
                return checked || switchOn(id) == true
            }
        }

        var commit: Value? {
            guard case let .record(draft)? = runtime.value(of: "draft") else { return nil }
            return draft["commit"]
        }
    }

    private func harness(mode: String, chat: String, on: [String], loading: Bool = false) throws -> Harness {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChannelSettingsUI/Sources/ChannelSettingsUI/Loom/peerinfo.reactions.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let ids = ["👍", "👎", "❤", "🔥"]
        var quick = ids[0]
        var calls: [String] = []
        var sourceArgs: [Value] = []
        var push: (() -> Void)?
        func value() -> Value {
            .record([
                "quick": .string("builtin:" + quick),
                "catalog": .list(ids.map { id in
                    .record(["id": .string(id), "key": .string("builtin:" + id), "title": .string("t" + id),
                             "isEnabled": true, "isPremium": false])
                }),
            ])
        }
        libraries.implement("reactions.selectionKey") { .string("builtin:" + $0[0].text) }
        libraries.implement("reactions.isPremium") { _ in false }
        libraries.implementSource("reactions.settings") { args, _, update in
            sourceArgs = args
            push = { update(value()) }
            if !loading { update(value()) }
            return {}
        }
        libraries.implementAction("reactions.setChat") { args, _ in
            calls.append("chat \(args[0].text)")
        }
        libraries.implementAction("reactions.toggle") { args, _ in
            let id = args[0].text
            calls.append("toggle \(id)")
        }
        libraries.implementAction("reactions.toggleAll") { _, _ in
            calls.append("toggleAll")
        }
        libraries.implementAction("reactions.draftChanged") { _, _ in
            calls.append("draftChanged")
        }
        libraries.implementAction("reactions.setQuick") { args, _ in
            calls.append("quick \(args[0].text)")
            quick = args[0].text
            push?()
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Reaction.Settings.Title")
        XCTAssertEqual(doc.meta["analytics"], .string("peer_info.reactions"))
        let allowed: Value = .record(["chat": .string(chat), "ids": .list(on.map { .string($0) })])
        let runtime = LoomRuntime(document: doc, initialState: ["peer": .int(-1001234), "mode": .string(mode), "allowed": allowed], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return Harness(runtime: runtime, calls: { calls }, sourceArgs: { sourceArgs }, publish: { push?(); _ = runtime.flush() })
    }

    func testGroupChoosesAllSomeNoneAndTogglesReactionsThroughTheLibrary() throws {
        let h = try harness(mode: "group", chat: "all", on: ["👍", "👎", "❤", "🔥"])
        XCTAssertEqual(h.sourceArgs(), [.int(-1001234), .string("group"), .record(["chat": .string("all"), "ids": .list(["👍", "👎", "❤", "🔥"].map { .string($0) })])])
        XCTAssertNotNil(h.find("all"))
        XCTAssertNil(h.find("👍"), "the reaction list shows only for Some")
        XCTAssertNil(h.find("allow"))
        try h.tap("some")
        XCTAssertEqual(h.commit, ["chat": "some", "keys": ["builtin:👍", "builtin:👎"]])
        XCTAssertEqual(h.on, ["👍", "👎"])
        XCTAssertNotNil(h.find("🔥"))
        try h.tap("🔥")
        try h.tap("👍")
        XCTAssertEqual(h.on, ["👎", "🔥"])
        try h.tap("none")
        XCTAssertNil(h.find("🔥"))
        XCTAssertEqual(h.calls(), ["chat some", "toggle 🔥", "toggle 👍", "chat none"])
    }

    func testChannelSwitchTogglesAllAndRowsToggleOne() throws {
        let h = try harness(mode: "channel", chat: "some", on: ["❤"])
        XCTAssertNil(h.find("all"))
        XCTAssertEqual(h.switchOn("allow"), true)
        try h.tap("allow")
        XCTAssertEqual(h.switchOn("allow"), false)
        XCTAssertEqual(h.on, [])
        try h.tap("allow")
        XCTAssertEqual(h.on, ["👍", "👎", "❤", "🔥"])
        try h.tap("👎")
        XCTAssertEqual(h.on, ["👍", "❤", "🔥"])
        XCTAssertEqual(h.calls(), ["toggleAll", "toggleAll", "toggle 👎"])
    }

    func testCatalogArrivalReappliesAllAfterAnEditWhileLoading() throws {
        let h = try harness(mode: "channel", chat: "all", on: [], loading: true)
        XCTAssertEqual(h.switchOn("allow"), false)
        try h.tap("allow")
        XCTAssertEqual(h.commit, ["chat": "none", "keys": []])
        h.publish()
        XCTAssertEqual(h.switchOn("allow"), true)
        XCTAssertEqual(h.on, ["👍", "👎", "❤", "🔥"])
        XCTAssertEqual(h.commit, ["chat": "all", "keys": ["builtin:👍", "builtin:👎", "builtin:❤", "builtin:🔥"]])
        XCTAssertEqual(h.calls(), ["toggleAll", "draftChanged"])
    }

    func testQuickModeSetsTheQuickReaction() throws {
        let h = try harness(mode: "quick", chat: "all", on: [])
        XCTAssertNil(h.find("all"))
        XCTAssertNil(h.find("allow"))
        XCTAssertEqual(h.on, ["👍"])
        try h.tap("❤")
        XCTAssertEqual(h.on, ["❤"])
        XCTAssertEqual(h.calls(), ["quick ❤"])
    }

    func testLegacyEntriesOrderAcrossGroupChannelAndQuickModes() throws {
        func ids(_ root: Element) -> [String] {
            var result: [String] = []
            root.forEachDescendant { if !$0.style.id.isEmpty { result.append($0.style.id) } }
            return result
        }
        func texts(_ root: Element) -> [String] {
            var result: [String] = []
            root.forEachDescendant { if $0.kind == .text { result.append($0.style.text) } }
            return result
        }
        func reactionImages(_ root: Element) -> [String] {
            var result: [String] = []
            root.forEachDescendant { if $0.kind == .image, $0.style.image.hasPrefix("reaction:") { result.append($0.style.image) } }
            return result
        }
        func toggles(_ root: Element) -> [Bool] {
            var result: [Bool] = []
            root.forEachDescendant { if $0.kind == .toggle { result.append($0.style.value > 0.5) } }
            return result
        }
        func isChecked(_ h: Harness, _ id: String) throws -> Bool {
            let row = try XCTUnwrap(h.find(id), id)
            var checked = false
            row.forEachDescendant {
                if $0.kind == .image, $0.style.image == "check", !$0.style.hidden { checked = true }
            }
            return checked
        }

        let groupSome = try harness(mode: "group", chat: "some", on: ["👍", "❤"])
        XCTAssertEqual(ids(groupSome.runtime.root), ["all", "some", "none", "👍", "👎", "❤", "🔥"])
        XCTAssertEqual(texts(groupSome.runtime.root), [
            "Reaction.Settings.Group.All",
            "Reaction.Settings.Group.Some",
            "Reaction.Settings.Group.None",
            "Reaction.Settings.Allow.Group.Info",
            "t👍", "t👎", "t❤", "t🔥",
        ])
        XCTAssertFalse(try isChecked(groupSome, "all"))
        XCTAssertTrue(try isChecked(groupSome, "some"))
        XCTAssertFalse(try isChecked(groupSome, "none"))
        XCTAssertEqual(reactionImages(groupSome.runtime.root), ["reaction:👍", "reaction:👎", "reaction:❤", "reaction:🔥"])
        XCTAssertEqual(toggles(groupSome.runtime.root), [true, false, true, false])

        let groupAll = try harness(mode: "group", chat: "all", on: ["👍", "👎", "❤", "🔥"])
        XCTAssertEqual(ids(groupAll.runtime.root), ["all", "some", "none"])
        XCTAssertEqual(texts(groupAll.runtime.root), [
            "Reaction.Settings.Group.All",
            "Reaction.Settings.Group.Some",
            "Reaction.Settings.Group.None",
            "Reaction.Settings.Allow.Group.Info",
        ])
        XCTAssertTrue(try isChecked(groupAll, "all"))
        XCTAssertFalse(try isChecked(groupAll, "some"))
        XCTAssertFalse(try isChecked(groupAll, "none"))
        XCTAssertTrue(toggles(groupAll.runtime.root).isEmpty)

        let groupNone = try harness(mode: "group", chat: "none", on: [])
        XCTAssertEqual(ids(groupNone.runtime.root), ["all", "some", "none"])
        XCTAssertFalse(try isChecked(groupNone, "all"))
        XCTAssertFalse(try isChecked(groupNone, "some"))
        XCTAssertTrue(try isChecked(groupNone, "none"))
        XCTAssertTrue(toggles(groupNone.runtime.root).isEmpty)

        let channelOn = try harness(mode: "channel", chat: "some", on: ["👍", "❤"])
        XCTAssertEqual(ids(channelOn.runtime.root), ["allow", "👍", "👎", "❤", "🔥"])
        XCTAssertEqual(texts(channelOn.runtime.root), [
            "Reaction.Settings.Allow",
            "Reaction.Settings.Allow.Channel.Info",
            "t👍", "t👎", "t❤", "t🔥",
        ])
        XCTAssertEqual(reactionImages(channelOn.runtime.root), ["reaction:👍", "reaction:👎", "reaction:❤", "reaction:🔥"])
        XCTAssertEqual(toggles(channelOn.runtime.root), [true, true, false, true, false])

        let channelOff = try harness(mode: "channel", chat: "some", on: [])
        XCTAssertEqual(toggles(channelOff.runtime.root), [false, false, false, false, false])

        let quick = try harness(mode: "quick", chat: "all", on: [])
        XCTAssertEqual(ids(quick.runtime.root), ["👍", "👎", "❤", "🔥"])
        XCTAssertEqual(texts(quick.runtime.root), [
            "Reaction.Settings.Quick.Info",
            "t👍", "t👎", "t❤", "t🔥",
        ])
        XCTAssertEqual(reactionImages(quick.runtime.root), ["reaction:👍", "reaction:👎", "reaction:❤", "reaction:🔥"])
        XCTAssertTrue(try isChecked(quick, "👍"))
        XCTAssertFalse(try isChecked(quick, "👎"))
        XCTAssertFalse(try isChecked(quick, "❤"))
        XCTAssertFalse(try isChecked(quick, "🔥"))
        XCTAssertTrue(toggles(quick.runtime.root).isEmpty)
    }
}
