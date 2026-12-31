import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class ChannelAdminFlowTests: XCTestCase {
    private final class Calls {
        var actions: [String] = []
        var updates: [[Value]] = []
        var confirms: [[Value]] = []
        var chooses: [[Value]] = []
        var infos: [String] = []
        var toasts: [String] = []
        var transfers: [[Value]] = []
        var progress: LoomCall?, publish: ((Value) -> Void)?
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

    private func screen(_ calls: Calls, info: Value?, participant: Value, rank: String? = nil) throws -> LoomRustSession {
        let url = featureLoomFile("FeatureScreensUI/Sources/FeatureScreensUI/Loom/channel.admin.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("channelAdmin.info") { _, _, update in calls.publish = update; if let info { update(info) }; return {} }
        libraries.implementSource("peers.get") { args, _, update in
            if case let .list(ids)? = args.first {
                update(.list(ids.map { _ in .record(["id": .string("77"), "avatar": .string("peer:77"), "title": .string("Alex"), "status": .string("online"), "statusColor": .string("accent")]) }))
            }
            return {}
        }
        libraries.implementAction("channelAdmin.twoStep") { _, _ in calls.actions.append("twoStep") }
        libraries.implementAction("channelAdmin.upgradeForTransfer") { args, _ in
            calls.actions.append("upgradeForTransfer " + args[1].text)
        }
        for name in ["update", "addMember", "joinRequests", "addGroupAdmin", "removeGroupAdmin", "upgrade"] {
            libraries.implementAsync("channelAdmin.\(name)") { args, call in
                calls.actions.append(([name] + args.dropFirst(2).map(\.text)).joined(separator: " "))
                if name == "update" || name == "upgrade" { calls.updates.append(Array(args.dropFirst(2))) }
                calls.progress = call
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
        let runtime = LoomRustSession(document: document, initialState: ["peerId": "10", "adminId": "77", "participant": participant, "rank": rankValue, "initialRank": rankValue, "rankText": .string(rank ?? "")], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func row(_ runtime: LoomRustSession, _ id: String) -> Element? {
        _ = runtime.flush()
        return find(runtime, id)
    }

    private func pump(_ runtime: LoomRustSession) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = runtime.flush()
    }

    private func answer(_ calls: Calls, _ runtime: LoomRustSession, _ error: Value? = nil) {
        if let error { calls.progress?.fail(error) } else { calls.progress?.reply() }
        pump(runtime)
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
        XCTAssertEqual(calls.updates, [[.list(["inviteUsers"]), .null, .bool(false)]])
        XCTAssertNotNil(row(runtime, "changeInfo"))
        runtime.handle("primary")
        XCTAssertEqual(calls.updates.count, 1)
        answer(calls, runtime, "userBlocked")
        XCTAssertEqual(calls.infos, ["Channel.ErrorAddBlocked"])
        XCTAssertEqual(runtime.value(of: "updating"), .bool(false))
        runtime.handle("primary")
        answer(calls, runtime)
        XCTAssertEqual(calls.done, 1)
    }

    func testCreatorWithAllRightsCanTransferAndDismiss() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "broadcast", creator: true), participant: participant("member", rights: broadcastMask))
        XCTAssertNotNil(row(runtime, "transfer"))
        try tap(runtime, "transfer")
        XCTAssertEqual(calls.confirms.count, 1)
        XCTAssertEqual(calls.confirms[0][0], .string("transferConfirmed"))
        XCTAssertEqual(calls.confirms[0][1], .string("Channel.Admin.TransferOwnership.Confirm.Channel.Title"))
        runtime.handle("transferConfirmed")
        XCTAssertEqual(calls.actions.last, "checkTransfer")
        answer(calls, runtime, "cancelled")
        XCTAssertTrue(calls.transfers.isEmpty)
        XCTAssertTrue(calls.chooses.isEmpty)
        pump(runtime)
        runtime.handle("transferConfirmed")
        answer(calls, runtime, "requestPassword")
        XCTAssertEqual(calls.transfers.count, 1)
        XCTAssertEqual(calls.transfers[0][0], .string("transferred"))
        let errors = calls.transfers[0][1]
        XCTAssertEqual(errors.field("limitExceeded"), .string("Login.FloodWait"))
        XCTAssertEqual(errors.field("adminsTooMuch"), .string("Channel.TransferOwner.ErrorAdminsTooMuch"))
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
        XCTAssertEqual(calls.updates.last?.first, .null)
        answer(calls, runtime)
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

        answer(calls, runtime, "requestPassword")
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
        answer(calls, runtime, "adminsTooMuch")
        XCTAssertEqual(runtime.value(of: "busy"), .string(""))
        XCTAssertEqual(calls.chooses.last?[1], .string("Group.TransferOwner.ErrorAdminsTooMuch"))

        runtime.handle("transferConfirmed")
        answer(calls, runtime, "requestPassword")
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

    func testSaveWaitsInTheDoneButtonUntilItsReplyAndGivesItBackOnFailure() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "group", creator: true), participant: participant("member", rights: ["changeInfo"]))
        try tap(runtime, "banUsers")
        runtime.handle("primary")
        _ = runtime.flush()
        XCTAssertTrue(calls.actions.last?.hasPrefix("upgrade ") == true)
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Modal.Save"), "enabled": .bool(true), "loading": .bool(true)]))
        runtime.handle("primary")
        runtime.handle("open", [.string("transfer")])
        try tap(runtime, "dismiss")
        XCTAssertEqual(calls.actions.filter { $0.hasPrefix("upgrade") }.count, 1)
        XCTAssertEqual(calls.updates.count, 1)
        XCTAssertTrue(calls.confirms.isEmpty)
        answer(calls, runtime, "convert.generic")
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Modal.Save"), "enabled": .bool(true), "loading": .bool(false)]))
        runtime.handle("primary")
        answer(calls, runtime, "notMember")
        XCTAssertEqual(calls.infos, ["UnknownError", "MemberTagActions.NotMember"])
        runtime.handle("primary")
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "button")?.field("loading"), .bool(true))
        answer(calls, runtime)
        XCTAssertEqual(calls.done, 1)
        XCTAssertEqual(runtime.value(of: "button")?.field("loading"), .bool(true))
    }

    func testSupergroupRankViewOnlyAndCreator() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "supergroup", creator: false, mine: ["changeInfo", "addAdmins"], canAddAdmins: true), participant: participant("member", rights: ["changeInfo"], editable: false), rank: "Boss")
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Modal.OK"), "enabled": .bool(true), "loading": .bool(false)]))
        XCTAssertNil(row(runtime, "rank"))
        XCTAssertEqual(row(runtime, "rank-shown")?.style.text, "Boss")
        XCTAssertNil(row(runtime, "dismiss"))
        for id in ["changeInfo", "deleteMessages", "banUsers", "inviteUsers", "pinMessages", "stories", "manageCalls", "manageWelcomeMessages", "anonymous", "addAdmins"] {
            XCTAssertNotNil(row(runtime, id), id)
        }
        try tap(runtime, "banUsers")
        try tap(runtime, "stories.switch")
        XCTAssertEqual(calls.toasts, ["Channel.Admin.CantEdit", "Channel.Admin.CantEdit"])
        XCTAssertEqual(runtime.value(of: "edits"), .null)

        for (input, rankText, rank) in [("Chief 🙂", "Chief ", "Chief"), (" Chief 🙂 Mod ", " Chief  Mod ", "Chief  Mod")] {
            let editor = Calls()
            let editing = try screen(editor, info: info(kind: "forum", creator: true), participant: participant("member", rights: ["changeInfo"]), rank: "Boss")
            let field = try XCTUnwrap(row(editing, "rank"))
            XCTAssertNotNil(row(editing, "manageTopics"))
            XCTAssertNotNil(row(editing, "stories"))
            editing.writeBinding(field, .string(input))
            XCTAssertEqual(editing.value(of: "rankText"), .string(rankText))
            XCTAssertEqual(editing.value(of: "rank"), .string(rank))
            XCTAssertEqual(row(editing, "rank")?.style.text, rankText)
            editing.handle("primary")
            XCTAssertEqual(editor.updates, [[.list(["changeInfo"]), .string(rank), .bool(false)]])
        }
    }

    func testNewAdminIsAddedFirstUnlessBot() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "supergroup", creator: true), participant: participant("none", admin: false))
        runtime.handle("primary")
        XCTAssertEqual(calls.actions, ["addMember"])
        answer(calls, runtime)
        XCTAssertEqual(set(calls.updates.last?[0]), Set(groupMask).subtracting(["addAdmins", "anonymous"]))

        let refused = Calls()
        let rejected = try screen(refused, info: info(kind: "supergroup", creator: true), participant: participant("none", admin: false))
        rejected.handle("primary")
        answer(refused, rejected, "restricted")
        XCTAssertEqual(refused.actions, ["addMember"])
        XCTAssertEqual(refused.done, 1)

        let botCalls = Calls()
        let bot = try screen(botCalls, info: info(kind: "broadcast", creator: false, mine: ["changeInfo", "postMessages", "addAdmins"], canAddAdmins: true, bot: true), participant: participant("none", admin: false))
        XCTAssertNotNil(row(bot, "changeInfo"))
        XCTAssertNotNil(row(bot, "messages"))
        XCTAssertNil(row(bot, "stories"))
        bot.handle("primary")
        XCTAssertEqual(botCalls.updates.count, 1)
        XCTAssertEqual(set(botCalls.updates[0][0]), ["changeInfo", "postMessages"])
    }

    func testBasicGroupSavesWithoutOrWithUpgrade() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "group", creator: true), participant: participant("none", admin: false))
        XCTAssertNotNil(row(runtime, "rank"))
        XCTAssertNotNil(row(runtime, "pinMessages"))
        XCTAssertNil(row(runtime, "stories"))
        XCTAssertNil(row(runtime, "transfer"))
        runtime.handle("primary")
        XCTAssertEqual(calls.actions, ["addGroupAdmin"])
        answer(calls, runtime, "failed")
        try tap(runtime, "anonymous")
        runtime.handle("primary")
        XCTAssertTrue(set(calls.updates.last?[0]).contains("anonymous"))
        XCTAssertTrue(calls.actions.last?.hasPrefix("upgrade ") == true)
        answer(calls, runtime, "failed")
        try tap(runtime, "anonymous")
        runtime.handle("primary")
        XCTAssertEqual(calls.actions.last, "addGroupAdmin")
        answer(calls, runtime, "failed")
        try tap(runtime, "banUsers")
        runtime.handle("primary")
        XCTAssertTrue(calls.actions.last?.hasPrefix("upgrade ") == true)
        answer(calls, runtime, "convert.generic")
        XCTAssertEqual(calls.infos, Array(repeating: "UnknownError", count: 4))
        runtime.handle("primary")
        answer(calls, runtime, "convert.tooManyChannels")
        XCTAssertEqual(calls.actions.last, "inactiveChannels")
        XCTAssertNil(row(runtime, "dismiss"))

        let removal = Calls()
        let member = try screen(removal, info: info(kind: "group", creator: true), participant: participant("member", rights: ["changeInfo"]))
        try tap(member, "dismiss")
        XCTAssertEqual(removal.actions, [])
        removal.progress?.reply(.record(["ok": .bool(true)]))
        pump(member)
        XCTAssertEqual(removal.actions, ["removeGroupAdmin"])
    }

    func testGuardBotJoinRequests() throws {
        let calls = Calls()
        let runtime = try screen(calls, info: info(kind: "supergroup", creator: true, bot: true, guardBot: true), participant: participant("member", rights: ["changeInfo"]))
        XCTAssertNotNil(row(runtime, "joinRequests"))
        try tap(runtime, "joinRequests")
        XCTAssertEqual(calls.confirms.first?[0], .string("approveMembers"))
        XCTAssertEqual(calls.confirms.first?[2], .string("Channel.Admin.ApproveMembersInfo"))
        runtime.handle("approveMembers")
        XCTAssertEqual(calls.actions.last, "joinRequests true")
        answer(calls, runtime)
        try tap(runtime, "joinRequests")
        XCTAssertEqual(calls.actions.last, "joinRequests false")
        answer(calls, runtime)
        try tap(runtime, "joinRequests")
        runtime.handle("approveMembers")
        answer(calls, runtime)
        runtime.handle("primary")
        XCTAssertEqual(calls.actions.last, "joinRequests true")
        XCTAssertNil(row(try screen(Calls(), info: info(kind: "broadcast", creator: true, bot: true, guardBot: true), participant: participant("member", rights: ["changeInfo"])), "joinRequests"))
    }

    func testStaysUnloadedWhenEmptyPeerQueryResolvesBeforeAdminInfo() throws {
        let calls = Calls(), runtime = try screen(calls, info: nil, participant: participant("member", rights: ["changeInfo"]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "loaded"), .bool(false))
        calls.publish?(info(kind: "broadcast", creator: true))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "loaded"), .bool(true))
    }
}
