import AccountTestSupport
import InputDataUI
import LoomApp
import LoomTelegramAPI
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore
import TelegramEngineBackend
import XCTest
@testable import FeatureScreensUI

final class GiveawayPageTests: OfflinePageTestCase {
    private final class Server: OfflineServer {
        let launches = Atomic<[NetworkEngineRequest]>(value: [])

        override func add(_ request: NetworkEngineRequest) -> Disposable {
            guard request.payload.range(of: Data("A bicycle".utf8)) != nil else { return EmptyDisposable }
            _ = launches.modify { $0 + [request] }
            return EmptyDisposable
        }

        func answer(_ index: Int, paid: Bool) {
            let request = launches.with { $0[index] }, info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)
            if paid { return request.completed(.success(.init(result: request.parse(Data([0x7E, 0xAF, 0x17, 0xE3]))!, info: info))) }
            request.completed(.failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: 400, errorDescription: "BOOSTS_EMPTY"), info: info)))
        }
    }

    func testAClosedGiveawayIsReleasedAndItsLaunchIsNotSentAgainBeforeItsAnswer() throws {
        let server = Server(), channel = testChannel(7, accessHash: .genericPublic(1))
        try open(server, peers: [channel])
        let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .never()))
        let prepaid = PrepaidGiveaway(id: 5, prize: .stars(stars: 500, boosts: 3), quantity: 10, date: 1)
        let arguments = LoomScreenArguments(account: context, native: ["peerId": channel.id, "prepaid": prepaid])
        var page = GiveawayPage(arguments)
        weak var released = page
        var setup: LoomRecord = [:], events: [[Value]] = []
        let read = try XCTUnwrap(LoomReadRequest(.giveawaySetup, [])), call = LoomCall { events.append([.string($0)] + $1) }
        let close = try XCTUnwrap(page?.observe(read, call, backend) { if case let .record(fields) = $0.value { setup = fields } })
        try wait { setup["ready"] == true }
        guard case let .record(shown)? = setup["prepaid"] else { return XCTFail("no prepaid giveaway") }
        XCTAssertEqual(shown["stars"], 500)

        let draft: Value = ["quantity": 10, "date": 1_900_000_000, "prize": "A bicycle"]
        let purchase = try XCTUnwrap(LoomActionRequest(.giveawayPurchase, ["done", draft]))
        for _ in 0 ..< 2 { XCTAssertEqual(page?.perform(purchase, call, backend), true) }
        try wait { server.launches.with { $0.count } == 1 }
        server.answer(0, paid: false)
        try wait { events == [["done", "failed"]] }

        XCTAssertEqual(page?.perform(purchase, call, backend), true)
        try wait { server.launches.with { $0.count } == 2 }
        page = nil
        close()
        XCTAssertNil(released)
        let same = try XCTUnwrap(GiveawayPage(arguments)), other = try XCTUnwrap(GiveawayPage(arguments))
        let later = try XCTUnwrap(LoomActionRequest(.giveawayPurchase, ["same", ["quantity": 10, "date": 1_900_000_060, "prize": "A bicycle"]]))
        let changed = try XCTUnwrap(LoomActionRequest(.giveawayPurchase, ["other", ["quantity": 10, "date": 1_900_000_000, "prize": "A bicycle", "countries": ["DE"]]]))
        XCTAssertTrue(same.perform(later, call, backend) && other.perform(changed, call, backend))
        server.answer(1, paid: false)
        try wait { events.last == ["same", "failed"] }
        XCTAssertTrue(same.perform(purchase, call, backend))
        try wait { server.launches.with { $0.count } == 3 }
        server.answer(2, paid: true)
        try wait { events.last == ["done", "paid"] }
        XCTAssertEqual(events, [["done", "failed"], ["same", "pending"], ["other", "pending"], ["same", "failed"], ["done", "paid"]])
    }
}
