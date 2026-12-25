import XCTest
@testable import AssistantRules

final class AssistantDeliverySimulationTests: XCTestCase {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    private final class Server {
        var turns: [QueueTurn] = []
        var texts: [String] = []

        func take(_ record: QueueRecord, state: String) {
            guard let token = record.delivery?.token, !turns.contains(where: { $0.clientTurn == token }) else { return }
            turns.append(QueueTurn(id: "turn-\(turns.count + 1)", clientTurn: token, state: state))
            texts.append(record.text)
        }
    }

    func testEveryMessageArrivesOnceAndInOrderOverABadConnection() {
        for seed in 0..<400 {
            var random = Generator(state: UInt64(seed))
            let store = QueueStore()
            let server = Server()
            var outbox = AssistantOutbox(history: store)
            var written: [String] = []
            var sends = 0

            func drain(reliable: Bool) {
                switch outbox.step(compacting: false, answering: false, checksTurns: true, parent: { nil }) {
                case .wait, .change:
                    return
                case let .offer(record, after):
                    guard outbox.offer(record, after: after) else { return }
                    server.take(record, state: "queued")
                case let .check(head):
                    guard reliable || Bool.random(using: &random) else { return }
                    switch outbox.recover(head, listed: server.turns) {
                    case let .adopt(turn):
                        XCTAssertTrue(outbox.claim(turn.clientTurn ?? ""))
                        finish(head.token, reliable: reliable)
                    case .delivered:
                        outbox.finish(head.token)
                    case .deliver:
                        deliver(reliable: reliable)
                    case .restart, .queued, .offer:
                        break
                    }
                case .deliver:
                    deliver(reliable: reliable)
                }
            }

            func deliver(reliable: Bool) {
                guard let record = outbox.begin(online: true, compacting: false, pending: 0).first, let token = record.delivery?.token else { return }
                guard reliable || Bool.random(using: &random) else {
                    XCTAssertEqual(outbox.fail(token, canReconnect: true), .retry)
                    return
                }
                sends += 1
                server.take(record, state: "running")
                finish(token, reliable: reliable)
            }

            func finish(_ token: String, reliable: Bool) {
                if reliable || Bool.random(using: &random) {
                    outbox.finish(token)
                } else {
                    XCTAssertEqual(outbox.fail(token, canReconnect: true), .retry)
                }
            }

            for _ in 0..<60 {
                switch Int.random(in: 0..<6, using: &random) {
                case 0, 1:
                    let text = "message \(written.count + 1)"
                    written.append(text)
                    _ = outbox.enqueue([(text, nil)], typed: nil, plan: false) { text, delivery, _ in store.append(text, delivery) }
                case 2:
                    outbox = AssistantOutbox(history: store)
                default:
                    drain(reliable: false)
                }
            }
            for _ in 0..<(written.count * 2) { drain(reliable: true) }
            XCTAssertNil(outbox.first, "seed \(seed)")
            XCTAssertEqual(server.texts.count, sends, "seed \(seed): sent twice")
            XCTAssertEqual(server.texts, written, "seed \(seed): lost or out of order")
        }
    }
}
