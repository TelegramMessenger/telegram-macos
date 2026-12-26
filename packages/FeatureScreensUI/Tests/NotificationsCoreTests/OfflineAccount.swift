import AccountTestSupport
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

struct OfflineAccount {
    static let ownId = AccountFixture.ownId

    let account: Account
    let manager: AccountManager<TelegramAccountManagerTypes>

    static func open(at root: String, server: UpdatesServer, in test: XCTestCase, _ fill: @escaping (Transaction) -> Void) throws -> OfflineAccount {
        _ = AccountFixture.environment
        let fixture = AccountFixture(at: root)
        let ready = test.expectation(description: "Open the account")
        var opened: Account?
        let signal = fixture.open(version: "NotificationsCoreTests", server: server, state: .init(pts: 1, qts: 0, date: 1, seq: 1), fill: fill)
        let disposable = (signal |> take(1) |> deliverOnMainQueue).start(next: { account in
            opened = account
            ready.fulfill()
        })
        test.wait(for: [ready], timeout: 30)
        disposable.dispose()
        return OfflineAccount(account: try XCTUnwrap(opened), manager: fixture.manager)
    }
}

final class UpdatesServer: SilentServer {
    private enum Wire {
        static let getDifference = int(432207715), differenceEmpty = int(1567990072), updateShortMessage = int(826001400), updateShort = int(2027216577), updateDeleteMessages = int(-1576161051), vector = int(481674261), silent: Int32 = 1 << 13

        static func int(_ value: Int32) -> Data { Data((0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        static func string(_ text: String) -> Data {
            let bytes = [UInt8(text.utf8.count)] + Array(text.utf8)
            return Data(bytes + [UInt8](repeating: 0, count: (4 - bytes.count % 4) % 4))
        }
    }

    private let sinks = Atomic<[NetworkEngineUpdateSink]>(value: []), lastPts = Atomic<Int32>(value: 1)

    override func addUpdateSink(_ sink: NetworkEngineUpdateSink) { _ = sinks.modify { $0 + [sink] } }

    override func add(_ request: NetworkEngineRequest) -> Disposable {
        guard request.payload.prefix(4) == Wire.getDifference else { return EmptyDisposable }
        Queue.concurrentDefaultQueue().async {
            let result = request.parse(Wire.differenceEmpty + Wire.int(1) + Wire.int(1))!
            request.completed(.success(NetworkEngineResponse(result: result, info: NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0))))
        }
        return EmptyDisposable
    }

    func send(_ text: String, from user: PeerId, id: Int32, silent: Bool = false) {
        let pts = lastPts.modify { $0 + 1 }, now = Int32(Date().timeIntervalSince1970), author = user.id._internalGetInt64Value()
        let head = [silent ? Wire.silent : 0, id, Int32(truncatingIfNeeded: author), Int32(truncatingIfNeeded: author >> 32)].map(Wire.int).reduce(Wire.updateShortMessage, +)
        receive([pts, 1, now].map(Wire.int).reduce(head + Wire.string(text), +))
    }

    func delete(_ ids: [Int32]) {
        let count = Int32(ids.count), pts = lastPts.modify { $0 + count }, head = Wire.updateShort + Wire.updateDeleteMessages + Wire.vector
        receive(([count] + ids + [pts, count, Int32(Date().timeIntervalSince1970)]).map(Wire.int).reduce(head, +))
    }

    private func receive(_ data: Data) {
        let update = Serialization().parseMessage(data)!
        sinks.with { $0 }.forEach { $0.networkSessionDidReceive(message: update) }
    }
}
