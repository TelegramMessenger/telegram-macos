import IsolatedServiceFixtures
import XCTest
@testable import PlatformServices

final class IsolatedSessionTests: XCTestCase {
    private typealias Golden = IsolatedGoldenFrames

    private struct Harness {
        var session = IsolatedSession(limits: IsolatedLimits())
        var now: TimeInterval = 100
        var results: [UInt64: [Result<Data, IsolatedServiceError>]] = [:]
        var sent: [Data] = []
        var launched: [UInt64] = []

        mutating func collect() {
            for effect in session.takeEffects() {
                switch effect {
                case let .launch(generation): launched.append(generation)
                case let .send(frame, _): sent.append(frame.data)
                case let .complete(id, result): results[id, default: []].append(result.map(\.data))
                case .terminate, .lost, .progress, .message: break
                }
            }
        }

        mutating func submit() -> UInt64 {
            defer { collect() }
            return session.submit(.echo, message: IsolatedMessage(Golden.payload), timeout: .infinity, now: now)
        }

        mutating func cancel(_ id: UInt64) { session.cancel(id, now: now); collect() }

        mutating func receive(_ bytes: Data) {
            session.receive(IsolatedMessage(bytes), generation: 1, now: now)
            while let candidate = session.nextCandidate(generation: 1, now: now) {
                session.settle(candidate, isValid: candidate.operation.accepts(reply: candidate.reply, to: candidate.request), now: now)
            }
            collect()
        }

        func error(_ id: UInt64) -> IsolatedServiceError? {
            guard results[id]?.count == 1, case let .failure(error)? = results[id]?.first else { return nil }
            return error
        }

        func succeeded(_ id: UInt64) -> Bool {
            guard results[id]?.count == 1, case .success? = results[id]?.first else { return false }
            return true
        }

        var isReleased: Bool { session.usage == (0, 0) }
    }

    func testAnExchangeMatchesTheGoldenBytes() {
        var harness = Harness()
        XCTAssertEqual(harness.submit(), 1)
        XCTAssertEqual(harness.sent, [Golden.start])
        harness.receive(Golden.ready)
        harness.receive(Golden.reply)
        XCTAssertTrue(harness.succeeded(1))
        _ = harness.submit()
        harness.receive(Golden.malformedInput)
        XCTAssertEqual(harness.error(2), .rejected(.malformedInput))
        _ = harness.submit()
        harness.cancel(3)
        harness.receive(Golden.cancelled)
        XCTAssertEqual(harness.error(3), .cancelled)
        XCTAssertEqual(harness.sent, [Golden.start, Golden.request, Golden.secondRequest, Golden.thirdRequest, Golden.cancel])
        XCTAssertTrue(harness.isReleased)
        XCTAssertEqual(harness.launched, [1])
        XCTAssertEqual(harness.session.nextWake, harness.now + IsolatedLimits().idleTime)
    }
}
