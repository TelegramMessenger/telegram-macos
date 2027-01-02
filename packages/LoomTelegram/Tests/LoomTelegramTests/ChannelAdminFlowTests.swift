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
        var transfers: [[Value]] = []
        var progress: LoomCall?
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
        libraries.implementSource("channelAdmin.info") { _, _, update in if let info { update(info) }; return {} }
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
        libraries.implementAction("ui.info") { a, _ in calls.infos.append(a[0].text) }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let binary = try XCTUnwrap(LoomScreenBuild.compile(file: url, prelude: prelude, libraries: libraries).binary)
        let document = try Document(data: binary)
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.admins.rights"))
        let rankValue: Value = rank.map { .string($0) } ?? .null
        let runtime = LoomRustSession(document: document, initialState: [
            "info": document.state[try XCTUnwrap(document.slot(named: "info"))].initial, "admins": .null, "unsaved": false,
            "peerId": "10", "adminId": "77", "participant": participant, "rank": rankValue, "initialRank": rankValue, "rankText": .string(rank ?? ""),
        ], libraries: libraries, trust: .app)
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
}
