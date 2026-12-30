import AccountTestSupport
import InputDataUI
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore
import TelegramEngineBackend
import XCTest
@testable import FeatureScreensUI

private func title(_ text: String) -> Data { Data([3]) + Data(text.utf8) }

final class ChannelAdminsPageTests: OfflinePageTestCase {
    final class RequestServer: OfflineServer {
        let sent = Atomic<[(flags: Int32, request: Data)]>(value: [])
        let method: Int32
        init(_ method: Int32) { self.method = method }

        override func add(_ request: NetworkEngineRequest) -> Disposable {
            if let found = request.payload.range(of: words(method)) {
                let flags = request.payload[found.upperBound...].prefix(4).reversed().reduce(Int32(0)) { $0 << 8 | Int32($1) }
                _ = sent.modify { $0 + [(flags, request.payload[found.upperBound...])] }
            }
            return EmptyDisposable
        }
    }

    final class Server: OfflineServer {
        let answer = Atomic<Data?>(value: nil), saved = Atomic<[Data]>(value: []), refusal = Atomic<String?>(value: "PASSWORD_MISSING")

        override func add(_ request: NetworkEngineRequest) -> Disposable {
            let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)
            if request.payload.range(of: words(-1701270168)) != nil, let rights = request.payload.range(of: words(1605510357)) {
                _ = saved.modify { $0 + [request.payload[rights.upperBound...]] }
                request.completed(.success(.init(result: request.parse(words(-484987010))!, info: info)))
            } else if request.payload.range(of: words(-1599378234)) != nil {
                let participant = answer.with { $0 }.flatMap { request.parse(words(-541588713) + $0 + words(481674261, 0, 481674261, 0)) }
                request.completed(participant.map { .success(.init(result: $0, info: info)) } ?? .failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "USER_NOT_PARTICIPANT"), info: info)))
            } else if [-146556841, -907854508].contains(where: { request.payload.range(of: words($0)) != nil }) {
                request.completed(refusal.with { $0 }.map { .failure(.init(error: MTRpcError(errorCode: 400, errorDescription: $0), info: info)) } ?? .success(.init(result: request.parse(words(-484987010))!, info: info)))
            }
            return EmptyDisposable
        }
    }

    func testSavingAnAdminChangesOnlyWhatWasSwitched() throws {
        let server = Server(), chat = testChannel(7, accessHash: .genericPublic(1), broadcast: false), member = testUser(2, accessHash: .personal(1))
        try open(server, peers: [chat, member])
        let appData = backend()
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
            XCTAssertTrue(page.write(try XCTUnwrap(LoomWriteRequest(.channelAdminUpdate, ids + [.list(item.chosen), item.title, false])), LoomCall(token: .init { result in
                XCTAssertEqual(try? result.get(), item.now == nil ? nil : Value.null, item.name)
                if case let .failure(error) = result { XCTAssertEqual(error.value, "notMember", item.name) }
                answered.fulfill()
            }) { _, _ in }, appData))
            wait(for: [answered], timeout: 15)
            XCTAssertEqual(server.saved.swap([]), item.saved, item.name)
        }
    }

    func testTurningJoinRequestsOffTakesThemFromTheBot() throws {
        let server = RequestServer(248260120), chat = testChannel(7, accessHash: .genericPublic(1), broadcast: false), bot = testUser(2, accessHash: .personal(1))
        try open(server, peers: [chat, bot])
        let appData = backend()
        let page = try XCTUnwrap(ChannelAdminPage(LoomScreenArguments(account: context, native: ["peerId": chat.id, "adminId": bot.id])))
        for on in [true, false] {
            XCTAssertTrue(page.write(try XCTUnwrap(LoomWriteRequest(.channelAdminJoinRequests, [.string(String(chat.id.toInt64())), .string(String(bot.id.toInt64())), .bool(on)])), LoomCall { _, _ in }, appData))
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

    func testChannelAdminAndBotAdminPagesAnswerAdminInfoTransferAndCheckTransfer() throws {
        let server = Server(), chat = testChannel(7, accessHash: .genericPublic(1), title: "HQ", broadcast: false, flags: [.isCreator]), bot = testUser(2, accessHash: .personal(1), first: "Guard", botFlags: [.isGuardBot])
        try open(server, peers: [chat, bot])
        let appData = backend(), ids = [chat.id, bot.id].map { Value.string(String($0.toInt64())) }
        let adminPage = try XCTUnwrap(ChannelAdminPage(LoomScreenArguments(account: context, native: ["peerId": chat.id, "adminId": bot.id])))
        let botPage = try XCTUnwrap(BotAdminPage(LoomScreenArguments(account: context)))
        for page in [adminPage as any LoomPageBackend, botPage] {
            var latest: LoomAppDataUpdate?
            let stop = try XCTUnwrap(page.observe(try XCTUnwrap(LoomReadRequest(.channelAdminInfo, ids)), LoomCall { _, _ in }, appData) { latest = $0 })
            try wait { latest?.value != nil }
            guard case let .record(fields)? = latest?.value, case let .record(adminFields)? = fields["admin"] else { return XCTFail("missing info") }
            XCTAssertEqual([fields["ready"], fields["kind"], fields["creator"], fields["title"]], [true, "supergroup", true, "HQ"])
            XCTAssertEqual([adminFields["id"], adminFields["bot"], adminFields["guardBot"]], [ids[1], true, true])
            XCTAssertEqual((latest?.native as? [EngineRawPeer])?.map(\.id), [bot.id])
            stop()
        }
        var hiddenValue: Value?
        let stopHidden = try XCTUnwrap(adminPage.observe(try XCTUnwrap(LoomReadRequest(.channelAdminInfo, ids)), LoomCall { _, _ in }, backend(hidden: [chat.id])) { hiddenValue = $0.value })
        try wait { hiddenValue != nil }
        XCTAssertEqual(hiddenValue, .null)
        stopHidden()
        let check = LoomWriteRequest(.checkOwnershipTransfer, [ids[1]]), add = LoomWriteRequest(.channelAdminAddMember, ids)
        let refusals: [(server: String?, request: LoomWriteRequest?, code: Value?)] = [
            ("PASSWORD_MISSING", check, "twoStepAuthMissing"), ("USER_KICKED", add, "kicked"), ("USER_CHANNELS_TOO_MUCH", add, "tooMuchJoined"), (nil, check, nil),
        ]
        for (refusal, request, code) in refusals {
            _ = server.refusal.swap(refusal)
            var result: Result<Value, LoomCallError>?
            XCTAssertTrue(adminPage.write(try XCTUnwrap(request), LoomCall(token: .init { result = $0 }) { _, _ in }, appData))
            try wait { result != nil }
            if case let .failure(error)? = result { XCTAssertEqual(error.value, code) } else { XCTAssertNil(code) }
        }
        var promptTitle = "", wrongPassword = false
        let transferBackend = backend {
            $0.requestPassword = { title, _, _, check in
                promptTitle = title
                _ = check("").start(error: { if case .wrong = $0 { wrongPassword = true } })
            }
        }
        XCTAssertTrue(adminPage.perform(try XCTUnwrap(LoomActionRequest(.channelAdminTransfer, ids + ["done", "Transfer", "Confirm", ["generic": "Failed"]])), LoomCall { _, _ in }, transferBackend))
        try wait { wrongPassword }
        XCTAssertEqual(promptTitle, "Transfer")
    }
}
