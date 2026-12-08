import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

/*
 Legacy behaviour of CreateGroupViewController (CreateGroupViewController.swift) and its ComposeActions flows, each covered below:
 1. Titled Group.NewGroup with a Create button; analytics create.group; the name field is focused.
 2. The name starts with the default text, or with "Me & A, B" for fewer than five members and no default text.
 3. The photo circle opens the picker; with a photo it offers Update and Remove; a picked photo records change_photo; typing records change_title.
 4. With a required username: the prefix field, the availability text (fragment link) or the info footer; Create shakes it until available; with no free public slot the revoke list replaces it, Create explains it, and revoking after confirmation frees a slot.
 5. With a required forum: a disabled, on Topics switch that explains it cannot be turned off, and its footer.
 6. With a default auto-delete timer: the timer row with its value and a menu of Disable (when on) and the 13 intervals; picking one records set_auto_delete.
 7. Add Member (below 200 members) opens the picker without the current members and appends the picked ones (add_member); each member row shows its status and offers Remove (remove_member).
 8. Create with an empty name shakes it; otherwise it creates once with the name, photo, members, timer and username, and is enabled again after a failure.
*/
final class CreateGroupFlowTests: XCTestCase {
    private final class Calls {
        var options: ((Value) -> Void)?
        var suggested: ((Value) -> Void)?
        var privacy: ((Value) -> Void)?
        var peers: ((Value) -> Void)?
        var validation: ((Value) -> Void)?
        var actions: [String] = []
        var creates: [[Value]] = []
        var createCall: LoomCall?
        var addCall: LoomCall?
        var addExclude: Value?
        var menus: [(String, Value)] = []
        var shakes: [String] = []
        var alerts: [String] = []
        var focus: [String] = []
        var confirmCall: (String, Value)?
        var revokeCall: LoomCall?
    }

