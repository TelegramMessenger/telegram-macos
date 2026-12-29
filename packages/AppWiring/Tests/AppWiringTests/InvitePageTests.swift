import AppWiring
import InputDataUI
@testable import InviteLinksUI
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import XCTest

final class InvitePageTests: WiringTestCase {
    private let me = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))

    private func link(_ date: Int32, start: Int32? = nil, permanent: Bool = false, revoked: Bool = false) -> ExportedInvitation {
        .link(link: "https://t.me/+\(date)", title: permanent ? nil : "Friends", isPermanent: permanent, requestApproval: false, isRevoked: revoked, adminId: me, date: date, startDate: start, expireDate: nil, usageLimit: nil, count: 3, requestedCount: nil, pricing: nil)
    }

    func testInvitationRecordsStayRaw() {
        let state = InviteLinkStore.State(active: PeerExportedInvitationsState(invitations: [link(9), .publicJoinRequest], isLoadingMore: false, hasLoadedOnce: true, canLoadMore: false, count: 1), revoked: PeerExportedInvitationsState(invitations: [3, 1, 2].map { link($0, revoked: true) }, isLoadingMore: false, hasLoadedOnce: true, canLoadMore: false, count: 3))
        XCTAssertEqual([state.totalCount, state.effectiveCount], [1, 1])
        XCTAssertEqual(state.invitation("https://t.me/+2"), link(2, revoked: true))
        XCTAssertEqual(InvitePage.record(.publicJoinRequest), .null)
        XCTAssertEqual(InvitePage.record(link(9)), ["url": "https://t.me/+9", "title": "Friends", "permanent": false, "revoked": false, "approval": false, "price": .null, "expires": .null, "date": 9, "start": .null, "limit": .null, "joined": 3, "requested": .null])
        XCTAssertEqual(InvitePage.record(link(9, start: 12)), ["url": "https://t.me/+9", "title": "Friends", "permanent": false, "revoked": false, "approval": false, "price": .null, "expires": .null, "date": 9, "start": 12, "limit": .null, "joined": 3, "requested": .null])
    }

    func testThePagesOfAGroupAnswerForItsLinks() throws {
        let context = try account(), group = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(5)), title: "Climbers", photo: [], participantCount: 3, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        AppHooks.install { nil }
        let permanent = link(8, permanent: true), id = Value.string("\(group.id.toInt64())")
        _ = context.account.postbox.transaction {
            $0.updatePeersInternal([group], update: { $1 })
            $0.updatePeerCachedData(peerIds: [group.id]) { _, _ in CachedGroupData().withUpdatedExportedInvitation(permanent) }
        }.start()
        let page = try XCTUnwrap(InvitePage(LoomScreenArguments(account: context))), call = LoomCall(trust: .app) { _, _ in }
        var answers: [String: Value] = [:]
        func watch(_ name: String, _ read: LoomAppDataRead, _ values: [Value]) throws -> () -> Void {
            page.observe(try XCTUnwrap(LoomReadRequest(read, values)), call: call) { answers[name] = $0 }
        }
        func field(_ name: String, _ key: String) -> Value? { if case let .record(record)? = answers[name] { record[key] } else { nil } }
        let stops = [try watch("link", .inviteLink, [id]), try watch("links", .inviteLinks, [id, ""]), try watch("details", .inviteLinkDetails, [id, "https://t.me/+8"]),
                     try watch("missing", .inviteLinkDetails, [id, "https://t.me/+404"]), try watch("requests", .joinRequests, [id, "bo"])]
        waitUntil("Every question is answered") { answers.count == 5 && field("links", "ready") == true && answers["link"] == "https://t.me/+8" && field("requests", "hasChat") == true }
        XCTAssertEqual(["isAdmin", "isChannel", "revoked", "creators", "username", "moreActive", "moreRevoked"].map { field("links", $0) }, [false, false, [], [], .null, false, false])
        XCTAssertEqual(["invite", "joined"].map { field("details", $0) }, [InvitePage.record(permanent), []])
        XCTAssertEqual(answers["missing"], .null)
        XCTAssertEqual(["query", "broadcast", "requests"].map { field("requests", $0) }, ["bo", false, []])
        stops.forEach { $0() }
    }

    func testTheCalendarOfAChatAsksItsOwnPage() throws {
        let context = try account(), owner = Value.string("\(context.peerId.toInt64())")
        AppHooks.install { nil }
        let user = TelegramUser(id: context.peerId, accessHash: nil, firstName: "Ada", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        _ = context.account.postbox.transaction { $0.updatePeersInternal([user], update: { $1 }) }.start()
        let page = try XCTUnwrap(LoomScreens.modal("calendar.modal", context: context, state: ["peerId": owner])).screen
        var calendar: LoomRecord = [:]
        page.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 380, height: 380))
        let read = try XCTUnwrap(LoomReadRequest(.chatCalendar, [owner, 1_700_000_000])), call = LoomCall(origin: try XCTUnwrap(page.loomView), trust: .app) { _, _ in }
        XCTAssertEqual(read.operation.route, .native)
        let stop = context.loomAppData.startScoped(read, for: call) { if case let .record(value) = $0.value { calendar = value } }
        waitUntil("The days of the chat can be chosen") { calendar["canSelect"] == true }
        stop()
        XCTAssertEqual(calendar["previews"], [:])
    }

    func testTheJoinPagesAnswerTheJoinThemselves() throws {
        let context = try account()
        AppHooks.install { nil }
        XCTAssertEqual(LoomAppDataWrite.joinInvite.hostKey, "invites")
        for id in ["invite.joinPreview", "invite.requestJoin"] {
            XCTAssertNotNil(try XCTUnwrap(LoomScreens.modal(id, context: context)).screen.hostObject("invites") as InvitePage?)
        }
    }
}
