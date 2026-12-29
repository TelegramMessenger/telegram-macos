@testable import AccountTestSupport
import FeatureNavigation
import InputDataUI; import LoomCore; import LoomUI
import LoomTelegramAPI
import TelegramContext
import SwiftSignalKit; @testable import TelegramCore
import TelegramEngineBackend
import XCTest
@testable import FeatureScreensUI

final class CommunityAdminTests: OfflinePageTestCase {
    func testSavingACommunityAdminChangesOnlyWhatWasSwitched() throws {
        let server = ChannelAdminsPageTests.Server(), member = testUser(2, accessHash: .personal(1))
        let community = TelegramCommunity(id: testChannel(7).id, accessHash: .personal(1), title: "c", photo: [], creationDate: 0, participationStatus: .member, flags: [.isCreator], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
        try open(server) { $0.updatePeersInternal([community, member]) { $1 } }
        func admin(_ rights: Int32) -> Data { words(885242707, 1, 2, 0, 1, 0, 1, 1605510357, rights) }
        let ban: Int32 = 16, info: Int32 = 1, linked: Int32 = 1 << 19
        let cases: [(name: String, now: Data?, wasAdmin: Bool, chosen: Value, saved: Int32?)] = [
            ("somebody took a right away, I switch another", admin(info), true, ["changeInfo": .null, "manageLinkedPeers": true, "banUsers": .null, "addAdmins": .null], info | linked),
            ("somebody gave a right, I switch one off", admin(info | ban | linked), true, ["changeInfo": false, "manageLinkedPeers": .null, "banUsers": .null, "addAdmins": .null], ban | linked),
            ("a new admin gets every switch", nil, false, ["changeInfo": true, "manageLinkedPeers": false, "banUsers": true, "addAdmins": false], info | ban),
            ("the administrator was dismissed", words(466961494, 0, 2, 0, 1), true, ["changeInfo": .null, "manageLinkedPeers": true, "banUsers": .null, "addAdmins": .null], nil),
            ("the administrator left", nil, true, ["changeInfo": .null, "manageLinkedPeers": true, "banUsers": .null, "addAdmins": .null], nil),
        ]
        let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .single(.init(hiddenPeerIds: [], isPrivate: false) { _ in true })))
        let ids = [community.id, member.id].map { String($0.toInt64()) }
        let page = try XCTUnwrap(CommunityHost(LoomScreenArguments(account: context, state: ["communityId": .string(ids[0])])))
        for item in cases {
            _ = server.answer.swap(item.now)
            let answered = expectation(description: item.name)
            let request = try XCTUnwrap(LoomWriteRequest(.setCommunityAdmin, [.string(ids[0]), .string(ids[1]), item.chosen, .bool(item.wasAdmin)]))
            XCTAssertTrue(page.write(request, LoomCall(token: .init { XCTAssertEqual((try? $0.get()) != nil, item.saved != nil); answered.fulfill() }) { _, _ in XCTFail() }, backend))
            wait(for: [answered], timeout: 15)
            XCTAssertEqual(server.saved.swap([]).map { $0.prefix(4) }, item.saved.map { [words($0 | 4096)] } ?? [], item.name)
        }
    }
}

final class CommunityLinkTests: OfflinePageTestCase {
    func testCommunityChatsInheritMuteUnlessExplicitlyUnmuted() throws {
        let community = testChannel(7), inherited = testUser(2), audible = testUser(3)
        try open { transaction in
            var global = GlobalNotificationSettings.defaultSettings
            global.remote.privateChats.enabled = false
            transaction.updatePreferencesEntry(key: PreferencesKeys.globalNotifications) { _ in EnginePreferencesEntry(global) }
            transaction.updatePeersInternal([community, inherited, audible]) { $1 }
            transaction.updatePeerCachedData(peerIds: [community.id]) { _, _ in CachedCommunityData().withUpdatedLinkedPeers([inherited, audible].map { .init(peerId: $0.id, visible: true) }) }
            transaction.updateCurrentPeerNotificationSettings([audible.id: TelegramPeerNotificationSettings.defaultSettings])
        }
        CommunityLoomScreens.register()
        defer { AppActions.unregister(.featureCommunityViewSnapshot) }
        defer { AppActions.unregister(.featureShowCommunityView) }
        let snapshots = try XCTUnwrap(AppActions.perform(.featureCommunityViewSnapshot, context, (community.id, false)))
        XCTAssertEqual(try OfflineAccount.first(snapshots |> filter { $0.previews.count == 2 }).previews.mapValues(\.isMuted), [inherited.id: true, audible.id: false])
    }

    func testAHiddenCommunityOrChatStaysClosed() throws {
        try open { $0.updatePreferencesEntry(key: PreferencesKeys.communitiesState) { _ in EnginePreferencesEntry(CommunitiesState(communityIds: [testChannel(1).id])) } }
        let community = testChannel(1).id, chat = testChannel(2).id, ids = [community, chat].map { String($0.toInt64()) }, both = ids.map(Value.string)
        let others = [LoomWriteRequest(.linkCommunity, both + [true]), LoomWriteRequest(.setCommunityAdmin, both + [.null, true])], all = LoomWriteRequest(.reviewAllCommunityRequests, [both[0], true]), review = LoomWriteRequest(.reviewCommunityRequest, both + [true])
        for (hidden, requests, answer) in [(community, others + [review, all], "hidden"), (chat, others + [review], "hidden"), (testChannel(3).id, [review, all], "generic")] {
            let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .single(.init(hiddenPeerIds: [hidden], isPrivate: false) { $0 != hidden })))
            let page = try XCTUnwrap(CommunityHost(LoomScreenArguments(account: context, state: ["communityId": .string(ids[0])])))
            for request in requests {
                let replied = expectation(description: "answered")
                XCTAssertTrue(page.write(try XCTUnwrap(request), LoomCall(token: .init { if case let .failure(error) = $0 { XCTAssertEqual(error.value, .string(answer)); replied.fulfill() } }) { _, _ in }, backend))
                wait(for: [replied], timeout: 15)
            }
        }
        let closed = LoomTelegramReadVisibility(hiddenPeerIds: [community], isPrivate: false) { $0 != community }
        for read in [LoomReadRequest(.communities, []), LoomReadRequest(.admins, [.string(ids[0]), 50]), LoomReadRequest(.communityRequests, [.string(ids[0]), 0])] {
            for start in [closed, LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in true }] {
                let visibility = Promise(start), cleared = expectation(description: "cleared"), shown = expectation(description: "shown")
                (cleared.assertForOverFulfill, shown.assertForOverFulfill) = (false, false)
                let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: visibility.get()))
                let page = try XCTUnwrap(CommunityHost(LoomScreenArguments(account: context, state: ["communityId": .string(ids[0])])))
                var isHidden = !start.isVisible(community)
                let stop = try XCTUnwrap(page.observe(try XCTUnwrap(read), LoomCall(token: .init { _ in }) { _, _ in }, backend) {
                    if $0.value == .null || $0.value == ["ids": [], "details": [:]] { XCTAssertTrue(isHidden); cleared.fulfill(); shown.fulfill() } else { XCTAssertTrue(start.isVisible(community)); shown.fulfill() }
                })
                wait(for: [shown], timeout: 15)
                isHidden = true
                visibility.set(.single(closed))
                wait(for: [cleared], timeout: 15)
                stop()
            }
        }
    }
}