    private func screen(_ calls: Calls, state: [String: Value] = [:]) throws -> (LoomRuntime, Document) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ComposeUI/Sources/ComposeUI/Loom/group.create.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("createChannel.options") { _, _, update in calls.options = update; return {} }
        libraries.implementSource("createChannel.validateUsername") { args, _, update in
            calls.validation = update
            update(.null)
            return {}
        }
        libraries.implementSource("groupCreate.suggestedTitle") { _, _, update in calls.suggested = update; return {} }
        libraries.implementSource("groupCreate.autoremove") { _, _, update in calls.privacy = update; update(.null); return {} }
        libraries.implementSource("peers.get") { _, _, update in calls.peers = update; return {} }
        libraries.implement("groupCreate.timerTitle") { args in
            .record(["unit": "days", "count": .int((args[0].asInt ?? 0) / 86400)])
        }
        libraries.implementAction("groupCreate.step") { args, _ in calls.actions.append("step:" + args[0].text) }
        libraries.implementAction("groupCreate.addMembers") { args, call in calls.addExclude = args[1]; calls.addCall = call }
        libraries.implementAction("groupCreate.create") { args, call in calls.creates.append(args); calls.createCall = call }
        libraries.implementAction("createChannel.pickPhoto") { args, call in calls.actions.append("pickPhoto"); call.send(args[0].text, [.string("media:photo")]) }
        libraries.implementAction("createChannel.removePhoto") { _, _ in calls.actions.append("removePhoto") }
        libraries.implementAction("createChannel.revoke") { args, call in calls.actions.append("revoke:" + args[1].text); calls.revokeCall = call }
        libraries.implementAction("ui.menu") { args, _ in calls.menus.append((args[0].text, args[1])) }
        libraries.implementAction("ui.shake") { args, _ in calls.shakes.append(args[0].text) }
        libraries.implementAction("ui.alert") { args, _ in calls.alerts.append(args[0].text) }
        libraries.implementAction("ui.focus") { args, _ in calls.focus.append(args[0].text) }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirmCall = (args[0].text, args[2]) }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let binary = try XCTUnwrap(LoomScreenBuild.compile(file: url, prelude: prelude, libraries: libraries).binary)
        let document = try Document(data: binary)
        let strings = [
            "PrivacySettings.GlobalTimer.Never": "Off",
            "Timer.Days_other": "%d days",
            "PrivacySettings.GlobalTimer": "Auto-Delete Messages",
            "PeerInfo.AddMember": "Add Members",
            "Presence.bot": "bot",
            "CreateGroup.Requires.Username.Info": "Username info",
            "UsernameSettings.available": "%@ is available.",
        ]
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), initialState: state, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.handle("appear")
        _ = runtime.flush()
        return (runtime, document)
    }

    private func drain() {
        let delivered = expectation(description: "main queue drained")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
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

    private func options(_ channels: [Value] = [], requiresUsername: Bool = false) -> Value {
        .record(["ready": .bool(true), "requiresUsername": .bool(requiresUsername), "prefix": .string("t.me/"), "channels": .list(channels)])
    }

    private func member(_ id: String, _ title: String, bot: Bool = false) -> Value {
        .record(["id": .string(id), "title": .string(title), "status": .string("last seen recently"), "statusColor": .string("secondary"), "avatar": .string("peer:" + id), "bot": .bool(bot)])
    }

    private func ids(_ values: [String]) -> Value { .list(values.map { .string($0) }) }

    func testNameSuggestionPhotoAndCreate() throws {
        let calls = Calls()
        let (runtime, document) = try screen(calls, state: ["peerIds": ids(["11", "12"])])
        XCTAssertEqual(document.meta["analytics"], .string("create.group"))
        XCTAssertEqual(document.meta["done"], .string("Compose.Create"))
        XCTAssertEqual(document.title, "Group.NewGroup")
        XCTAssertEqual(calls.focus, ["name"])
        calls.options?(options())
        XCTAssertNotNil(element("name", in: runtime))

        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.shakes, ["name"])

        calls.suggested?(.string("Me & Ann, Bob"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "name"), .string("Me & Ann, Bob"))

        try tap("photo", in: runtime)
        drain()
        XCTAssertEqual(runtime.value(of: "photo"), .string("media:photo"))
        try tap("photo", in: runtime)
        XCTAssertEqual(calls.menus.last?.0, "photoMenu")
        XCTAssertTrue(runtime.handle("photoMenu", [.string("remove")]))
        XCTAssertEqual(runtime.value(of: "photo"), .string(""))
        try tap("photo", in: runtime)
        drain()
        XCTAssertEqual(calls.actions, ["pickPhoto", "step:change_photo", "removePhoto", "pickPhoto", "step:change_photo"])

        XCTAssertTrue(runtime.handle("done"))
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.creates.count, 1)
        XCTAssertEqual(calls.creates[0][1], .string("Me & Ann, Bob"))
        XCTAssertEqual(calls.creates[0][2], .string("media:photo"))
        XCTAssertEqual(calls.creates[0][3], ids(["11", "12"]))
        XCTAssertEqual(calls.creates[0][4], .null)
        XCTAssertEqual(calls.creates[0][5], .string(""))
        try XCTUnwrap(calls.createCall).send("created", [.bool(false)])
        drain()
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.creates.count, 2)
    }

    func testMembersAddRemoveAndTimer() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls, state: ["peerIds": ids(["11", "12"]), "name": .string("Team")])
        calls.options?(options())
        calls.peers?(.list([member("11", "Ann"), member("12", "Bob", bot: true)]))
        XCTAssertNotNil(element("add", in: runtime))
        XCTAssertNotNil(element("11", in: runtime))
        XCTAssertTrue(texts(in: runtime).contains("bot"))
        XCTAssertTrue(texts(in: runtime).contains("last seen recently"))
        XCTAssertNil(element("timer", in: runtime))

        try tap("add", in: runtime)
        XCTAssertEqual(calls.addExclude, ids(["11", "12"]))
        try XCTUnwrap(calls.addCall).send("added", [ids(["13"])])
        drain()
        XCTAssertEqual(runtime.value(of: "peerIds"), ids(["11", "12", "13"]))

        try tap("11", in: runtime)
        XCTAssertEqual(calls.menus.last?.0, "memberMenu")
        XCTAssertTrue(runtime.handle("memberMenu", [.string("11")]))
        XCTAssertEqual(runtime.value(of: "peerIds"), ids(["12", "13"]))
        XCTAssertNil(element("11", in: runtime))
        XCTAssertEqual(calls.actions, ["step:add_member", "step:remove_member"])

        calls.privacy?(.record(["available": .bool(true), "timeout": .int(0)]))
        XCTAssertNotNil(element("timer", in: runtime))
        XCTAssertTrue(texts(in: runtime).contains("Off"))
        XCTAssertTrue(runtime.handle("select", [.string("timer")]))
        guard case let .list(items)? = calls.menus.last?.1 else { return XCTFail("timer menu") }
        XCTAssertEqual(items.count, 13)
        XCTAssertTrue(runtime.handle("timerPicked", [.int(86400)]))
        XCTAssertTrue(texts(in: runtime).contains("1 days"))
        XCTAssertTrue(runtime.handle("select", [.string("timer")]))
        guard case let .list(withDisable)? = calls.menus.last?.1 else { return XCTFail("timer menu") }
        XCTAssertEqual(withDisable.count, 14)
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.creates.last?[4], .int(86400))
        XCTAssertEqual(calls.creates.last?[3], ids(["12", "13"]))
    }

    func testRequiredUsernameAndForum() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls, state: ["name": .string("Team"), "requiresUsername": .bool(true), "requiresForum": .bool(true)])
        calls.options?(options(requiresUsername: true))
        XCTAssertNotNil(element("username", in: runtime))
        XCTAssertTrue(texts(in: runtime).contains("Username info"))
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.shakes, ["username"])

        try tap("forum", in: runtime)
        XCTAssertEqual(calls.alerts, ["CreateChannel.Forum.Error"])

        runtime.set("username", .string("teamchat"))
        _ = runtime.flush()
        calls.validation?(.record(["username": .string("teamchat"), "status": .string("available")]))
        XCTAssertTrue(texts(in: runtime).contains("teamchat is available."))
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.creates.last?[5], .string("teamchat"))
    }

    func testRevokeListWhenNoSlotIsFree() throws {
        let calls = Calls()
        let (runtime, _) = try screen(calls, state: ["name": .string("Team"), "requiresUsername": .bool(true)])
        calls.options?(options([.record(["id": .string("77"), "avatar": .string("peer:77"), "title": .string("Old Channel"), "status": .string("t.me/old")])], requiresUsername: true))
        XCTAssertNil(element("username", in: runtime))
        XCTAssertNotNil(element("77", in: runtime))
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls.alerts, ["CreateChannel.Username.Error"])
        XCTAssertTrue(runtime.handle("remove", [.string("77")]))
        XCTAssertEqual(calls.confirmCall?.0, "revokeConfirmed")
        XCTAssertTrue(runtime.handle("revokeConfirmed"))
        XCTAssertEqual(calls.actions, ["revoke:77"])
        try XCTUnwrap(calls.revokeCall).send("revokeFinished", [.bool(true)])
        drain()
        XCTAssertNotNil(element("username", in: runtime))
    }
}
