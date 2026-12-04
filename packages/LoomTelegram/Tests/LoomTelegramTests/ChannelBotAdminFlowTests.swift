import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class ChannelBotAdminFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the bot's peer row and the Admin Rights switch (toggleIsAdmin): as admin, the rights list grouped like legacy (channel order, expandable groups with child rights)",
        "toggling a right or a whole group (toggleRight), expanding a group (toggleIsOptionExpanded); child rights follow their group's permission",
        "rights the account itself lacks are disabled",
        "the custom title (rank) field, emoji filtered out as legacy; member mode hides the rights, the switches and sends no rank",
        "Add Bot adds it as admin (updateChannelAdminRights with the rights and rank) or as member (addBotAsMember) behind modal progress; success calls callback(chat id) and closes",
        "a failure shows the error alert and keeps the screen; a cancelled progress allows another try with the edited rights and rank",
    ]

    private final class Calls {
        var adds: [[Value]] = []
        var confirmations: [[Value]] = []
        var alerts: [Value] = []
        var toasts: [Value] = []
        var results: [Value] = []
        var completionOrder: [String] = []
        var inactiveChannels = 0
    }

    private func names(_ list: [String]) -> Value { .list(list.map { .string($0) }) }

    private func setup(kind: String, creator: Bool, allowed: [String] = [], rights: [String] = ["changeInfo", "deleteMessages", "banUsers", "inviteUsers", "pinMessages"]) -> Value {
        .record([
            "ready": .bool(true), "kind": .string(kind), "isGroup": .bool(kind != "channel"), "creator": .bool(creator),
            "allowed": names(allowed), "rights": names(rights), "adminId": .string("77"), "adminTitle": .string("Helper Bot"), "chatTitle": .string("News"),
            "bot": .record(["avatar": .string("peer:77"), "title": .string("Helper Bot")]),
        ])
    }

    private func screen(_ calls: Calls, _ setup: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ChannelAdminUI/Sources/ChannelAdminUI/Loom/channel.addbot.loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("botAdmin.setup") { _, _, update in update(setup); return {} }
        libraries.implementAction("botAdmin.add") { args, _ in calls.adds.append(args) }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirmations.append(args) }
        libraries.implementAction("ui.info") { args, _ in calls.alerts.append(args[0]) }
        libraries.implementAction("channelAdmin.inactiveChannels") { _, _ in calls.inactiveChannels += 1 }
        libraries.implementAction("ui.toast") { args, _ in
            calls.toasts.append(args[0])
            calls.completionOrder.append("toast")
        }
        libraries.implementAction("ui.done") { args, _ in
            calls.results.append(args.first ?? .null)
            calls.completionOrder.append("done")
        }
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let binary = try XCTUnwrap(LoomScreenBuild.compile(file: url, prelude: prelude, libraries: libraries).binary)
        let document = try Document(data: binary)
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Channel.AddBot.Button.Admin"))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.admins.bot"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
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

    private func rights(_ runtime: LoomRuntime) -> Set<String> {
        var value = runtime.value(of: "rights") ?? .null
        if value == .null, case let .record(setup) = runtime.value(of: "setup") { value = setup["rights"] ?? .null }
        return Set((value.asList ?? []).map(\.text))
    }

    func testChannelOrderGroupsAndAddAsAdmin() throws {
        let calls = Calls()
        let runtime = try screen(calls, setup(kind: "channel", creator: true))
        XCTAssertNotNil(row(runtime, "bot"))
        for id in ["changeInfo", "messages", "stories", "inviteUsers", "manageCalls", "welcome", "addAdmins"] {
            XCTAssertNotNil(row(runtime, id), id)
        }
        XCTAssertNil(row(runtime, "banUsers"))
        XCTAssertNil(row(runtime, "postMessages"))

        try tap(runtime, "messages")
        XCTAssertEqual(runtime.value(of: "expanded"), .list([.string("messages")]))
        XCTAssertNotNil(row(runtime, "postMessages"))
        try tap(runtime, "postMessages")
        XCTAssertEqual(rights(runtime), ["changeInfo", "deleteMessages", "banUsers", "inviteUsers", "pinMessages", "postMessages"])
        try tap(runtime, "messages.switch")
        XCTAssertEqual(rights(runtime), ["changeInfo", "deleteMessages", "banUsers", "inviteUsers", "pinMessages", "postMessages", "editMessages"])
        try tap(runtime, "messages.switch")
        XCTAssertEqual(rights(runtime), ["changeInfo", "banUsers", "inviteUsers", "pinMessages"])
        try tap(runtime, "messages")
        XCTAssertNil(row(runtime, "postMessages"))
        try tap(runtime, "changeInfo")
        XCTAssertEqual(rights(runtime), ["banUsers", "inviteUsers", "pinMessages"])

        XCTAssertTrue(runtime.handle("input", [.string("rank"), .string("Mod 🤖 ok")]))
        XCTAssertEqual(runtime.value(of: "rank"), .string("Mod  ok"))

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.confirmations.count, 1)
        XCTAssertEqual(calls.confirmations.first?.first, .string("confirmed"))
        XCTAssertEqual(calls.confirmations.first?[4], .bool(false))
        XCTAssertTrue(calls.adds.isEmpty)
        XCTAssertTrue(runtime.handle("confirmed"))
        XCTAssertTrue(runtime.handle("confirmed"))
        XCTAssertEqual(calls.adds.count, 1)
        XCTAssertEqual(calls.adds[0][0], .string("added"))
        XCTAssertEqual(calls.adds[0][1], .bool(true))
        XCTAssertEqual(Set((calls.adds[0][2].asList ?? []).map(\.text)), ["banUsers", "inviteUsers", "pinMessages"])
        XCTAssertEqual(calls.adds[0][3], .string("Mod  ok"))

        let result: Value = ["ok": true, "peerId": "9007199254740993"]
        XCTAssertTrue(runtime.handle("added", [result]))
        XCTAssertTrue(runtime.handle("added", [result]))
        XCTAssertEqual(calls.results, [.string("9007199254740993")])
        XCTAssertEqual(calls.toasts.count, 1)
        XCTAssertEqual(calls.completionOrder, ["done", "toast"])
        XCTAssertEqual(runtime.value(of: "phase"), .string("closed"))
    }

    func testMemberModeHidesRightsSwitchesButtonAndSendsNoRank() throws {
        let calls = Calls()
        let runtime = try screen(calls, setup(kind: "supergroup", creator: true))
        XCTAssertNotNil(row(runtime, "rank"))
        try tap(runtime, "admin")
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Channel.AddBot.Button.Member")]))
        XCTAssertNil(row(runtime, "changeInfo"))
        XCTAssertNil(row(runtime, "rank"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("confirmed"))
        XCTAssertEqual(calls.adds.first?[1], .bool(false))
        XCTAssertEqual(calls.adds.first?[3], .null)
        try tap(runtime, "admin")
        XCTAssertEqual(runtime.value(of: "isAdmin"), .bool(false))
        XCTAssertTrue(runtime.handle("added", [.record(["ok": .bool(false), "memberError": .string("generic")])]))
        try tap(runtime, "admin")
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("Channel.AddBot.Button.Admin")]))
    }

    func testRightsTheAccountLacksAreDisabledAndFailureKeepsTheScreen() throws {
        let calls = Calls()
        let runtime = try screen(calls, setup(kind: "forum", creator: false, allowed: ["deleteMessages", "manageTopics"]))
        XCTAssertEqual(row(runtime, "changeInfo")?.style.disabled, true)
        XCTAssertEqual(row(runtime, "manageTopics")?.style.disabled, false)
        try tap(runtime, "changeInfo")
        try tap(runtime, "manageTopics")
        XCTAssertEqual(rights(runtime), ["changeInfo", "deleteMessages", "banUsers", "inviteUsers", "pinMessages", "manageTopics"])

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("confirmed"))
        XCTAssertTrue(runtime.handle("added", [.record(["ok": .bool(false), "rightsError": .string("tooMuchBots")])]))
        XCTAssertEqual(calls.alerts, [.string("Channel.TooMuchBots")])
        XCTAssertEqual(runtime.value(of: "phase"), .string("idle"))
        XCTAssertTrue(calls.results.isEmpty)
        XCTAssertEqual(calls.inactiveChannels, 0)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("confirmed"))
        XCTAssertTrue(runtime.handle("added", [.record(["ok": .bool(false), "inactive": .bool(true)])]))
        XCTAssertEqual(calls.alerts.count, 1)
        XCTAssertEqual(calls.inactiveChannels, 1)
        XCTAssertEqual(calls.adds.count, 2)
        XCTAssertEqual(runtime.value(of: "phase"), .string("idle"))
    }

    func testMemberAndPromotionRepliesSelectTheirOriginalErrorKeys() throws {
        for kind in ["channel", "supergroup"] {
            let calls = Calls()
            let runtime = try screen(calls, setup(kind: kind, creator: true))
            let cases = [
                ("memberError", "bot", "Channel.AddBotErrorHaveRights"),
                ("memberError", "kicked", "Channel.AddUserKickedError"),
                ("rightsError", "kicked", "Channel.AddAdminKickedError"),
                ("memberError", "generic", "UnknownError"),
                ("rightsError", "generic", "Channel.Admins.AddAdminError"),
                ("memberError", "restricted", "Channel.ErrorAddBlocked"),
                ("rightsError", "restricted", kind == "channel" ? "Channel.ErrorAddBlocked" : "Group.ErrorAddBlocked"),
                ("memberError", "notMutualContact", "ChannelInfo.AddUserLeftError"),
                ("rightsError", "notMutualContact", kind == "channel" ? "ChannelInfo.AddUserLeftError" : "GroupInfo.AddUserLeftError"),
            ]
            for (field, code, key) in cases {
                XCTAssertTrue(runtime.handle("confirmed"))
                XCTAssertTrue(runtime.handle("added", [.record(["ok": .bool(false), field: .string(code)])]))
                XCTAssertEqual(calls.alerts.last, .string(key))
            }
            XCTAssertEqual(calls.alerts.count, cases.count)
        }
    }

    func testCancelledProgressAllowsRetryWithTheEditedRightsAndRank() throws {
        let calls = Calls()
        let runtime = try screen(calls, setup(kind: "channel", creator: true, rights: ["editMessages", "manageDirect"]))
        try tap(runtime, "changeInfo")
        XCTAssertTrue(runtime.handle("input", [.string("rank"), .string("Helper")]))
        XCTAssertTrue(runtime.handle("input", [.string("rank"), .string("")]))
        XCTAssertTrue(runtime.handle("submit", [.string("rank")]))
        XCTAssertTrue(runtime.handle("confirmed"))
        XCTAssertTrue(runtime.handle("added", [["ok": false]]))
        XCTAssertEqual(runtime.value(of: "phase"), .string("idle"))
        XCTAssertTrue(calls.alerts.isEmpty)
        XCTAssertTrue(calls.results.isEmpty)
        XCTAssertEqual(calls.inactiveChannels, 0)

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("confirmed"))
        XCTAssertEqual(calls.confirmations.count, 2)
        XCTAssertEqual(calls.adds.count, 2)
        XCTAssertEqual(calls.adds[0], calls.adds[1])
        XCTAssertEqual(Set((calls.adds[1][2].asList ?? []).map(\.text)), ["editMessages", "manageDirect", "changeInfo"])
        XCTAssertEqual(calls.adds[1][3], .string(""))
    }

    func testChildRightsFollowTheirGroupsPermission() throws {
        let calls = Calls()
        let runtime = try screen(calls, setup(kind: "channel", creator: false, allowed: ["postMessages"]))
        XCTAssertEqual(row(runtime, "messages")?.style.disabled, false)
        XCTAssertEqual(row(runtime, "stories")?.style.disabled, true)
        try tap(runtime, "stories")
        XCTAssertEqual(runtime.value(of: "expanded"), .list([]))
        try tap(runtime, "messages")
        try tap(runtime, "editMessages")
        XCTAssertTrue(rights(runtime).contains("editMessages"))
    }

    func testWithoutEmojiMatchesLegacyFilter() {
        let libraries = LoomTelegramLibraries.registry()
        func strip(_ s: String) -> Value { libraries.callPure("text.withoutEmoji", [.string(s)]) }
        XCTAssertEqual(strip("Admin 1#"), .string("Admin 1#"))
        XCTAssertEqual(strip("a👍🏽b❤️c👨‍👩‍👧d"), .string("abcd"))
        XCTAssertEqual(strip("©®™"), .string("©®™"))
    }
}
