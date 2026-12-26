import AccountTestSupport
import InputDataUI
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore
import TelegramEngineBackend
import XCTest
@testable import FeatureScreensUI

final class GiveawayPageTests: XCTestCase {
    private final class Server: OfflineServer {
        struct Launch { let request: NetworkEngineRequest; var isCancelled = false }
        let launches = Atomic<[Launch]>(value: [])

        override func add(_ request: NetworkEngineRequest) -> Disposable {
            guard request.payload.range(of: Data("A bicycle".utf8)) != nil else { return EmptyDisposable }
            let index = launches.modify { $0 + [Launch(request: request)] }.count - 1
            return ActionDisposable { [launches] in _ = launches.modify { var all = $0; all[index].isCancelled = true; return all } }
        }

        func refuse(_ index: Int) {
            let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)
            launches.with { $0[index] }.request.completed(.failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: 400, errorDescription: "BOOSTS_EMPTY"), info: info)))
        }
    }

    private static let earlierLogger = Logger.shared
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUp() {
        super.setUp()
        _ = Self.earlierLogger
    }

    override func tearDown() {
        Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    private func wait(line: UInt = #line, until isDone: () -> Bool) throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try XCTUnwrap(isDone() ? true : nil, "nothing happened", line: line)
    }

    func testAClosedGiveawayStopsItsLaunchAndIsReleased() throws {
        let server = Server(), channel = testChannel(7, accessHash: .genericPublic(1)), context = FeatureTestAccountContext()
        context.offline = try OfflineAccount.open(at: root.path, server: server) { $0.updatePeersInternal([channel]) { $1 } }.account
        let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .never()))
        let prepaid = PrepaidGiveaway(id: 5, prize: .stars(stars: 500, boosts: 3), quantity: 10, date: 1)
        var page = GiveawayPage(LoomScreenArguments(account: context, native: ["peerId": channel.id, "prepaid": prepaid]))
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
        server.refuse(0)
        try wait { events == [["done", "failed"]] }

        XCTAssertEqual(page?.perform(purchase, call, backend), true)
        try wait { server.launches.with { $0.count } == 2 }
        page = nil
        XCTAssertNotNil(close)
        close()
        XCTAssertNil(released)
        try wait { server.launches.with { $0[1].isCancelled } }
        server.refuse(1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(events, [["done", "failed"]])
    }
}
