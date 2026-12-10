// Legacy behaviour (ChannelDiscussionSetupController, InputDataController), each asserted below or in ChannelDiscussionSetupLoomLibrary:
// 1. Title by kind (host), analytics peer_info.discussion; nothing shows until the linked peer loads (make, texts).
// 2. A channel without a group: the discussion header, Create Group (titled "<channel> Chat"), the available groups with @username or Private Group, the empty-state description (texts, candidates).
// 3. Search: the bar button and Cmd+F show only for a channel without a group and at least 5 groups; the query filters by word prefix and hides Create Group; Return links the single result (candidates).
// 4. Clicking a group asks DiscussionSetModalController (discussion.confirmLink), and accepting links it; one link at a time (candidates).
// 5. Create Group creates a supergroup, returns to this screen and links it (create).
// 6. Linking errors: private history asks to make it visible and retries with history; too many channels shows inactive channels; no permission and other errors alert; a basic group is upgraded first (create, the library's setLink).
// 7. With a linked chat: the bold header with its title, the chat row (opens the chat) and the description; Unlink (red) shows for a group always and for a channel with the pin permission; Delete asks the same (unlink, texts).
// 8. Unlink confirms UnlinkChannel or UnlinkGroup and unlinks the right pair; a group whose unlink applied closes the screen, a channel stays (unlink).
// 9. A group without a linked channel shows only its description (texts).
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChannelDiscussionSetupFlowTests: XCTestCase {
    private struct Call: Equatable {
        let name: String
        let values: [Value]

        init(_ name: String, _ values: Value...) {
            self.name = name
            self.values = values
        }

        init(name: String, values: [Value]) {
            self.name = name
            self.values = values
        }
    }

    private final class Probe {
        var calls: [Call] = []
        var result: Value?
        var lookups: [[String]] = []
        var sources: [String] = []
        var queries: [Call] = []
        var available: ((Value) -> Void)?
        var linked: ((Value) -> Void)?
        let titles = ["Design Workshop", "Build Team", "Support Desk", "Photography", "Release Readers", "Book Club"]

        func record(_ id: Value) -> Value {
            let title = Int(id.text).flatMap { titles.indices.contains($0 - 1) ? titles[$0 - 1] : nil } ?? "Release Notes"
            return .record(["id": id, "title": .string(title), "avatar": .string("peer:" + id.text), "group": .bool(id.text != "100"), "username": .string("")])
        }

        func update(_ runtime: LoomRuntime, ids: [String]) {
            available?(.list(ids.map { .string($0) }))
            _ = runtime.flush()
        }

        func update(_ runtime: LoomRuntime, linked id: String, channel: Bool = false, canUnlink: Bool = true) {
            linked?(.record(["id": .string(id), "channel": .bool(channel), "mainCanPin": .bool(canUnlink && !channel), "linkedCanPin": .bool(canUnlink && channel)]))
            _ = runtime.flush()
        }
    }

    private func make(_ probe: Probe, isChannel: Bool = true) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ChannelSettingsUI/Sources/ChannelSettingsUI/Loom/channel.discussion.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        for name in [
            "discussion.confirmLink", "discussion.createGroup", "discussion.setLink", "discussion.inactiveChannels", "discussion.openLinkedChat",
            "navigate.back", "ui.confirm", "ui.info", "ui.pass"
        ] {
            libraries.implementAction(name) { [weak probe] args, _ in
                probe?.calls.append(Call(name: name, values: args))
            }
        }
        libraries.implementAction("ui.done") { [weak probe] args, _ in
            probe?.calls.append(Call(name: "ui.done", values: args))
            probe?.result = args.first ?? .null
        }
        libraries.implement("discussion.wordPrefix") { [weak probe] args in
            probe?.queries.append(Call(name: "discussion.wordPrefix", values: args))
            let title = args[0].text.lowercased()
            let query = args[1].text.lowercased()
            return .bool(title.hasPrefix(query) || title.components(separatedBy: " ").contains { $0.hasPrefix(query) })
        }
        libraries.implementSource("discussion.available") { [weak probe] _, _, update in
            probe?.sources.append("discussion.available")
            probe?.available = update
            return { [weak probe] in probe?.available = nil }
        }
        libraries.implementSource("discussion.linked") { [weak probe] _, _, update in
            probe?.sources.append("discussion.linked")
            probe?.linked = update
            return { [weak probe] in probe?.linked = nil }
        }
        libraries.implementSource("peers.get") { [weak probe] args, _, update in
            guard let probe else { return {} }
            let ids = args[0].asList ?? []
            probe.lookups.append(ids.map(\.text))
            update(.list(ids.map(probe.record)))
            return {}
        }
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let document = try Document(data: compiled.encoded())
        XCTAssertEqual(document.meta["search"], .string("searching"))
        XCTAssertEqual(document.meta["rightButton"], .string("bar"))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.discussion"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.set("isChannel", .bool(isChannel))
        runtime.set("peerId", .string(isChannel ? "100" : "1"))
        runtime.set("peerTitle", .string(isChannel ? "Release Notes" : "Design Workshop"))
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(probe.sources, ["discussion.available", "discussion.linked"])
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        func find(_ element: Element) -> Element? {
            if element.style.id == id && element.style.onTap != nil { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    private func key(_ name: String, in runtime: LoomRuntime) {
        XCTAssertTrue(runtime.handle("key", [.string(name)]))
        _ = runtime.flush()
    }

    private func reply(_ event: String, _ runtime: LoomRuntime, _ args: Value...) {
        XCTAssertTrue(runtime.handle(event, args))
        _ = runtime.flush()
    }

    private func hidden(_ runtime: LoomRuntime) -> Bool? {
        guard case let .record(bar)? = runtime.value(of: "bar") else { return nil }
        return bar["hidden"]?.isTruthy
    }

    func testCandidatesSearchAndLinkByRowOrReturn() throws {
        let probe = Probe()
        let runtime = try make(probe)
        probe.update(runtime, linked: "")
        XCTAssertEqual(hidden(runtime), true)
        XCTAssertNotNil(element(runtime, "create"))
        key("search", in: runtime)

        probe.update(runtime, ids: ["1", "2", "3", "4", "5"])
        XCTAssertEqual(hidden(runtime), false)
        XCTAssertEqual(probe.lookups, [[], [], ["1", "2", "3", "4", "5"]])
        try tap(runtime, "2")
        reply("rightButton", runtime)
        XCTAssertEqual(runtime.value(of: "searching"), .bool(true))
        reply("search", runtime, .string("o"))
        key("return", in: runtime)
        XCTAssertNil(element(runtime, "1"))
        XCTAssertNil(element(runtime, "create"))
        reply("search", runtime, .string("WoRk"))
        XCTAssertNotNil(element(runtime, "1"))
        XCTAssertNil(element(runtime, "2"))
        XCTAssertTrue(probe.queries.contains(Call("discussion.wordPrefix", .string("Design Workshop"), .string("WoRk"))))
        key("return", in: runtime)
        key("delete", in: runtime)
        reply("linkAccepted", runtime, .string("1"))
        reply("linkAccepted", runtime, .string("1"))
        XCTAssertEqual(runtime.value(of: "updating"), .bool(true))

        reply("linkFinished", runtime, .string("applied"), .string("100"), .string("1"))
        probe.update(runtime, linked: "1")
        XCTAssertEqual(hidden(runtime), true)
        XCTAssertNil(element(runtime, "create"))
        XCTAssertNotNil(element(runtime, "unlink"))
        try tap(runtime, "1")
        key("search", in: runtime)
        XCTAssertEqual(probe.calls, [
            Call("ui.pass"),
            Call("discussion.confirmLink", .string("2")),
            Call("ui.pass"),
            Call("discussion.confirmLink", .string("1")),
            Call("ui.pass"),
            Call("discussion.setLink", .string("100"), .string("1"), .bool(false)),
            Call("discussion.openLinkedChat", .string("1")),
            Call("ui.pass")
        ])
        XCTAssertEqual(runtime.value(of: "searching"), .bool(false))
        XCTAssertEqual(runtime.value(of: "query"), .string(""))
        XCTAssertEqual(runtime.value(of: "updating"), .bool(false))
    }

    func testCreateReturnsToDiscussionAndRetriesPrivateHistoryWithUpgradedId() throws {
        let probe = Probe()
        let runtime = try make(probe)
        probe.update(runtime, linked: "")
        try tap(runtime, "create")
        reply("groupCreated", runtime, .string("6"))
        reply("linkFinished", runtime, .string("privateHistory"), .string("100"), .string("106"))
        reply("historyAccepted", runtime)
        reply("historyAccepted", runtime)
        reply("linkFinished", runtime, .string("noPermission"), .string("100"), .string("106"))
        reply("linkAccepted", runtime, .string("2"))
        reply("linkFinished", runtime, .string("channelLimit"), .string("100"), .string("2"))
        reply("linkAccepted", runtime, .string("2"))
        reply("linkFinished", runtime, .string("error"), .string("100"), .string("2"))
        reply("linkAccepted", runtime, .string("2"))
        reply("linkFinished", runtime, .string("unchanged"), .string("100"), .string("2"))
        XCTAssertEqual(probe.calls, [
            Call("discussion.createGroup", .string("Channel.DiscussionGroup.DefaultTitle")),
            Call("navigate.back"),
            Call("discussion.setLink", .string("100"), .string("6"), .bool(false)),
            Call("ui.confirm", .string("historyAccepted"), .null, .string("DiscussionController.Error.PreHistory"), .string("DiscussionController.Error.OK")),
            Call("discussion.setLink", .string("100"), .string("106"), .bool(true)),
            Call("ui.info", .string("Channel.Error.DontHavePermissions")),
            Call("discussion.setLink", .string("100"), .string("2"), .bool(false)),
            Call("discussion.inactiveChannels"),
            Call("discussion.setLink", .string("100"), .string("2"), .bool(false)),
            Call("ui.info", .string("UnknownError")),
            Call("discussion.setLink", .string("100"), .string("2"), .bool(false))
        ])
        XCTAssertEqual(runtime.value(of: "retry"), .null)
        XCTAssertEqual(runtime.value(of: "updating"), .bool(false))
        XCTAssertNotNil(element(runtime, "create"))
    }

    func testChannelUnlinkRespectsPermissionUpdatesAndKeepsScreenOpen() throws {
        let probe = Probe()
        let runtime = try make(probe)
        probe.update(runtime, linked: "1", canUnlink: false)
        XCTAssertNil(element(runtime, "unlink"))
        key("delete", in: runtime)
        probe.update(runtime, linked: "1")
        try tap(runtime, "unlink")
        probe.update(runtime, linked: "2")
        reply("unlinkAccepted", runtime)
        key("delete", in: runtime)
        reply("unlinkAccepted", runtime)
        reply("linkFinished", runtime, .string("applied"), .string("100"), .string(""))
        probe.update(runtime, linked: "")
        XCTAssertEqual(probe.calls, [
            Call("ui.pass"),
            Call("ui.confirm", .string("unlinkAccepted"), .null, .string("DiscussionController.Confrim.UnlinkGroup")),
            Call("ui.confirm", .string("unlinkAccepted"), .null, .string("DiscussionController.Confrim.UnlinkGroup")),
            Call("discussion.setLink", .string("100"), .string(""), .bool(false))
        ])
        XCTAssertEqual(runtime.value(of: "unlinkTarget"), .string(""))
        XCTAssertNotNil(element(runtime, "create"))
    }

    func testGroupUnlinkFinishesOnlyWhenApplied() throws {
        let probe = Probe()
        let runtime = try make(probe, isChannel: false)
        probe.update(runtime, linked: "100", channel: true, canUnlink: false)
        key("delete", in: runtime)
        try tap(runtime, "unlink")
        reply("unlinkAccepted", runtime)
        reply("linkFinished", runtime, .string("unchanged"), .string("100"), .string(""))
        probe.update(runtime, linked: "100", channel: true)
        key("delete", in: runtime)
        reply("unlinkAccepted", runtime)
        reply("linkFinished", runtime, .string("applied"), .string("100"), .string(""))
        probe.update(runtime, linked: "")
        XCTAssertEqual(probe.calls, [
            Call("ui.pass"),
            Call("ui.confirm", .string("unlinkAccepted"), .null, .string("DiscussionController.Confrim.UnlinkChannel")),
            Call("discussion.setLink", .string("100"), .string(""), .bool(false)),
            Call("ui.confirm", .string("unlinkAccepted"), .null, .string("DiscussionController.Confrim.UnlinkChannel")),
            Call("discussion.setLink", .string("100"), .string(""), .bool(false)),
            Call("ui.done")
        ])
        XCTAssertEqual(probe.result, .some(.null))
        XCTAssertEqual(runtime.value(of: "updating"), .bool(false))
        XCTAssertEqual(runtime.value(of: "unlinkTarget"), .string(""))
        XCTAssertNil(element(runtime, "unlink"))
        XCTAssertNil(element(runtime, "create"))
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        var out: [String] = []
        func visit(_ e: Element) { if e.kind == .text { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    func testHeadersStatusesAndDescriptions() throws {
        let probe = Probe()
        let channel = try make(probe)
        XCTAssertNil(element(channel, "create"), "nothing before the linked peer loads")
        probe.update(channel, linked: "")
        probe.update(channel, ids: ["1"])
        XCTAssertTrue(texts(channel).contains("DiscussionController.Channel.Empty.Header1"))
        XCTAssertTrue(texts(channel).contains("DiscussionController.Channel.Empty.CreateGroup"))
        XCTAssertTrue(texts(channel).contains("DiscussionController.PrivateGroup"))
        XCTAssertTrue(texts(channel).contains("DiscussionController.Channel.Empty.Description"))
        probe.update(channel, linked: "1")
        XCTAssertTrue(texts(channel).contains("DiscussionController.Channel.Set.Header1"))
        XCTAssertTrue(texts(channel).contains("DiscussionController.Channel.Set.Description"))
        XCTAssertTrue(texts(channel).contains("DiscussionController.Channel.Set.UnlinkGroup"))

        let groupProbe = Probe()
        let unset = try make(groupProbe, isChannel: false)
        groupProbe.update(unset, linked: "")
        XCTAssertEqual(texts(unset).filter { $0.hasPrefix("DiscussionController") }, ["DiscussionController.Group.Unset.Description"])
        groupProbe.update(unset, linked: "100", channel: true, canUnlink: false)
        XCTAssertTrue(texts(unset).contains("DiscussionController.Group.Set.Header"))
        XCTAssertTrue(texts(unset).contains("DiscussionController.PrivateChannel"))
        XCTAssertTrue(texts(unset).contains("DiscussionController.Group.Set.UnlinkChannel"))
    }
}
