import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class ChannelAdminFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the admin's peer row and the rights list by chat kind (channel, supergroup, basic group), expandable groups (toggleIsOptionExpanded) with child rights (toggleRight)",
        "rights the editor can't grant show the can't-edit error (cantEditError); view-only mode for admins the account can't edit",
        "the custom title (updateRank) for supergroups, with the creator's own title",
        "Save sends the rights and rank (new admins are added first unless the peer is a bot); a basic group saves directly or after upgrading to a supergroup",
        "Transfer Ownership for a creator with all rights (transferOwnership, with its confirmations and password check)",
        "Dismiss Admin (dismissAdmin) removes the rights and closes",
        "the guard bot's join-request processing switch (toggleProcessJoinRequests)",
    ]

    private final class Calls {
        var actions: [String] = []
        var updates: [[Value]] = []
        var confirms: [[Value]] = []
        var chooses: [[Value]] = []
        var infos: [String] = []
        var toasts: [String] = []
        var transfers: [[Value]] = []
        var progress: LoomCall?
        var done = 0
        var successes: [Value] = []
    }

    private let broadcastMask = ["changeInfo", "postMessages", "editMessages", "deleteMessages", "manageCalls", "inviteUsers", "addAdmins", "postStories", "editStories", "deleteStories", "manageDirect", "banUsers", "manageWelcomeMessages"]
    private let groupMask = ["changeInfo", "deleteMessages", "banUsers", "inviteUsers", "pinMessages", "manageCalls", "anonymous", "addAdmins", "postStories", "editStories", "deleteStories", "manageRanks", "manageWelcomeMessages"]

    private func names(_ list: [String]?) -> Value { list.map { .list($0.map { .string($0) }) } ?? .null }

    private func info(kind: String, creator: Bool, mine: [String]? = nil, canAddAdmins: Bool = false, bot: Bool = false, guardBot: Bool = false, me: Bool = false) -> Value {
        let mask = kind == "broadcast" ? broadcastMask : kind == "forum" ? groupMask + ["manageTopics"] : groupMask
        return .record([
            "ready": .bool(true), "kind": .string(kind), "creator": .bool(creator), "canAddAdmins": .bool(canAddAdmins), "mine": names(mine),
            "mask": names(mask), "groupMask": names(groupMask),
            "inviteRestricted": .bool(false), "title": .string("Lab News"), "guardBot": .bool(false),
            "admin": .record(["id": .string("77"), "title": .string("Alex"), "bot": .bool(bot), "guardBot": .bool(guardBot), "deleted": .bool(false), "me": .bool(me)]),
        ])
    }

    private func participant(_ kind: String, admin: Bool = true, rights: [String]? = nil, editable: Bool = true) -> Value {
        .record(["kind": .string(kind), "admin": .bool(admin), "rights": names(rights), "editable": .bool(editable)])
    }

    private func screen(_ calls: Calls, info: Value, participant: Value, rank: String? = nil) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("FeatureScreensUI/Sources/FeatureScreensUI/Loom/channel.admin.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("channelAdmin.info") { _, _, update in update(info); return {} }
        libraries.implementSource("peers.get") { args, _, update in
            if case let .list(ids)? = args.first, !ids.isEmpty {
                update(.list([.record(["id": .string("77"), "avatar": .string("peer:77"), "title": .string("Alex"), "status": .string("online"), "statusColor": .string("accent")])]))
            }
            return {}
        }
        for name in ["update", "addMember", "joinRequests", "addGroupAdmin", "removeGroupAdmin", "upgrade", "upgradeForTransfer", "twoStep"] {
            libraries.implementAction("channelAdmin.\(name)") { args, _ in
                let rest = name == "twoStep" ? args : name == "upgradeForTransfer" ? Array(args.dropFirst()) : Array(args.dropFirst(2))
                calls.actions.append(([name] + rest.map { $0.text }).joined(separator: " "))
                if name == "update" || name == "upgrade" { calls.updates.append(rest) }
            }
        }
        libraries.implementAction("ui.open") { args, _ in if args.first?.text == "channel.inactive" { calls.actions.append("inactiveChannels") } }
        libraries.implementAsync("channelAdmin.checkTransfer") { args, call in
            calls.actions.append("checkTransfer")
            calls.progress = call
            call.onCancel { calls.actions.append("checkTransfer:cancelled") }
        }
        libraries.implementAsync("ui.ask") { _, call in calls.progress = call }
        libraries.implementAction("channelAdmin.transfer") { args, _ in calls.transfers.append([args[2], args[5]]) }
        libraries.implementAction("ui.confirm") { a, _ in calls.confirms.append(a) }; libraries.implementAction("ui.choose") { a, _ in calls.chooses.append(a) }
        libraries.implementAction("ui.info") { a, _ in calls.infos.append(a[0].text) }; libraries.implementAction("ui.toast") { a, _ in calls.toasts.append(a[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls.done += 1 }; libraries.implementAction("ui.success") { a, _ in calls.successes.append(a.first ?? .null) }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let binary = try XCTUnwrap(LoomScreenBuild.compile(file: url, prelude: prelude, libraries: libraries).binary)
        let document = try Document(data: binary)
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.admins.rights"))
        let rankValue: Value = rank.map { .string($0) } ?? .null
        let runtime = LoomRuntime(document: document, initialState: ["peerId": "10", "adminId": "77", "participant": participant, "rank": rankValue, "initialRank": rankValue, "rankText": .string(rank ?? "")], libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func row(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(row(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
    }

    private func pump(_ runtime: LoomRuntime) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
    }

    private func set(_ value: Value?) -> Set<String> { Set((value?.asList ?? []).map(\.text)) }

    func testBroadcastCreatorEditsRightsAndSaves() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "broadcast", creator: true), participant: participant("member", rights: ["changeInfo", "postMessages", "inviteUsers"]))
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Modal.Save"), "enabled": .bool(true), "loading": .bool(false)]))
        XCTAssertNotNil(row(runtime, "admin"))
        XCTAssertNil(row(runtime, "rank"))
        for id in ["changeInfo", "messages", "stories", "manageDirect", "inviteUsers", "manageCalls", "manageWelcomeMessages", "addAdmins", "dismiss"] {
            XCTAssertNotNil(row(runtime, id), id)
        }
        XCTAssertNil(row(runtime, "banUsers"))
        XCTAssertNil(row(runtime, "transfer"))
        XCTAssertNil(row(runtime, "sub.postMessages"))

        try tap(runtime, "messages")
        XCTAssertNotNil(row(runtime, "sub.postMessages"))
        try tap(runtime, "sub.editMessages")
        XCTAssertEqual(set(runtime.value(of: "edits")), ["changeInfo", "postMessages", "inviteUsers", "editMessages"])
        try tap(runtime, "messages.switch")
        XCTAssertEqual(set(runtime.value(of: "edits")), ["changeInfo", "postMessages", "inviteUsers", "editMessages", "deleteMessages"])
        try tap(runtime, "messages.switch")
        XCTAssertEqual(set(runtime.value(of: "edits")), ["changeInfo", "inviteUsers"])
        try tap(runtime, "changeInfo")
        XCTAssertEqual(set(runtime.value(of: "edits")), ["inviteUsers"])

        runtime.handle("primary")
        XCTAssertEqual(calls.updates.count, 1)
        XCTAssertEqual(calls.updates[0][0], .string("saved"))
        XCTAssertEqual(set(calls.updates[0][1]), ["inviteUsers"])
        XCTAssertEqual(calls.updates[0][2], .null)
        XCTAssertEqual(calls.updates[0][3], .bool(false))
        XCTAssertNotNil(row(runtime, "changeInfo"))
        runtime.handle("primary")
        XCTAssertEqual(calls.updates.count, 1)
        runtime.handle("saved", [.string("userBlocked")])
        XCTAssertEqual(calls.infos, ["Channel.ErrorAddBlocked"])
        XCTAssertEqual(runtime.value(of: "updating"), .bool(false))
        runtime.handle("primary")
        runtime.handle("saved", [.string("")])
        XCTAssertEqual(calls.done, 1)
    }

    func testCreatorWithAllRightsCanTransferAndDismiss() throws {
        let calls = Calls()
        let all = broadcastMask
        let runtime = try screen(calls, info: info(kind: "broadcast", creator: true), participant: participant("member", rights: all))
        XCTAssertNotNil(row(runtime, "transfer"))
        try tap(runtime, "transfer")
        XCTAssertEqual(calls.confirms.count, 1)
        XCTAssertEqual(calls.confirms[0][0], .string("transferConfirmed"))
        XCTAssertEqual(calls.confirms[0][1], .string("Channel.Admin.TransferOwnership.Confirm.Channel.Title"))
        runtime.handle("transferConfirmed")
        XCTAssertEqual(calls.actions.last, "checkTransfer")
        calls.progress?.fail(.string("cancelled"))
        pump(runtime)
        XCTAssertTrue(calls.transfers.isEmpty)
        XCTAssertTrue(calls.chooses.isEmpty)
        pump(runtime)
        runtime.handle("transferConfirmed")
        calls.progress?.fail(.string("requestPassword"))
        pump(runtime)
        XCTAssertEqual(calls.transfers.count, 1)
        XCTAssertEqual(calls.transfers[0][0], .string("transferred"))
        if case let .record(errors) = calls.transfers[0][1] {
            XCTAssertEqual(errors["limitExceeded"], .string("Login.FloodWait"))
            XCTAssertEqual(errors["adminsTooMuch"], .string("Channel.TransferOwner.ErrorAdminsTooMuch"))
        } else {
            XCTFail("errors")
        }
        runtime.handle("transferred")
        XCTAssertEqual(calls.successes, [.int(2)], "a finished transfer shows the success check for 2 s")
        XCTAssertEqual(calls.done, 1)
        calls.done = 0
        runtime.handle("transferChecked", [.string("twoStepAuthMissing")])
        XCTAssertEqual(calls.chooses.count, 1)
        XCTAssertEqual(calls.chooses[0], [.string("transferChoice"), .string("Channel.TransferOwner.Error.Text"), .string("Channel.TransferOwner.Error.Enable2FA"), .string("Channel.TransferOwner.Error.Title")])
        runtime.handle("transferChecked", [.string("adminsTooMuch")])
        XCTAssertEqual(calls.chooses[1][2], .string(""))
        runtime.handle("transferChoice", [.int(1)])
        XCTAssertEqual(calls.done, 1)
        XCTAssertEqual(calls.actions.last, "twoStep")

        try tap(runtime, "dismiss")
        XCTAssertTrue(calls.updates.isEmpty, "dismissing waits for the answer")
        calls.progress?.reply(["ok": true])
        pump(runtime)
        XCTAssertEqual(calls.updates.last?.first, .string("dismissed"))
        XCTAssertEqual(calls.updates.last?[1], .null)
        runtime.handle("dismissed", [.string("")])
        XCTAssertEqual(calls.done, 2)
    }

    func testTransferWaitsOnItsRowThroughTheAutomaticStepsAndGivesItBackWhenAsked() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "group", creator: true), participant: participant("member", rights: groupMask))
        try tap(runtime, "addAdmins")
        try tap(runtime, "transfer")
        runtime.handle("transferConfirmed")
        pump(runtime)
        XCTAssertEqual(runtime.value(of: "busy"), .string("transfer"))
        let row = try XCTUnwrap(self.row(runtime, "transfer"))
        XCTAssertTrue(row.style.busy)
        XCTAssertFalse(row.style.disabled)
        try tap(runtime, "transfer")
        runtime.handle("transferConfirmed")
        runtime.handle("primary")
        try tap(runtime, "dismiss")
        pump(runtime)
        XCTAssertEqual(calls.confirms.count, 1)
        XCTAssertEqual(calls.actions, ["checkTransfer"])
        XCTAssertTrue(calls.updates.isEmpty)

        calls.progress?.fail(.string("requestPassword"))
        pump(runtime)
        XCTAssertEqual(calls.actions.last, "upgradeForTransfer transferUpgraded")
        XCTAssertEqual(runtime.value(of: "busy"), .string("transfer"))
        XCTAssertTrue(try XCTUnwrap(self.row(runtime, "transfer")).style.busy)
        XCTAssertTrue(calls.transfers.isEmpty)
        runtime.handle("transferUpgraded", [.string("")])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "busy"), .string(""))
        XCTAssertFalse(try XCTUnwrap(self.row(runtime, "transfer")).style.busy)
        XCTAssertEqual(calls.transfers.count, 1)

        runtime.handle("transferConfirmed")
        calls.progress?.fail(.string("adminsTooMuch"))
        pump(runtime)
        XCTAssertEqual(runtime.value(of: "busy"), .string(""))
        XCTAssertEqual(calls.chooses.last?[1], .string("Group.TransferOwner.ErrorAdminsTooMuch"))

        runtime.handle("transferConfirmed")
        calls.progress?.fail(.string("requestPassword"))
        pump(runtime)
        XCTAssertEqual(runtime.value(of: "busy"), .string("transfer"))
        runtime.handle("transferUpgraded", [.string("convert.generic")])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "busy"), .string(""))
        XCTAssertEqual(calls.infos.last, "UnknownError")

        calls.actions = []
        runtime.handle("transferConfirmed")
        pump(runtime)
        runtime.cancelPendingAwaits()
        pump(runtime)
        XCTAssertEqual(calls.actions, ["checkTransfer", "checkTransfer:cancelled"])
        XCTAssertTrue(calls.transfers.count == 1)
    }

    private func loading(_ runtime: LoomRuntime) -> Value? {
        if case let .record(fields)? = runtime.value(of: "button") { return fields["loading"] }
        return nil
    }

    func testSaveWaitsInTheDoneButtonUntilItsReplyAndGivesItBackOnFailure() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "group", creator: true), participant: participant("member", rights: ["changeInfo"]))
        try tap(runtime, "banUsers")
        runtime.handle("primary")
        _ = runtime.flush()
        XCTAssertTrue(calls.actions.last?.hasPrefix("upgrade saved") == true)
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Modal.Save"), "enabled": .bool(true), "loading": .bool(true)]))
        runtime.handle("primary")
        runtime.handle("open", [.string("transfer")])
        try tap(runtime, "dismiss")
        XCTAssertEqual(calls.actions.filter { $0.hasPrefix("upgrade") }.count, 1)
        XCTAssertEqual(calls.updates.count, 1)
        XCTAssertTrue(calls.confirms.isEmpty)
        runtime.handle("saved", [.string("convert.generic")])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Modal.Save"), "enabled": .bool(true), "loading": .bool(false)]))
        XCTAssertEqual(calls.infos, ["UnknownError"])
        runtime.handle("primary")
        _ = runtime.flush()
        XCTAssertEqual(loading(runtime), .bool(true))
        runtime.handle("saved", [.string("")])
        _ = runtime.flush()
        XCTAssertEqual(calls.done, 1)
        XCTAssertEqual(loading(runtime), .bool(true))
    }

    func testSupergroupRankViewOnlyAndCreator() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "supergroup", creator: false, mine: ["changeInfo", "addAdmins"], canAddAdmins: true), participant: participant("member", rights: ["changeInfo"], editable: false), rank: "Boss")
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Modal.OK"), "enabled": .bool(true), "loading": .bool(false)]))
        XCTAssertNil(row(runtime, "rank"))
        XCTAssertNil(row(runtime, "dismiss"))
        for id in ["changeInfo", "deleteMessages", "banUsers", "inviteUsers", "pinMessages", "stories", "manageCalls", "manageWelcomeMessages", "anonymous", "addAdmins"] {
            XCTAssertNotNil(row(runtime, id), id)
        }
        try tap(runtime, "banUsers")
        try tap(runtime, "stories.switch")
        XCTAssertEqual(calls.toasts, ["Channel.Admin.CantEdit", "Channel.Admin.CantEdit"])
        XCTAssertEqual(runtime.value(of: "edits"), .null)

        let editor = Calls()
        let editing = try screen(editor, info: info(kind: "forum", creator: true), participant: participant("member", rights: ["changeInfo"]), rank: "Boss")
        XCTAssertNotNil(row(editing, "rank"))
        XCTAssertNotNil(row(editing, "manageTopics"))
        XCTAssertNil(row(editing, "stories"))
        editing.handle("input", [.string("rank"), .string("Chief 🙂")])
        XCTAssertEqual(editing.value(of: "rank"), .string("Chief "))
        editing.handle("primary")
        XCTAssertEqual(editor.updates.count, 1)
        XCTAssertEqual(set(editor.updates[0][1]), ["changeInfo"])
        XCTAssertEqual(editor.updates[0][2], .string("Chief "))
    }

    func testNewAdminIsAddedFirstUnlessBot() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "supergroup", creator: true), participant: participant("none", admin: false))
        runtime.handle("primary")
        XCTAssertEqual(calls.actions, ["addMember memberAdded"])
        runtime.handle("memberAdded", [.string("")])
        XCTAssertEqual(set(calls.updates.last?[1]), Set(groupMask).subtracting(["addAdmins", "anonymous"]))
        runtime.handle("memberAdded", [.string("failed")])
        XCTAssertEqual(calls.done, 1)

        let botCalls = Calls()
        let bot = try screen(botCalls, info: info(kind: "broadcast", creator: false, mine: ["changeInfo", "postMessages", "addAdmins"], canAddAdmins: true, bot: true), participant: participant("none", admin: false))
        XCTAssertNotNil(row(bot, "changeInfo"))
        XCTAssertNotNil(row(bot, "messages"))
        XCTAssertNil(row(bot, "stories"))
        bot.handle("primary")
        XCTAssertEqual(botCalls.updates.count, 1)
        XCTAssertEqual(set(botCalls.updates[0][1]), ["changeInfo", "postMessages"])
    }

    func testBasicGroupSavesWithoutOrWithUpgrade() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "group", creator: true), participant: participant("none", admin: false))
        XCTAssertNotNil(row(runtime, "rank"))
        XCTAssertNotNil(row(runtime, "pinMessages"))
        XCTAssertNil(row(runtime, "stories"))
        XCTAssertNil(row(runtime, "transfer"))
        runtime.handle("primary")
        XCTAssertEqual(calls.actions, ["addGroupAdmin saved"])
        runtime.handle("saved", [.string("failed")])
        try tap(runtime, "anonymous")
        runtime.handle("primary")
        XCTAssertTrue(set(calls.updates.last?[1]).contains("anonymous"))
        XCTAssertTrue(calls.actions.last?.hasPrefix("upgrade saved") == true)
        runtime.handle("saved", [.string("failed")])
        try tap(runtime, "anonymous")
        runtime.handle("primary")
        XCTAssertEqual(calls.actions.last, "addGroupAdmin saved")
        runtime.handle("saved", [.string("failed")])
        try tap(runtime, "banUsers")
        runtime.handle("primary")
        XCTAssertEqual(calls.updates.last?.first, .string("saved"))
        XCTAssertTrue(calls.actions.last?.hasPrefix("upgrade saved") == true)
        runtime.handle("saved", [.string("convert.generic")])
        XCTAssertEqual(calls.infos, ["UnknownError"])
        runtime.handle("primary")
        runtime.handle("saved", [.string("convert.tooManyChannels")])
        XCTAssertEqual(calls.actions.last, "inactiveChannels")
        XCTAssertNil(row(runtime, "dismiss"))

        let removal = Calls()
        let member = try screen(removal, info: info(kind: "group", creator: true), participant: participant("member", rights: ["changeInfo"]))
        try tap(member, "dismiss")
        XCTAssertEqual(removal.actions, [])
        removal.progress?.reply(.record(["ok": .bool(true)]))
        pump(member)
        XCTAssertEqual(removal.actions, ["removeGroupAdmin dismissed"])
    }

    func testGuardBotJoinRequests() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "supergroup", creator: true, bot: true, guardBot: true), participant: participant("member", rights: ["changeInfo"]))
        XCTAssertNotNil(row(runtime, "joinRequests"))
        try tap(runtime, "joinRequests")
        XCTAssertEqual(calls.confirms.first?[0], .string("approveMembers"))
        XCTAssertEqual(calls.confirms.first?[2], .string("Channel.Admin.ApproveMembersInfo"))
        runtime.handle("approveMembers")
        XCTAssertEqual(calls.actions.last, "joinRequests  true")
        try tap(runtime, "joinRequests")
        XCTAssertEqual(calls.actions.last, "joinRequests  false")
        try tap(runtime, "joinRequests")
        runtime.handle("approveMembers")
        runtime.handle("primary")
        XCTAssertEqual(calls.actions.last, "joinRequests saved true")
        XCTAssertNil(row(try screen(Calls(), info: info(kind: "broadcast", creator: true, bot: true, guardBot: true), participant: participant("member", rights: ["changeInfo"])), "joinRequests"))
    }

    func testStaysUnloadedWhenEmptyPeerQueryResolvesBeforeAdminInfo() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("FeatureScreensUI/Sources/FeatureScreensUI/Loom/channel.admin.loom")
        let libraries = LoomTelegramLibraries.registry()
        var publishInfo: ((Value) -> Void)?
        libraries.implementSource("channelAdmin.info") { _, _, update in
            publishInfo = update
            return {}
        }
        libraries.implementSource("peers.get") { args, _, update in
            if case let .list(ids)? = args.first, !ids.isEmpty {
                update(.list([.record(["id": .string("77"), "avatar": .string("peer:77"), "title": .string("Alex"), "status": .string("online"), "statusColor": .string("accent")])]))
            } else {
                update(.list([]))
            }
            return {}
        }
        for name in ["update", "addMember", "joinRequests", "addGroupAdmin", "removeGroupAdmin", "upgrade", "upgradeForTransfer", "twoStep", "transfer"] {
            libraries.implementAction("channelAdmin.\(name)") { _, _ in }
        }
        for name in ["confirm", "choose", "info", "toast", "done", "open"] {
            libraries.implementAction("ui.\(name)") { _, _ in }
        }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let binary = try XCTUnwrap(LoomScreenBuild.compile(file: url, prelude: prelude, libraries: libraries).binary)
        let document = try Document(data: binary)
        let runtime = LoomRuntime(document: document, initialState: ["peerId": "10", "adminId": "77", "participant": participant("member", rights: ["changeInfo"])], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "loaded"), .bool(false))
        publishInfo?(info(kind: "broadcast", creator: true))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "loaded"), .bool(true))
    }
}
