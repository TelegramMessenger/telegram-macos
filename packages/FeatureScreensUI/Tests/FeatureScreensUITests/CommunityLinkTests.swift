import AccountTestSupport
import InputDataUI; import LoomCore; import LoomUI
import LoomTelegramAPI; import NetworkPrimitives
import Postbox; import SwiftSignalKit; @testable import TelegramCore
import TelegramEngineBackend
import XCTest
@testable import FeatureScreensUI

private func words(_ values: Int32...) -> Data { Data(values.flatMap { value in (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }) }

final class CommunityAdminTests: OfflinePageTestCase {
    private final class Server: OfflineServer {
        let admins = Atomic<Data?>(value: nil), saved = Atomic<[Data]>(value: [])

        override func add(_ request: NetworkEngineRequest) -> Disposable {
            let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)
            if request.payload.range(of: words(-1701270168)) != nil, let rights = request.payload.range(of: words(1605510357)) {
                _ = saved.modify { $0 + [request.payload[rights.upperBound...].prefix(4)] }
                request.completed(.success(.init(result: request.parse(words(-484987010))!, info: info)))
            } else if request.payload.range(of: words(2010044880)) != nil {
                let list = admins.with { $0 }.map { words(481674261, 1) + $0 } ?? words(481674261, 0)
                request.completed(.success(.init(result: request.parse(words(-1699676497, 1) + list + words(481674261, 0, 481674261, 1, -742634630, 2, 0))!, info: info)))
            }
            return EmptyDisposable
        }
    }

    func testSavingACommunityAdminChangesOnlyWhatWasSwitched() throws {
        let server = Server(), member = testUser(2, accessHash: .personal(1))
        let community = TelegramCommunity(id: testChannel(7).id, accessHash: .personal(1), title: "c", photo: [], creationDate: 0, participationStatus: .member, flags: [.isCreator], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
        try open(server) { $0.updatePeersInternal([community, member]) { $1 } }
        func admin(_ rights: Int32) -> Data { words(885242707, 1, 2, 0, 1, 0, 1, 1605510357, rights) }
        let ban: Int32 = 16, info: Int32 = 1, linked: Int32 = 1 << 19
        let cases: [(name: String, now: Data?, chosen: Value, saved: Int32)] = [
            ("somebody took a right away, I switch another", admin(info), ["changeInfo": .null, "manageLinkedPeers": true, "banUsers": .null, "addAdmins": .null], info | linked),
            ("somebody gave a right, I switch one off", admin(info | ban | linked), ["changeInfo": false, "manageLinkedPeers": .null, "banUsers": .null, "addAdmins": .null], ban | linked),
            ("a new admin gets every switch", nil, ["changeInfo": true, "manageLinkedPeers": false, "banUsers": true, "addAdmins": false], info | ban),
        ]
        let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .single(.init(hiddenPeerIds: [], isPrivate: false) { _ in true })))
        let ids = [community.id, member.id].map { String($0.toInt64()) }
        let page = try XCTUnwrap(CommunityHost(LoomScreenArguments(account: context, state: ["communityId": .string(ids[0])])))
        for item in cases {
            _ = server.admins.swap(item.now)
            let answered = expectation(description: item.name)
            let request = try XCTUnwrap(LoomWriteRequest(.setCommunityAdmin, [.string(ids[0]), .string(ids[1]), item.chosen]))
            XCTAssertTrue(page.write(request, LoomCall(token: .init { _ in answered.fulfill() }) { _, _ in answered.fulfill() }, backend))
            wait(for: [answered], timeout: 15)
            XCTAssertEqual(server.saved.swap([]).map(Array.init), [Array(words(item.saved | 4096))], item.name)
        }
    }
}

final class CommunityLinkTests: XCTestCase {
    func testAHiddenCommunityOrChatStaysClosed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), context = FeatureTestAccountContext()
        context.offline = try OfflineAccount.open(at: root.path) { $0.updatePreferencesEntry(key: PreferencesKeys.communitiesState) { _ in PreferencesEntry(CommunitiesState(communityIds: [testChannel(1).id])) } }.account
        let community = testChannel(1).id, chat = testChannel(2).id, ids = [community, chat].map { String($0.toInt64()) }
        for hidden in [community, chat] {
            let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .single(.init(hiddenPeerIds: [hidden], isPrivate: false) { $0 != hidden })))
            let page = try XCTUnwrap(CommunityHost(LoomScreenArguments(account: context, state: ["communityId": .string(ids[0])])))
            for request in [LoomWriteRequest(.linkCommunity, [.string(ids[0]), .string(ids[1]), true]), LoomWriteRequest(.setCommunityAdmin, [.string(ids[0]), .string(ids[1]), .null])] {
                let replied = expectation(description: "answered")
                XCTAssertTrue(page.write(try XCTUnwrap(request), LoomCall(token: .init { if case let .failure(error) = $0 { XCTAssertEqual(error.value, "hidden"); replied.fulfill() } }) { _, _ in }, backend))
                wait(for: [replied], timeout: 15)
            }
        }
        let closed = LoomTelegramReadVisibility(hiddenPeerIds: [community], isPrivate: false) { $0 != community }
        for read in [LoomReadRequest(.communities, []), LoomReadRequest(.admins, [.string(ids[0]), 50]), LoomReadRequest(.communityRequests, [.string(ids[0])])] {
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
