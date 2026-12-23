@testable import ClientApp
import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientInviteLinksTests: SampleProfileTests {
    private let own = SamplePeers.id(1)
    private let club = ClientSampleChannels.club.id
    private let diary = ClientSampleChannels.diary.id

    private func openLinksFromVisibility(_ run: SampleProfile, _ peerId: PeerId) throws -> Screen {
        _ = try run.open(peerId)
        XCTAssertTrue(run.wait { run.page?.value("bar") != .null })
        try run.act("Navigation.Edit")
        XCTAssertTrue(run.wait { run.page?.value("data") != .null })
        let editor = try XCTUnwrap(run.page)
        editor.send("open", [.string("link")])
        XCTAssertTrue(run.wait { run.page !== editor && run.page?.value("data").fields?["ready"] == true })
        let visibility = try XCTUnwrap(run.page)
        visibility.send("open", [.string("manageLinks")])
        XCTAssertTrue(run.wait { run.page !== visibility && run.page?.value("data").fields?["ready"] == true })
        return try XCTUnwrap(run.page)
    }

    private func openLinks(_ run: SampleProfile, _ peerId: PeerId, isChannel: Bool) throws -> Screen {
        _ = try run.open(peerId)
        let profile = try XCTUnwrap(run.page)
        run.pages?.openInviteLinks(["peerId": .string(String(peerId.toInt64())), "isChannel": .bool(isChannel)])
        XCTAssertTrue(run.wait { run.page !== profile && run.page?.value("data").fields?["ready"] == true })
        return try XCTUnwrap(run.page)
    }

    private func activeLinks(_ screen: Screen) -> [LoomRecord] {
        screen.value("data").fields?["active"]?.asList?.compactMap(\.fields) ?? []
    }

    private func revokedLinks(_ screen: Screen) -> [LoomRecord] {
        screen.value("data").fields?["revoked"]?.asList?.compactMap(\.fields) ?? []
    }

    func testInviteLinkRecordsAndSpecsMatchContract() {
        let pricing = StarsSubscriptionPricing(period: LoomAppDataInviteRecords.subscriptionPeriod, amount: StarsAmount(value: 250, nanos: 500))
        let invitation = ExportedInvitation.link(link: "https://t.me/+test", title: "VIP", isPermanent: false, requestApproval: true, isRevoked: false, adminId: own, date: 100, startDate: 110, expireDate: 900, usageLimit: 20, count: 5, requestedCount: 2, pricing: pricing)
        let record = LoomAppDataInviteRecords.link(invitation).fields
        XCTAssertEqual(record?["url"], "https://t.me/+test")
        XCTAssertEqual(record?["title"], "VIP")
        XCTAssertEqual(record?["permanent"], false)
        XCTAssertEqual(record?["revoked"], false)
        XCTAssertEqual(record?["approval"], true)
        XCTAssertEqual(record?["paid"], true)
        XCTAssertEqual(record?["price"]?.fields?["stars"], 250)
        XCTAssertEqual(record?["price"]?.fields?["nanos"], 500)
        XCTAssertEqual(record?["expires"], 900)
        XCTAssertEqual(record?["start"], 110)
        XCTAssertEqual(record?["limit"], 20)
        XCTAssertEqual(record?["joined"], 5)
        XCTAssertEqual(record?["requested"], 2)

        let created = LoomAppDataInviteRecords.createSpec(LoomRecord(["title": "Team", "expireDate": 500, "usageLimit": 10, "requestNeeded": true, "stars": 150]))
        XCTAssertEqual(created.title, "Team")
        XCTAssertEqual(created.expireDate, 500)
        XCTAssertEqual(created.usageLimit, 10)
        XCTAssertTrue(created.requestNeeded)
        XCTAssertEqual(created.pricing?.amount.value, 150)

        let edited = LoomAppDataInviteRecords.editSpec(LoomRecord(["title": "", "expireDate": 0, "usageLimit": .null, "requestNeeded": false]))
        XCTAssertEqual(edited.title, "")
        XCTAssertEqual(edited.expireDate, 0)
        XCTAssertEqual(edited.usageLimit, nil)
        XCTAssertEqual(edited.requestNeeded, false)

        let user = SamplePeers.user(42, "Mira")
        let withAvatar = LoomAppDataInviteRecords.peerName(EnginePeer(user), id: 42, avatar: "avatar:42", fields: ["bot": false]).fields
        XCTAssertEqual(withAvatar?["id"], "42")
        XCTAssertEqual(withAvatar?["avatar"], "avatar:42")
        XCTAssertEqual(withAvatar?["bot"], false)
        XCTAssertEqual(withAvatar?["user"]?.fields?["firstName"], "Mira")
        let withoutAvatar = LoomAppDataInviteRecords.peerName(EnginePeer(user), id: 42, avatar: nil).fields
        XCTAssertEqual(withoutAvatar?["user"], true)
        XCTAssertEqual(withoutAvatar?["firstName"], "Mira")
        let channel = LoomAppDataInviteRecords.peerName(EnginePeer(ClientSampleChannels.diary), id: 10, avatar: "avatar:10").fields
        XCTAssertEqual(channel?["title"], "Cloud Diary")
    }

    func testInviteLinkStoreApplyingUpdateAndReplace() {
        let primary = ExportedInvitation.link(link: "https://t.me/+perm", title: nil, isPermanent: true, requestApproval: false, isRevoked: false, adminId: own, date: 100, startDate: nil, expireDate: nil, usageLimit: nil, count: 2, requestedCount: nil, pricing: nil)
        let extra = ExportedInvitation.link(link: "https://t.me/+extra", title: "Extra", isPermanent: false, requestApproval: false, isRevoked: false, adminId: own, date: 200, startDate: nil, expireDate: nil, usageLimit: 5, count: 1, requestedCount: nil, pricing: nil)
        let replacement = ExportedInvitation.link(link: "https://t.me/+perm2", title: nil, isPermanent: true, requestApproval: false, isRevoked: false, adminId: own, date: 300, startDate: nil, expireDate: nil, usageLimit: nil, count: 0, requestedCount: nil, pricing: nil)
        let initial = LoomAppDataInviteLinkStore.State(list: [primary, extra], next: nil, creators: nil, totalCount: 2, activeLoaded: true, revokedList: [], nextRevoked: nil, totalRevokedCount: 0, revokedLoaded: true)

        let updated = LoomAppDataInviteLinkStore.applyingUpdate(LoomAppDataInviteLinkStore.revoked(extra), to: initial)
        XCTAssertEqual(updated.list?.map(\.link), ["https://t.me/+perm"])
        XCTAssertEqual(updated.revokedList?.map(\.link), ["https://t.me/+extra"])
        XCTAssertEqual(updated.totalCount, 1)

        let replaced = LoomAppDataInviteLinkStore.applyingReplace(primary, with: replacement, to: updated)
        XCTAssertEqual(replaced.list?.map(\.link), ["https://t.me/+perm2"])
        XCTAssertEqual(replaced.revokedList?.map(\.link), ["https://t.me/+extra", "https://t.me/+perm"])
        XCTAssertEqual(replaced.totalCount, 1)
    }

    func testConfigValueHandlesNumbersAndBooleans() {
        XCTAssertEqual(ClientInviteLinks.configValue(true), .bool(true))
        XCTAssertEqual(ClientInviteLinks.configValue(false), .bool(false))
        XCTAssertEqual(ClientInviteLinks.configValue(2500), .int(2500))
        XCTAssertEqual(ClientInviteLinks.configValue(Int64(42)), .int(42))
        XCTAssertEqual(ClientInviteLinks.configValue(3000.0), .int(3000))
        XCTAssertEqual(ClientInviteLinks.configValue(1.5), .double(1.5))
        XCTAssertEqual(ClientInviteLinks.configValue(Double.nan), .null)
        XCTAssertEqual(ClientInviteLinks.configValue("ok"), .string("ok"))
        XCTAssertEqual(ClientInviteLinks.configValue(nil), .null)
    }

    func testPeopleRecordIncludesKind() throws {
        let run = try sample()
        let backend = try XCTUnwrap(run.backend)
        var values: Value = .null
        let _ = backend.people([own, club, diary]).start(next: { values = $0 })
        XCTAssertTrue(run.wait { values.asList?.count == 3 })
        let rows = values.asList?.compactMap(\.fields) ?? []
        XCTAssertEqual(rows.compactMap { $0["kind"]?.asString }, ["user", "group", "channel"])
    }

    func testEmptyLinkRevokeRoutesToEditingWhileNonEmptyFallsThrough() throws {
        let run = try sample()
        let backend = try XCTUnwrap(run.backend)
        let id = String(club.toInt64())
        XCTAssertNotNil(backend.editing.write(.revokeInviteLink(id: id, link: "")))
        XCTAssertNil(backend.editing.write(.revokeInviteLink(id: id, link: "https://t.me/+sample-extra")))
    }

    func testVisibilityOpensInviteLinks() throws {
        let run = try sample()
        let links = try openLinksFromVisibility(run, diary)
        XCTAssertEqual(links.value("data").fields?["isChannel"], true)
        XCTAssertEqual(activeLinks(links).count, 1)
    }

    func testCreateEditRevokeAndDeleteInviteLinksEndToEnd() throws {
        let run = try sample()
        let links = try openLinks(run, club, isChannel: false)
        XCTAssertEqual(activeLinks(links).count, 1)
        XCTAssertEqual(revokedLinks(links).count, 1)

        try run.tap("add_link")
        XCTAssertTrue(run.wait { run.modal?.value("chat") != .null })
        let creator = try XCTUnwrap(run.modal)
        creator.show(["name": "Launch Team"])
        creator.send("select", ["uses", 1])
        creator.send("toggle", ["approval"])
        try run.tap("modal-primary")
        XCTAssertTrue(run.wait { run.modal == nil && self.activeLinks(links).count == 2 })
        let created = try XCTUnwrap(activeLinks(links).first { $0["title"]?.asString == "Launch Team" })
        let createdURL = try XCTUnwrap(created["url"]?.asString)
        XCTAssertEqual(created["approval"], true)

        links.send("linkOpen", [.string(createdURL), "row"])
        XCTAssertTrue(run.wait { run.modal?.value("details").fields?["link"]?.asString == createdURL })
        let details = try XCTUnwrap(run.modal)
        details.send("linkAction", ["edit"])
        XCTAssertTrue(run.wait { run.modal !== details && run.modal?.value("isEditing") == true })
        let editor = try XCTUnwrap(run.modal)
        XCTAssertTrue(run.wait { run.shown("modal")?["title"]?.asString == run.labels.text("EditInvitation.EditTitle") })
        editor.show(["name": "Beta Group"])
        try run.tap("modal-primary")
        XCTAssertTrue(run.wait { run.modal == nil && self.activeLinks(links).contains { $0["url"]?.asString == createdURL && $0["title"]?.asString == "Beta Group" } })

        links.send("linkAction", [["url": .string(createdURL), "action": "revoke"]])
        _ = try run.dialog("ok")
        XCTAssertTrue(run.wait { self.revokedLinks(links).contains { $0["url"]?.asString == createdURL } })
        XCTAssertFalse(activeLinks(links).contains { $0["url"]?.asString == createdURL })

        links.send("linkAction", [["url": .string(createdURL), "action": "delete"]])
        XCTAssertTrue(run.wait { !self.revokedLinks(links).contains { $0["url"]?.asString == createdURL } })
        XCTAssertEqual(revokedLinks(links).count, 1)

        try run.tap("delete_all")
        _ = try run.dialog("ok")
        XCTAssertTrue(run.wait { self.revokedLinks(links).isEmpty })
    }
}
