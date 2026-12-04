import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-049):
// - analytics screen peerInfoMediaMembers with the profile analytics context, clear background, no bar, no vertical elasticity
// - member list from CachedGroupData (basic group) or the recent channel member list (supergroup), sorted by activity, then presence, then participant order
// - status: bot history access, user presence, otherwise "recently"; typing activity replaces the status; story ring for members with stories
// - rank badge: owner / admin (highlightAdmins) and member tags; owner and admin get a coloured pill
// - row tap opens the member's profile (PeerInfoController.push); a row being removed is disabled
// - avatar with stories opens StoryModalController.ShowStories for the member
// - editing: deletable members get a remove button -> removePeer; non-deletable members get none
// - basic group menu: Delete when the account may remove the member (creator; admin for members; member for people it invited)
// - supergroup menu: Edit Tag (own tag with editRank or manageRanks), Restrict (banMembers, not self or owner, admins only when promoted by us or we are the creator), Promote (addAdmins, non-admins), separator + Delete (same rule as Restrict)
// - Edit Tag -> showChannelParticipant; Restrict -> showRestrictMember then updateMemberBannedRights; Promote -> ChannelAdminModalController
// - tag badge tap: with Edit Tag permission a one-item Edit Tag menu, otherwise (supergroup, non-empty tag) showUserTagInfo
// - removePeer: marks the row removing, supergroup -> updateMemberBannedRights(banReadMessages, forever), basic group -> removePeerMember, clears removing when done; an analytics-excluded member excludes the screen scope
// - supergroups over 100 members show the first 50 with Show More (hidden when members are hidden and we are not an admin); Show More expands the full list
// - scrolling to the bottom loads more supergroup members (loadMore)
// - visible user rows refresh their story stats (refreshStoryStatsForPeerIds)

final class PeerMediaGroupMembersFlowTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(80, maxWidth), height: 15)
        }

        func imageSize(_ element: Element) -> CGSize { CGSize(width: 16, height: 16) }
    }

    private final class Harness {
        let runtime: LoomRuntime
        let document: Document
        var calls: [[String]] { log.calls }
        var menu: Value? { log.menu }
        private let log = Calls()

        func publish(_ data: Value) throws {
            try XCTUnwrap(log.update)(data)
            _ = runtime.flush()
        }

        private final class Calls {
            var calls: [[String]] = []
            var menu: Value?
            var pick: ((String) -> Void)?
            var update: ((Value) -> Void)?
        }

        init(rows: [Value], editing: Bool = false, removing: [String: Value] = [:], memberCount: Int = 0, membersHidden: Bool = false) throws {
            let libraries = LoomTelegramLibraries.registry()
            let log = self.log
            libraries.implementSource("groupMembers.state") { _, _, update in
                log.update = update
                update(.record([
                    "rows": .list(rows), "editing": .bool(editing),
                    "removing": .record(removing), "memberCount": .int(memberCount), "membersHidden": .bool(membersHidden),
                    "isAdmin": false, "highlightAdmins": true, "ownerColor": "accent", "adminColor": "green",
                    "background": "card", "text": "text", "secondary": "secondary", "border": "separator", "accent": "accent",
                    "horizontalInset": .int(0), "maxWidth": .null, "radius": .int(10),
                ]))
                return {}
            }
            libraries.implementAction("groupMembers.perform") { args, _ in log.calls.append(args.map(\.text)) }
            libraries.implementAction("groupMembers.loadMore") { _, _ in log.calls.append(["loadMore"]) }
            libraries.implementAction("ui.menu") { args, call in
                log.menu = args[1]
                log.pick = { call.send(args[0].text, [.string($0)]) }
            }

            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peerinfo.groupmembers.loom"), encoding: .utf8)
            document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            runtime.root.forEachDescendant { list in
                if list.isLazy {
                    for index in 0..<list.rowCount { _ = runtime.realize(list, row: index) }
                }
            }
            LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 520, height: 3_000))
            var result: Element?
            runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
            return result
        }

        func act(_ id: String, _ action: (Element) -> Int32?) throws {
            let row = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(action(row), id), on: row)
            _ = runtime.flush()
        }

        func pick(_ action: String) throws {
            try XCTUnwrap(log.pick)(action)
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            _ = runtime.flush()
        }
    }

    private func row(_ id: String, _ fields: [String: Value] = [:]) -> Value {
        .record([
            "id": .string(id), "title": "Member", "avatar": "avatar", "role": "member",
            "markWidth": .null, "leftMarkWidth": .null, "presenceText": "online", "presenceColor": "accent",
        ].merging(fields) { _, override in override })
    }

    private func menu(_ id: String, _ title: String, _ icon: String, destructive: Bool = false) -> Value {
        .record(["id": .string(id), "title": .string(title), "icon": .string(icon), "destructive": .bool(destructive)])
    }

    func testProfileStoryAndMemberMenus() throws {
        let normalMenu: [Value] = [
            menu("restrict", "Channel.Member.Restrict", "menu_restrict"), menu("promote", "Channel.Member.Promote", "menu_promote"),
            .record(["separator": true]), menu("remove", "PeerInfo.Group.Menu.Delete", "menu_delete", destructive: true),
        ]
        let harness = try Harness(rows: [
            row("1", ["story": .bool(true), "activity": .bool(true), "channelParticipant": true, "restrict": true, "promote": true, "remove": true]),
            row("2", ["rank": "Founder", "role": "owner", "channelParticipant": true]),
            row("3", ["rank": "Helper", "channelParticipant": true, "editTag": true, "remove": true]),
        ])

        try harness.act("1") { $0.style.onTap }
        try harness.act("story:1") { $0.style.onChange }
        for action in ["restrict", "promote", "remove"] {
            try harness.act("1") { $0.style.onMenu }
            XCTAssertEqual(harness.menu, .list(normalMenu))
            try harness.pick(action)
        }
        try harness.act("tag:2") { $0.style.onTap }
        try harness.act("tag:3") { $0.style.onTap }
        XCTAssertEqual(harness.menu, .list([menu("editTag", "Channel.Member.EditTag", "menu_tag_rename")]))
        try harness.pick("editTag")

        XCTAssertEqual(harness.calls, [["1", "profile"], ["1", "story"], ["1", "restrict"], ["1", "promote"], ["1", "remove"], ["2", "tagInfo"], ["3", "editTag"]])
        XCTAssertEqual(harness.runtime.value(of: "menuPeer"), .string(""))
    }

    func testActiveMemberKeepsTheSameActivityMediaAcrossCaptionChanges() throws {
        func member(_ animation: Int, _ text: String) -> Value {
            row("1", ["activity": .record(["animation": .int(animation), "text": .string(text)])])
        }

        let harness = try Harness(rows: [member(1, "typing")])
        func activityMedia() -> Element? {
            _ = harness.element("1")
            var result: Element?
            harness.runtime.root.forEachDescendant {
                if $0.style.image == "groupMemberActivity:1" { result = $0 }
            }
            return result
        }

        func update(_ member: Value) throws {
            let value = try XCTUnwrap(harness.runtime.value(of: "data"))
            guard case .record(var data) = value else {
                XCTFail("Missing group members state")
                return
            }
            data["rows"] = .list([member])
            try harness.publish(.record(data))
        }

        let initial = try XCTUnwrap(activityMedia())
        try update(member(4, "choosing a sticker"))
        XCTAssertTrue(activityMedia() === initial)
        try update(member(4, "watching 👩🏽‍💻"))
        XCTAssertTrue(activityMedia() === initial)
        try update(row("1"))
        XCTAssertNil(activityMedia())
    }

    func testEditingAvailabilityUsesDeletableRowsNotTagPermissions() throws {
        let h = try Harness(rows: [])
        XCTAssertEqual(h.runtime.value(of: "canEdit"), .bool(false))
        func update(_ rows: [Value], removing: [String: Value] = [:], basic: Bool = false) throws {
            guard case .record(var data)? = h.runtime.value(of: "data") else { return XCTFail("Missing state") }
            data["rows"] = .list(rows)
            data["removing"] = .record(removing)
            data["basicGroup"] = .bool(basic)
            try h.publish(.record(data))
        }
        for basic in [false, true] {
            let tagOnly = row("1", ["editTag": true, "deletable": false, "role": "owner"])
            let deletable = row("2", ["deletable": true, "presence": "recently"])
            try update([tagOnly], basic: basic)
            XCTAssertEqual(h.runtime.value(of: "canEdit"), .bool(false))
            try update([tagOnly, deletable], basic: basic)
            XCTAssertEqual(h.runtime.value(of: "canEdit"), .bool(true))
            try update([tagOnly, deletable], removing: ["2": true], basic: basic)
            XCTAssertEqual(h.runtime.value(of: "canEdit"), .bool(false))
            try update([tagOnly, deletable], basic: basic)
            XCTAssertEqual(h.runtime.value(of: "canEdit"), .bool(true))
            try update([tagOnly], basic: basic)
            XCTAssertEqual(h.runtime.value(of: "canEdit"), .bool(false))
        }
    }

    func testEditingAvailabilityFollowsCollapsedMembersAndExpansion() throws {
        let rows = (1...51).map { row(String($0), ["deletable": .bool($0 == 51)]) }
        let h = try Harness(rows: rows, memberCount: 101)
        XCTAssertEqual(h.runtime.value(of: "canEdit"), .bool(false))
        try h.act("showMore") { $0.style.onTap }
        XCTAssertEqual(h.runtime.value(of: "canEdit"), .bool(true))
        guard case .record(var data)? = h.runtime.value(of: "data") else { return XCTFail("Missing state") }
        data["removing"] = .record(["51": true])
        try h.publish(.record(data))
        XCTAssertEqual(h.runtime.value(of: "canEdit"), .bool(false))
        data["removing"] = .record([:])
        try h.publish(.record(data))
        XCTAssertEqual(h.runtime.value(of: "canEdit"), .bool(true))
    }

    func testEditingAndRemovingRows() throws {
        let harness = try Harness(rows: [
            row("1", ["deletable": .bool(true)]),
            row("2", ["deletable": .bool(true)]),
            row("3", ["deletable": .bool(false)]),
        ], editing: true, removing: ["2": true])

        try harness.act("1") { $0.style.onTap }
        try harness.act("2") { $0.style.onTap }
        try harness.act("3") { $0.style.onTap }
        try harness.act("remove:1") { $0.style.onTap }
        XCTAssertTrue(try XCTUnwrap(harness.element("remove:2")).style.disabled)
        XCTAssertNil(harness.element("remove:3"))
        XCTAssertEqual(harness.calls, [["3", "profile"], ["1", "remove"]])
    }

    func testRemovalAndRankFollowTheMemberAcrossStylePages() throws {
        let rows = (1...257).map { number in
            row(String(number), ["deletable": true, "rank": number == 257 ? "Helper" : .null, "channelParticipant": true])
        }
        let harness = try Harness(rows: rows, editing: true, removing: ["257": true])
        XCTAssertTrue(try XCTUnwrap(harness.element("remove:257")).style.disabled)
        XCTAssertFalse(try XCTUnwrap(harness.element("remove:256")).style.disabled)
        XCTAssertNotNil(harness.element("tag:257"))

        guard case .record(var data)? = harness.runtime.value(of: "data") else { return XCTFail("Missing group members state") }
        data["rows"] = .list(Array(rows.reversed()))
        data["removing"] = .record(["256": true])
        try harness.publish(.record(data))
        XCTAssertFalse(try XCTUnwrap(harness.element("remove:257")).style.disabled)
        XCTAssertTrue(try XCTUnwrap(harness.element("remove:256")).style.disabled)
        try harness.act("tag:257") { $0.style.onTap }
        XCTAssertEqual(harness.calls, [["257", "tagInfo"]])
    }

    func testShowMorePagingAndVisibleRange() throws {
        let rows = (1...54).map { row(String($0)) }
        let harness = try Harness(rows: rows, memberCount: 101)
        XCTAssertNotNil(harness.element("50"))
        XCTAssertNil(harness.element("51"))
        XCTAssertTrue(harness.runtime.handle("viewportChanged", [.int(2_568), .int(156), .int(20)]))
        XCTAssertEqual(harness.runtime.value(of: "visible"), .list(["50"]))

        try harness.act("showMore") { $0.style.onTap }
        XCTAssertEqual(harness.runtime.value(of: "expanded"), .bool(true))
        XCTAssertNotNil(harness.element("54"))
        XCTAssertNil(harness.element("showMore"))
        XCTAssertEqual(harness.runtime.value(of: "visible"), .list(["50", "51", "52"]))
        XCTAssertTrue(harness.runtime.handle("loadMore", [.string("list")]))
        XCTAssertEqual(harness.calls, [["loadMore"]])
    }

    func testHiddenMembershipAndEmptyGroup() throws {
        let hidden = try Harness(rows: (1...54).map { row(String($0)) }, memberCount: 101, membersHidden: true)
        XCTAssertNotNil(hidden.element("50"))
        XCTAssertNil(hidden.element("51"))
        XCTAssertNil(hidden.element("showMore"))

        let empty = try Harness(rows: [])
        XCTAssertNil(empty.element("showMore"))
        XCTAssertEqual(empty.runtime.value(of: "visible"), .list([]))
    }

    func testMetaDisabledRowsPlainRanksAndEmptyMenus() throws {
        let harness = try Harness(rows: [
            row("1", ["remove": true]),
            row("2", ["rank": "Admin", "role": "admin"]),
        ], removing: ["1": true])
        XCTAssertEqual(harness.document.meta["analytics"], .string("peer_info.media.members"))
        XCTAssertEqual(harness.document.meta["background"], .string("clear"))

        try harness.act("1") { $0.style.onTap }
        XCTAssertNil(harness.element("tag:2"))
        try harness.act("2") { $0.style.onMenu }
        XCTAssertNil(harness.menu)
        XCTAssertNil(harness.element("remove:1"))
        XCTAssertEqual(harness.calls, [])
    }

    func testEditingAccessibilityRemove() throws {
        let harness = try Harness(rows: [
            row("1", ["deletable": .bool(true)]),
            row("2", ["deletable": .bool(true)]),
        ], editing: true, removing: ["2": true])
        try harness.act("1") { $0.style.onAccessibilityAction }
        try harness.act("2") { $0.style.onAccessibilityAction }
        XCTAssertEqual(harness.calls, [["1", "remove"]])
    }
}
