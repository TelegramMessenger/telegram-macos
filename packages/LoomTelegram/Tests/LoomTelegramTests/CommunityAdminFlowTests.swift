import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class CommunityAdminFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the admin's peer row, then the three rights (Edit info, Manage linked chats, Ban members) as switches with the participant's current rights or the defaults for a new admin",
        "toggling a right updates the draft; edits are kept when the peer arrives later",
        "Save / Add Admin (by whether the peer is already an admin) sends the rights (updateChannelAdminRights); success closes, a failure shows the mapped error alert and allows another try",
        "Dismiss Admin (existing admins only) asks Community.Admin.DismissConfirm, then removes the rights and closes; a failure shows the error alert",
        "the creator's rights are read-only",
        "closing during an update ignores its late reply",
    ]

    private final class Calls {
        var peerIds: [Value] = []
        var updatePeer: ((Value) -> Void)?
        var updates: [Value] = []
        var confirmations: [[Value]] = []
        var alerts: [Value] = []
        var done = 0
    }

    private func rights(_ changeInfo: Bool, _ manageLinkedPeers: Bool, _ banUsers: Bool) -> Value {
        .record(["changeInfo": .bool(changeInfo), "manageLinkedPeers": .bool(manageLinkedPeers), "banUsers": .bool(banUsers)])
    }

    private func screen(_ calls: Calls, role: String, initialRights: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CommunityUI/Sources/CommunityUI/Loom/community.admins.rights.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("community.adminEditor") { _, _, update in
            update(.record(["id": .string("42"), "role": .string(role), "rights": initialRights]))
            return {}
        }
        libraries.implementSource("peers.get") { args, _, update in
            calls.peerIds = args
            calls.updatePeer = update
            return {}
        }
        libraries.implementAction("community.updateAdminRights") { args, _ in calls.updates.append(args[0]) }
        libraries.implementAction("ui.confirm") { args, _ in calls.confirmations.append(args) }
        libraries.implementAction("ui.info") { args, _ in calls.alerts.append(args[0]) }
        libraries.implementAction("ui.done") { _, _ in calls.done += 1 }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "CommunityAdmin.AddAdmin")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("CommunityAdmin.AddAdmin"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["width"], .int(350))
        XCTAssertEqual(document.meta["height"], .int(360))
        XCTAssertEqual(document.meta["ready"], .string("editor"))
        XCTAssertEqual(document.meta["analytics"], .string("community.admins.rights"))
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

    func testNewAdminUsesDefaultsAndKeepsEditsWhenThePeerArrives() throws {
        let calls = Calls()
        let runtime = try screen(calls, role: "member", initialRights: rights(true, true, true))
        XCTAssertEqual(calls.peerIds, [.list([.string("42")])])
        XCTAssertNil(row(runtime, "admin"))
        XCTAssertNil(row(runtime, "dismiss"))
        try tap(runtime, "changeInfo")
        try tap(runtime, "manageLinkedPeers")
        try tap(runtime, "banUsers")
        calls.updatePeer?(.list([.record(["id": .string("42"), "avatar": .string("peer:42"), "title": .string("Ada")])]))
        XCTAssertNotNil(row(runtime, "admin"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.updates, [rights(false, false, false)])
        XCTAssertEqual(runtime.value(of: "phase"), .string("updating"))
        XCTAssertTrue(runtime.handle("adminRightsResult", [.null]))
        XCTAssertEqual(runtime.value(of: "phase"), .string("closed"))
        XCTAssertEqual(calls.done, 1)
    }

    func testSaveFailureEnablesEditingAndRetriesWithoutLosingRights() throws {
        let calls = Calls()
        let runtime = try screen(calls, role: "admin", initialRights: rights(true, false, true))
        try tap(runtime, "banUsers")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(row(runtime, "changeInfo")?.style.disabled, true)
        XCTAssertEqual(row(runtime, "dismiss")?.style.disabled, true)
        try tap(runtime, "changeInfo")
        try tap(runtime, "dismiss")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.updates, [rights(true, false, false)])
        XCTAssertTrue(calls.confirmations.isEmpty)

        XCTAssertTrue(runtime.handle("adminRightsResult", [.string("Group.ErrorAddBlocked")]))
        XCTAssertEqual(runtime.value(of: "phase"), .string("idle"))
        XCTAssertEqual(runtime.value(of: "edits"), rights(true, false, false))
        XCTAssertEqual(calls.alerts, [.string("Group.ErrorAddBlocked")])
        XCTAssertEqual(calls.done, 0)
        try tap(runtime, "manageLinkedPeers")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.updates, [rights(true, false, false), rights(true, true, false)])
        XCTAssertTrue(runtime.handle("adminRightsResult", [.null]))
        XCTAssertEqual(runtime.value(of: "phase"), .string("closed"))
        XCTAssertEqual(calls.done, 1)
    }

    func testDismissalRequiresConfirmationAndClosesOnSuccess() throws {
        let calls = Calls()
        let runtime = try screen(calls, role: "admin", initialRights: rights(true, false, false))
        try tap(runtime, "dismiss")
        let confirmation: [Value] = [.string("dismissConfirmed"), .null, .string("CommunityAdmin.DismissConfirm")]
        XCTAssertEqual(calls.confirmations, [confirmation])
        XCTAssertTrue(calls.updates.isEmpty)
        XCTAssertEqual(runtime.value(of: "phase"), .string("idle"))
        try tap(runtime, "dismiss")
        XCTAssertEqual(calls.confirmations, [confirmation, confirmation])
        XCTAssertTrue(runtime.handle("dismissConfirmed"))
        XCTAssertTrue(runtime.handle("dismissConfirmed"))
        XCTAssertEqual(calls.updates, [.null])
        XCTAssertTrue(runtime.handle("adminRightsResult", [.null]))
        XCTAssertEqual(runtime.value(of: "phase"), .string("closed"))
        XCTAssertEqual(calls.done, 1)
    }

    func testCreatorIsReadOnly() throws {
        let calls = Calls()
        let runtime = try screen(calls, role: "creator", initialRights: rights(true, true, true))
        for id in ["changeInfo", "manageLinkedPeers", "banUsers"] {
            XCTAssertEqual(row(runtime, id)?.style.disabled, true)
            try tap(runtime, id)
        }
        XCTAssertNil(row(runtime, "dismiss"))
        XCTAssertEqual(runtime.value(of: "edits"), .null)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(calls.updates.isEmpty)
        XCTAssertTrue(calls.confirmations.isEmpty)
        XCTAssertEqual(runtime.value(of: "phase"), .string("closed"))
        XCTAssertEqual(calls.done, 1)
    }

    func testClosingDuringAnUpdateIgnoresItsLateReply() throws {
        let calls = Calls()
        let runtime = try screen(calls, role: "admin", initialRights: rights(true, false, true))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertTrue(runtime.handle("adminRightsResult", [.string("Group.ErrorAddBlocked")]))
        XCTAssertTrue(calls.alerts.isEmpty)
        XCTAssertEqual(calls.done, 1)
        XCTAssertEqual(runtime.value(of: "phase"), .string("closed"))
    }

    func testLegacyEntriesOrderL10nKeysAndToggleStatesAcrossRoles() throws {
        func ids(_ runtime: LoomRuntime) -> [String] {
            _ = runtime.flush()
            var out: [String] = []
            runtime.root.forEachDescendant { if !$0.style.id.isEmpty { out.append($0.style.id) } }
            return out
        }
        func texts(_ runtime: LoomRuntime) -> [String] {
            _ = runtime.flush()
            var out: [String] = []
            runtime.root.forEachDescendant { if $0.kind == .text { out.append($0.style.text) } }
            return out
        }
        func toggles(_ runtime: LoomRuntime) -> [(on: Bool, disabled: Bool)] {
            _ = runtime.flush()
            var out: [(on: Bool, disabled: Bool)] = []
            runtime.root.forEachDescendant {
                if $0.kind == .toggle { out.append(($0.style.value != 0, $0.style.disabled)) }
            }
            return out
        }
        let peerList: Value = .list([.record(["id": .string("42"), "avatar": .string("peer:42"), "title": .string("Ada")])])

        let adminCalls = Calls()
        let admin = try screen(adminCalls, role: "admin", initialRights: rights(true, false, true))
        adminCalls.updatePeer?(peerList)
        XCTAssertEqual(ids(admin), ["admin", "changeInfo", "manageLinkedPeers", "banUsers", "dismiss"])
        XCTAssertEqual(texts(admin), [
            "Ada",
            "CommunityAdmin.PermissionsHeader",
            "CommunityAdmin.EditName",
            "CommunityAdmin.EditGroupList",
            "CommunityAdmin.BanMembers",
            "CommunityAdmin.Dismiss",
        ])
        XCTAssertEqual(toggles(admin).map(\.on), [true, false, true])
        XCTAssertEqual(toggles(admin).map(\.disabled), [false, false, false])
        let adminRow = try XCTUnwrap(row(admin, "admin"))
        var avatar: Element?
        adminRow.forEachDescendant { if avatar == nil && $0.kind == .image { avatar = $0 } }
        XCTAssertEqual(avatar?.style.width, 40)
        XCTAssertEqual(avatar?.style.height, 40)
        var dismissText: Element?
        try XCTUnwrap(row(admin, "dismiss")).forEachDescendant { if dismissText == nil && $0.kind == .text { dismissText = $0 } }
        XCTAssertEqual(dismissText?.style.foreground, .token("red"))

        let memberCalls = Calls()
        let member = try screen(memberCalls, role: "member", initialRights: rights(true, true, true))
        memberCalls.updatePeer?(peerList)
        XCTAssertEqual(ids(member), ["admin", "changeInfo", "manageLinkedPeers", "banUsers"])
        XCTAssertEqual(texts(member), [
            "Ada",
            "CommunityAdmin.PermissionsHeader",
            "CommunityAdmin.EditName",
            "CommunityAdmin.EditGroupList",
            "CommunityAdmin.BanMembers",
        ])
        XCTAssertEqual(toggles(member).map(\.on), [true, true, true])
        XCTAssertEqual(toggles(member).map(\.disabled), [false, false, false])

        let creatorCalls = Calls()
        let creator = try screen(creatorCalls, role: "creator", initialRights: rights(true, true, true))
        creatorCalls.updatePeer?(peerList)
        XCTAssertEqual(ids(creator), ["admin", "changeInfo", "manageLinkedPeers", "banUsers"])
        XCTAssertEqual(toggles(creator).map(\.on), [true, true, true])
        XCTAssertEqual(toggles(creator).map(\.disabled), [true, true, true])
    }
}
