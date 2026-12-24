@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientMembersTests: SampleProfileTests {
    private let club = ClientSampleChannels.club.id, group = SamplePeers.id(7, Namespaces.Peer.CloudGroup)

    private func members(_ page: Screen) -> [String] { page.value("members").asList?.compactMap { $0.fields?["id"]?.asString } ?? [] }

    private func member(_ page: Screen, _ id: PeerId) -> [String: Value]? {
        page.value("members").asList?.lazy.compactMap(\.fields).first { $0["id"]?.asString == String(id.toInt64()) }?.reduce(into: [:]) { $0[$1.key] = $1.value }
    }

    private func flyer(_ number: Int) -> PeerId { ClientSampleChannels.flyers[number - 1].id }

    private func loaded(_ run: SampleProfile, _ id: PeerId, _ count: Int) throws -> Screen {
        let page = try run.open(id)
        XCTAssertTrue(run.wait { members(page).count == count }, "\(members(page).count)")
        return page
    }

    private func menu(_ run: SampleProfile, _ page: Screen, _ id: PeerId) -> [String] {
        page.send("menu", [.string(String(id.toInt64()))])
        _ = run.wait(0.1) { false }
        return run.window.value("menu").asList?.compactMap { $0.fields?["title"]?.asString } ?? []
    }

    private func perform(_ run: SampleProfile, _ page: Screen, _ action: String, _ id: PeerId, _ answer: String = "ok") throws -> [String: String] {
        let index = try XCTUnwrap(menu(run, page, id).firstIndex(of: run.labels.text(action)))
        _ = run.window.emitted?("menuPick", [.int(index)])
        return try run.dialog(answer)
    }

    func testMembersPagePastSixtyFourAndAreListedOnce() throws {
        let run = try sample(), page = try loaded(run, club, 64)
        XCTAssertFalse(run.wait(0.6) { members(page).count != 64 })
        for count in [128, 151] {
            page.root.scrollOffset.y = page.root.maxScrollOffset
            XCTAssertTrue(run.wait { members(page).count == count }, "\(members(page).count)")
        }
        XCTAssertEqual(Set(members(page)).count, 151)
        XCTAssertEqual([page.value("management").fields?["more"], page.value("management").fields?["loading"]], [false, false])
        XCTAssertEqual(page.value("tabs").asList?.first, "members")
    }

    func testTheInviteLinkIsThePrivateOneOrElseThePublicOne() throws {
        let run = try sample(), diary = ClientSampleChannels.diary.id
        XCTAssertEqual(try loaded(run, diary, 64).value("management").fields?["link"], "https://t.me/+sample-cloud-diary")
        let _ = run.account.postbox.transaction { transaction in transaction.updatePeerCachedData(peerIds: [diary]) { ($1 as? CachedChannelData)?.withUpdatedExportedInvitation(nil) ?? $1 } }.start()
        let page = try loaded(run, diary, 64)
        XCTAssertTrue(run.wait { page.value("management").fields?["link"] == "https://t.me/cloud_diary_sample" })
    }

    func testTheInviteLinkIsHiddenFromThoseWhoMayNotShareIt() throws {
        let run = try sample(), quiet = SamplePeers.channel(77, nil)
        let _ = run.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([quiet]) { $1 }
            transaction.updatePeerCachedData(peerIds: [quiet.id]) { _, _ in CachedChannelData().withUpdatedAbout("Quiet").withUpdatedExportedInvitation(ClientSampleChannels.invitation("quiet")) }
        }.start()
        let page = try run.open(quiet.id)
        XCTAssertTrue(run.wait { page.value("person").fields?["about"] == "Quiet" && page.value("management") != .null })
        XCTAssertEqual(page.value("management").fields?["link"], "")
    }

    func testAnAdminPromotesDemotesAndRemovesAfterConfirming() throws {
        let run = try sample(), page = try loaded(run, club, 64), promote = "Channel.Member.Promote", demote = "Channel.Admin.Dismiss", remove = "PeerInfo.Group.Menu.Delete"
        XCTAssertEqual(menu(run, page, flyer(1)), [])
        XCTAssertEqual(menu(run, page, flyer(2)), [])
        XCTAssertEqual(menu(run, page, SamplePeers.id(1)), [])
        XCTAssertEqual(menu(run, page, flyer(9)), [run.labels.text(promote), run.labels.text(remove)])
        _ = try perform(run, page, promote, flyer(9), "cancel")
        XCTAssertFalse(run.wait(0.6) { member(page, flyer(9))?["role"] != "member" })
        let asked = try perform(run, page, promote, flyer(9))
        XCTAssertTrue(asked["text"]?.contains("Kite Flyer 9") == true && asked["text"]?.contains(run.labels.text("Channel.EditAdmin.Permission.BanUsers")) == true, "\(asked)")
        XCTAssertFalse(asked["text"]?.contains(run.labels.text("Channel.EditAdmin.Permission.AddNewAdmins")) == true)
        XCTAssertTrue(run.wait { member(page, flyer(9))?["role"] == "admin" && member(page, flyer(9))?["busy"] == false })
        _ = try perform(run, page, demote, flyer(9))
        XCTAssertTrue(run.wait { member(page, flyer(9))?["role"] == "member" && member(page, flyer(9))?["busy"] == false })
        let last = try perform(run, page, remove, flyer(9))
        XCTAssertEqual(last["text"], run.labels.text("VoiceChat.RemovePeer.Confirm", "Kite Flyer 9"))
        XCTAssertTrue(run.wait { member(page, flyer(9)) == nil && page.value("person").fields?["status"]?.asString?.hasPrefix("150") == true })
    }

    private func choose(_ run: SampleProfile, _ page: Screen, _ id: PeerId, of count: Int = 5, search: String? = nil) throws {
        page.send("open", ["add"])
        let picker = try XCTUnwrap(run.modal)
        func items() -> [[String: Value]] { picker.value("list").fields?["items"]?.asList?.compactMap { $0.fields?.reduce(into: [:]) { $0[$1.key] = $1.value } } ?? [] }
        XCTAssertTrue(run.wait { items().count == count })
        XCTAssertEqual(run.shown("modal")?["button"], "")
        if let search { picker.send("searchChanged", [.string(search)]) }
        XCTAssertTrue(run.wait { items().contains { $0["peerId"]?.asString == String(id.toInt64()) && $0["enabled"] == true } })
        picker.send("open", [.string(String(id.toInt64()))])
        XCTAssertTrue(run.wait { run.modal == nil })
    }

    func testAddingAsksFirstAndTellsWhoCannotBeAdded() throws {
        let run = try sample(), page = try loaded(run, club, 64), mira = SamplePeers.id(2), oskar = SamplePeers.id(6), copy = Screen.copy
        var copied: [String] = []
        Screen.copy = { text in
            copied.append(text)
            return true
        }
        defer { Screen.copy = copy }
        try choose(run, page, mira)
        XCTAssertEqual(try run.dialog("cancel")["text"], run.labels.text("PeerInfo.Confirm.AddMember", "Mira Lindqvist"))
        XCTAssertFalse(run.wait(0.6) { member(page, mira) != nil })
        try choose(run, page, mira)
        _ = try run.dialog()
        XCTAssertTrue(run.wait { members(page).first == String(mira.toInt64()) })
        try choose(run, page, oskar)
        _ = try run.dialog()
        let refused = try run.dialog()
        XCTAssertEqual([refused["title"], refused["ok"]], [run.labels.text("InviteFailed.Title"), run.labels.text("VoiceChat.Invite.CopyInviteLink")])
        XCTAssertEqual(copied, ["https://t.me/+sample-kite-club"])
        XCTAssertTrue(refused["text"]?.contains("Oskar Holm") == true)
        XCTAssertNil(member(page, oskar))
        XCTAssertEqual(page.value("management").fields?["adding"], false)
        page.send("open", ["add"])
        XCTAssertTrue(run.wait { run.modal?.value("list").fields?["items"]?.asList?.filter { $0.fields?["enabled"] == false }.count == 1 })
    }

    func testAMemberOfABasicGroupAddsOnePersonAndHasNoOtherActions() throws {
        let run = try sample(), page = try loaded(run, group, 6)
        XCTAssertEqual((2 ... 6).flatMap { menu(run, page, SamplePeers.id($0)) }, [])
        XCTAssertEqual(page.value("management").fields?["link"], "")
        try choose(run, page, flyer(12), search: "Kite Flyer 12")
        XCTAssertEqual(try run.dialog()["text"], run.labels.text("PeerInfo.Confirm.AddMember", "Kite Flyer 12"))
        XCTAssertTrue(run.wait { members(page).count == 7 })
        XCTAssertEqual(menu(run, page, flyer(12)), [run.labels.text("PeerInfo.Group.Menu.Delete")])
        _ = try perform(run, page, "PeerInfo.Group.Menu.Delete", flyer(12))
        XCTAssertTrue(run.wait { members(page).count == 6 })
    }

    func testARequestOutlivesItsPageAndAnOldAnswerChangesNothing() throws {
        final class SlowPeers: ClientPeers {
            var answers: [(person: PeerId, subscriber: Subscriber<Void, ClientFailure>)] = [], ended: [PeerId] = []

            func search(_ text: String) -> Signal<[Peer], NoError> { .never() }

            func members(_ id: PeerId, _ updated: @escaping (ClientMemberPage) -> Void) -> (watching: Disposable, more: () -> Void) {
                updated(ClientMemberPage(members: (2 ... 4).map { ClientMember(GroupParticipant.member(id: SamplePeers.id($0), invitedBy: id, invitedAt: 0, rank: nil)) }, isLoading: false))
                return (EmptyDisposable, {})
            }

            func add(_ person: PeerId, to peer: Peer) -> Signal<Void, ClientFailure> { .never() }

            func change(_ action: ClientMemberAction, _ person: PeerId, in peer: Peer, rights: TelegramChatAdminRightsFlags) -> Signal<Void, ClientFailure> {
                Signal { subscriber in
                    self.answers.append((person, subscriber))
                    return ActionDisposable { self.ended.append(person) }
                }
            }
        }
        let run = try sample(), slow = SlowPeers()
        var changes = 0, failures: [ClientFailure] = []
        var list: ClientMembers? = ClientMembers(run.account.postbox, account: run.account.peerId, peers: slow, labels: run.labels, avatars: run.avatars, changed: { changes += 1 }, failed: { failures.append($0) })
        let view = (run.account.postbox.peerView(id: club) |> deliverOnMainQueue).start(next: { list?.update($0) })
        XCTAssertTrue(run.wait { list?.rows.count == 3 })
        list?.change(.demote, SamplePeers.id(2))
        XCTAssertEqual(slow.answers.count, 0)
        for _ in 0 ..< 2 { list?.change(.remove, SamplePeers.id(2)) }
        list?.change(.remove, SamplePeers.id(3))
        XCTAssertEqual(slow.answers.map(\.person), [SamplePeers.id(2), SamplePeers.id(3)])
        XCTAssertEqual(list?.rows.map { $0.fields?["busy"] }, [true, true, false])
        slow.answers[1].subscriber.putError(.text("UnknownError"))
        XCTAssertTrue(run.wait { failures == [.text("UnknownError")] })
        XCTAssertEqual(list?.rows.map { $0.fields?["busy"] }, [true, false, false])
        view.dispose()
        list = nil
        let before = changes
        XCTAssertEqual(slow.ended, [SamplePeers.id(3)])
        slow.answers[0].subscriber.putCompletion()
        XCTAssertFalse(run.wait(0.2) { changes != before || failures.count != 1 })
    }
}
