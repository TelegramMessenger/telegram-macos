import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class ReactionsFlowTests: XCTestCase {
    private struct Harness {
        let runtime: LoomRuntime
        let calls: () -> [String]
        let sourceArgs: () -> [Value]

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

        var settings: [String: Value] {
            guard case let .record(fields)? = runtime.value(of: "settings") else { return [:] }
            return fields.dictionary
        }

        var on: [String] {
            guard case let .list(rows)? = settings["reactions"] else { return [] }
            return rows.compactMap { row in
                guard case let .record(f) = row, f["on"]?.isTruthy == true else { return nil }
                return f["id"]?.asString
            }
        }
    }

    private func harness(mode: String, chat: String, on: [String]) throws -> Harness {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChannelSettingsUI/Sources/ChannelSettingsUI/Loom/peerinfo.reactions.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let ids = ["👍", "👎", "❤", "🔥"]
        var state = (chat: chat, on: on, quick: ids[0])
        var calls: [String] = []
        var sourceArgs: [Value] = []
        var push: (() -> Void)?
        func value() -> Value {
            .record([
                "chat": .string(state.chat),
                "allowed": .bool(!state.on.isEmpty),
                "reactions": .list(ids.map { id in .record(["id": .string(id), "title": .string("t" + id), "on": .bool(mode == "quick" ? id == state.quick : state.on.contains(id))]) }),
            ])
        }
        libraries.implementSource("reactions.settings") { args, _, update in
            sourceArgs = args
            push = { update(value()) }
            update(value())
            return {}
        }
        libraries.implementAction("reactions.setChat") { args, _ in
            calls.append("chat \(args[0].text)")
            state.chat = args[0].text
            if state.chat == "some" { state.on = state.on.filter { ids.prefix(2).contains($0) } }
            push?()
        }
        libraries.implementAction("reactions.toggle") { args, _ in
            let id = args[0].text
            calls.append("toggle \(id)")
            state.on = state.on.contains(id) ? state.on.filter { $0 != id } : state.on + [id]
            push?()
        }
        libraries.implementAction("reactions.toggleAll") { _, _ in
            calls.append("toggleAll")
            state.on = state.on.isEmpty ? ids : []
            push?()
        }
        libraries.implementAction("reactions.setQuick") { args, _ in
            calls.append("quick \(args[0].text)")
            state.quick = args[0].text
            push?()
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Reaction.Settings.Title")
        XCTAssertEqual(doc.meta["analytics"], .string("peer_info.reactions"))
        let allowed: Value = .record(["chat": .string(chat), "ids": .list(on.map { .string($0) })])
        let runtime = LoomRuntime(document: doc, initialState: ["peer": .int(-1001234), "mode": .string(mode), "allowed": allowed], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return Harness(runtime: runtime, calls: { calls }, sourceArgs: { sourceArgs })
    }

    func testGroupChoosesAllSomeNoneAndTogglesReactionsThroughTheLibrary() throws {
        let h = try harness(mode: "group", chat: "all", on: ["👍", "👎", "❤", "🔥"])
        XCTAssertEqual(h.sourceArgs(), [.int(-1001234), .string("group"), .record(["chat": .string("all"), "ids": .list(["👍", "👎", "❤", "🔥"].map { .string($0) })])])
        XCTAssertNotNil(h.find("all"))
        XCTAssertNil(h.find("👍"), "the reaction list shows only for Some")
        XCTAssertNil(h.find("allow"))
        try h.tap("some")
        XCTAssertEqual(h.settings["chat"], .string("some"))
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
        XCTAssertEqual(h.settings["allowed"], .bool(true))
        try h.tap("allow")
        XCTAssertEqual(h.settings["allowed"], .bool(false))
        XCTAssertEqual(h.on, [])
        try h.tap("allow")
        XCTAssertEqual(h.on, ["👍", "👎", "❤", "🔥"])
        try h.tap("👎")
        XCTAssertEqual(h.on, ["👍", "❤", "🔥"])
        XCTAssertEqual(h.calls(), ["toggleAll", "toggleAll", "toggle 👎"])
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
