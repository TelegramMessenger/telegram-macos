import AccountTestSupport
import InputDataUI
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore
import XCTest
@testable import FeatureScreensUI

private func words(_ values: Int32...) -> Data { Data(values.flatMap { value in (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }) }
private func title(_ text: String) -> Data { Data([3]) + Data(text.utf8) }

final class ChannelAdminsPageTests: OfflinePageTestCase {
    private final class JoinServer: OfflineServer {
        let sent = Atomic<[(flags: Int32, request: Data)]>(value: [])

        override func add(_ request: NetworkEngineRequest) -> Disposable {
            if let found = request.payload.range(of: words(248260120)) {
                let flags = request.payload[found.upperBound...].prefix(4).reversed().reduce(Int32(0)) { $0 << 8 | Int32($1) }
                _ = sent.modify { $0 + [(flags, request.payload[found.upperBound...])] }
            }
            return EmptyDisposable
        }
    }

    private final class Server: OfflineServer {
        let answer = Atomic<Data?>(value: nil), saved = Atomic<[Data]>(value: [])

        override func add(_ request: NetworkEngineRequest) -> Disposable {
            let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)
            if request.payload.range(of: words(-1701270168)) != nil, let rights = request.payload.range(of: words(1605510357)) {
                _ = saved.modify { $0 + [request.payload[rights.upperBound...]] }
                request.completed(.success(.init(result: request.parse(words(-484987010))!, info: info)))
            } else if request.payload.range(of: words(-1599378234)) != nil {
                let participant = answer.with { $0 }.flatMap { request.parse(words(-541588713) + $0 + words(481674261, 0, 481674261, 0)) }
                request.completed(participant.map { .success(.init(result: $0, info: info)) } ?? .failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "USER_NOT_PARTICIPANT"), info: info)))
            }
            return EmptyDisposable
        }
    }

    func testSavingAnAdminChangesOnlyWhatWasSwitched() throws {
        let server = Server(), chat = testChannel(7, accessHash: .genericPublic(1), broadcast: false), member = testUser(2, accessHash: .personal(1))
        try open(server) { $0.updatePeersInternal([chat, member]) { $1 } }
        let info = ChannelParticipantAdminInfo(rights: .init(rights: [.canChangeInfo, .canDeleteMessages, .canBanUsers]), promotedBy: context.peerId, canBeEditedByAccountPeer: true)
        let seen = ChannelParticipant.member(id: member.id, invitedAt: 1, adminInfo: info, banInfo: nil, rank: "old", subscriptionUntilDate: nil), all: [Value] = ["changeInfo", "deleteMessages", "banUsers"]
        func admin(_ rights: Int32) -> Data { words(885242707, 5, 2, 0, 1, 0, 1, 1605510357, rights) + title("now") }
        let dismissed = words(466961494, 0, 2, 0, 1)
        let cases: [(name: String, now: Data?, chosen: [Value], title: Value, saved: [Data])] = [
            ("somebody took two rights away, I add one", admin(4097), all + ["pinMessages"], "old", [words(4096 | 1 | 128) + title("now")]),
            ("somebody took two rights away, I change the title", admin(4097), all, "new", [words(4096 | 1) + title("new")]),
            ("somebody gave a right, I take one away", admin(4096 | 25 | 2048), Array(all.dropLast()), "old", [words(4096 | 9 | 2048) + title("now")]),
            ("somebody dismissed the admin, I add a right", dismissed, all + ["pinMessages"], "old", [words(4096 | 128)]),
            ("somebody dismissed the admin, I take a right away", dismissed, Array(all.dropLast()), "old", [words(0)]),
            ("the admin left", nil, all + ["pinMessages"], "old", []),
        ]
        for item in cases {
            _ = server.answer.swap(item.now)
            let page = try XCTUnwrap(ChannelAdminPage(LoomScreenArguments(account: context, native: ["peerId": chat.id, "adminId": member.id, "initialParticipant": seen])))
            let answered = expectation(description: item.name), ids = [chat.id, member.id].map { Value.string(String($0.toInt64())) }
            page.perform(try XCTUnwrap(LoomActionRequest(.channelAdminUpdate, ids + ["saved", .list(item.chosen), item.title, false])), call: LoomCall { event, values in
                XCTAssertEqual([.string(event)] + values, ["saved", item.now == nil ? "notMember" : ""], item.name)
                answered.fulfill()
            })
            wait(for: [answered], timeout: 15)
            XCTAssertEqual(server.saved.swap([]), item.saved, item.name)
        }
    }

    func testTurningJoinRequestsOffTakesThemFromTheBot() throws {
        let server = JoinServer(), chat = testChannel(7, accessHash: .genericPublic(1), broadcast: false), bot = testUser(2, accessHash: .personal(1))
        try open(server) { $0.updatePeersInternal([chat, bot]) { $1 } }
        let page = try XCTUnwrap(ChannelAdminPage(LoomScreenArguments(account: context, native: ["peerId": chat.id, "adminId": bot.id])))
        for on in [true, false] {
            page.perform(try XCTUnwrap(LoomActionRequest(.channelAdminJoinRequests, [.string(String(chat.id.toInt64())), .string(String(bot.id.toInt64())), "", .bool(on)])), call: LoomCall { _, _ in })
            try wait { !server.sent.with { $0 }.isEmpty }
            let sent = server.sent.swap([])[0]
            XCTAssertEqual(sent.flags, 1, "the bot field is sent")
            XCTAssertEqual(sent.request.range(of: words(-1182234929)) != nil, !on, "the empty bot is sent only to take the requests away")
        }
    }

    func testRemovingASecondAdminKeepsTheFirstRemovalRunning() throws {
        let page = try XCTUnwrap(ChannelAdminsPage(LoomScreenArguments(account: context, native: ["peerId": testPeerId(Namespaces.Peer.CloudUser, 1)])))
        var cancelled: [Int64] = []
        for admin: Int64 in [2, 3] { page.removals.set(ActionDisposable { cancelled.append(admin) }, forKey: testPeerId(Namespaces.Peer.CloudUser, admin)) }
        XCTAssertEqual(cancelled, [])
    }
}
