import AccountTestSupport
import XCTest
import LoomCore
import LoomTelegramAPI
import InputDataUI
import NetworkPrimitives
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
@testable import FeatureScreensUI

final class BoostReassignPageTests: OfflinePageTestCase {
    private final class BoostServer: OfflineServer {
        let boostsResponse: Data, applied = Atomic<Int>(value: 0)
        init(_ boostsResponse: Data) { self.boostsResponse = boostsResponse }
        override func add(_ request: NetworkEngineRequest) -> Disposable {
            let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)
            if request.payload.range(of: words(199719754)) != nil {
                request.completed(.success(.init(result: request.parse(boostsResponse)!, info: info)))
            } else if request.payload.range(of: words(1803396934)) != nil {
                _ = applied.modify { $0 + 1 }
                request.completed(.success(.init(result: request.parse(words(-1696454430, 481674261, 0, 481674261, 0, 481674261, 0))!, info: info)))
            }
            return EmptyDisposable
        }
    }

    func testMyBoostsFiltersHiddenChatsAndApplyGatesCooldown() throws {
        let now = Int32(Date().timeIntervalSince1970)
        func boost(_ slot: Int32, channelId: Int64, cooldown: Int32?) -> Data {
            let peer = words(-1566230754, Int32(truncatingIfNeeded: channelId), Int32(truncatingIfNeeded: channelId >> 32))
            return words(-1001897636, 1 | (cooldown == nil ? 0 : 2), slot) + peer + words(now - 60, now + 86400) + (cooldown.map { words($0) } ?? Data())
        }
        let visible = testChannel(10, accessHash: .genericPublic(1), title: "Visible"), hidden = testChannel(20, accessHash: .genericPublic(1), title: "Hidden"), target = testChannel(30, accessHash: .genericPublic(1), title: "Target")
        let payload = words(-1696454430, 481674261, 3) + boost(1, channelId: 10, cooldown: nil) + boost(2, channelId: 10, cooldown: now + 3600) + boost(3, channelId: 20, cooldown: nil) + words(481674261, 0, 481674261, 0)
        let server = BoostServer(payload)
        try open(server, peers: [visible, hidden, target])
        XCTAssertNil(BoostReassignPage(LoomScreenArguments(account: nil)))
        let page = try XCTUnwrap(BoostReassignPage(LoomScreenArguments(account: context)))
        let backend = backend(hidden: [hidden.id])
        var latest: LoomAppDataUpdate?
        let stop = try XCTUnwrap(page.observe(try XCTUnwrap(LoomReadRequest(.myBoosts, [])), LoomCall { _, _ in }, backend) { latest = $0 })
        try wait { latest?.value != nil }
        guard case let .record(fields)? = latest?.value, case let .list(slots)? = fields["slots"] else { return XCTFail("missing slots") }
        XCTAssertEqual(fields["ready"], true)
        XCTAssertEqual(slots.compactMap { if case let .record(r) = $0 { r["slot"]?.asInt } else { nil } }, [1, 2])
        XCTAssertEqual((latest?.native as? [EngineRawPeer])?.map(\.id), [visible.id, visible.id])
        stop()
        let targetKey = Value.string(String(target.id.toInt64()))
        for (chosen, ok, count) in [([Value.int(2)], false, 0), ([3], false, 0), ([1], true, 1)] {
            var answer: Value?
            XCTAssertTrue(page.write(try XCTUnwrap(LoomWriteRequest(.applyBoosts, [targetKey, .list(chosen)])), LoomCall(token: .init { answer = try? $0.get() }) { _, _ in }, backend))
            try wait { answer != nil }
            XCTAssertEqual(answer, .bool(ok))
            XCTAssertEqual(server.applied.with { $0 }, count)
        }
    }
}
