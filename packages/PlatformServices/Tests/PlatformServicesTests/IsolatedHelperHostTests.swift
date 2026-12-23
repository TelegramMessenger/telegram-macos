import IsolatedServiceFixtures
import XCTest
@testable import PlatformServices

final class IsolatedHelperHostTests: XCTestCase {
    private typealias Golden = IsolatedGoldenFrames

    private final class Wire {
        private let condition = NSCondition()
        private var sent = Data()
        private var exits = 0

        func send(_ bytes: Data) { change { sent.append(bytes) } }
        func exit() { change { exits += 1 } }

        private func change(_ body: () -> Void) {
            condition.lock()
            body()
            condition.broadcast()
            condition.unlock()
        }

        func wait(_ isDone: (Data, Int) -> Bool) -> (Data, Int) {
            let limit = Date(timeIntervalSinceNow: 5)
            condition.lock()
            defer { condition.unlock() }
            while !isDone(sent, exits), condition.wait(until: limit) {}
            return (sent, exits)
        }
    }

    private func host(_ wire: Wire, _ helper: IsolatedHelper = .fixture,
                      work: @escaping IsolatedHelperHost.Work) -> IsolatedHelperHost {
        IsolatedHelperHost(helper: helper, send: wire.send, exit: wire.exit, work: work)
    }

    private func answer(_ request: IsolatedHelperRequest, _ isCancelled: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        if request.id == 2 { return .failure(.malformedInput) }
        while request.id == 3, !isCancelled() { Thread.sleep(forTimeInterval: 0.001) }
        return .success(request.payload)
    }

    func testTheHostAnswersTheGoldenRequestsWithTheGoldenReplies() {
        let wire = Wire(), host = host(wire, work: answer)
        var expected = Data()
        for (frames, reply) in [([Golden.start], Golden.ready), ([Golden.request], Golden.reply), ([Golden.secondRequest], Golden.malformedInput),
                                ([Golden.thirdRequest, Golden.cancel], Golden.cancelled)] {
            frames.forEach(host.receive)
            expected.append(reply)
            XCTAssertTrue(wire.wait { sent, _ in sent.count >= expected.count } == (expected, 0))
        }
    }

    func testAMalformedStreamEndsTheHelper() {
        for bytes in [Golden.request, Golden.unknownVersion, Golden.excessLength] {
            let wire = Wire()
            host(wire, work: answer).receive(bytes)
            XCTAssertTrue(wire.wait { $1 > 0 } == (Data(), 1))
        }
    }

    func testTheWatchdogEndsAHelperThatOutlivesItsTimeLimit() {
        let wire = Wire(), release = DispatchSemaphore(value: 0)
        let operation = IsolatedOperation(id: .echo, maximumRequestBytes: 8, maximumReplyBytes: 8, timeLimit: 0.01,
                                          validateRequest: { _ in true }, validateReply: { _, _ in true })
        let host = host(wire, IsolatedHelper(name: "slow", operations: [operation])) { request, _ in
            release.wait()
            return .success(request.payload)
        }
        host.receive(Golden.start)
        host.receive(IsolatedFrame(IsolatedFrame.Header(kind: .request, generation: 1, requestID: 1, operation: .echo, detail: 10), payload: Data([1])).encoded)
        XCTAssertTrue(wire.wait { $1 > 0 } == (Golden.ready, 1))
        release.signal()
    }

    func testTheWatchdogStillWatchesALaterRequestAfterAnEarlierOneFinished() {
        let wire = Wire(), release = DispatchSemaphore(value: 0)
        let operation = IsolatedOperation(id: .echo, maximumRequestBytes: 8, maximumReplyBytes: 8, timeLimit: 0.3,
                                          validateRequest: { _ in true }, validateReply: { _, _ in true })
        let host = host(wire, IsolatedHelper(name: "slow", operations: [operation])) { request, _ in
            if request.id == 2 { release.wait() }
            return .success(request.payload)
        }
        func send(_ id: UInt64) {
            host.receive(IsolatedFrame(IsolatedFrame.Header(kind: .request, generation: 1, requestID: id, operation: .echo, detail: 300), payload: Data([1])).encoded)
        }
        host.receive(Golden.start)
        send(1)
        let answered = wire.wait { bytes, _ in bytes.count > Golden.ready.count }
        XCTAssertEqual(answered.1, 0)
        Thread.sleep(forTimeInterval: 0.2)
        let sent = ProcessInfo.processInfo.systemUptime
        send(2)
        XCTAssertTrue(wire.wait { $1 > 0 } == (answered.0, 1))
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - sent, 0.3 + IsolatedHelperHost.watchdogMargin)
        release.signal()
    }

    private func request(_ id: UInt64, _ value: UInt8 = 1) -> Data {
        IsolatedFrame(IsolatedFrame.Header(kind: .request, generation: 1, requestID: id, operation: .echo, detail: 2000), payload: Data([value])).encoded
    }

    func testAConcurrentHelperRunsRequestsTogetherAndCancelsOneAlone() {
        let wire = Wire(), helper = IsolatedHelper(name: "wide", operations: [.echo], maximumConcurrentRequests: 2)
        let started = DispatchSemaphore(value: 0), cancelled = DispatchSemaphore(value: 0)
        let host = host(wire, helper) { request, isCancelled in
            started.signal()
            if request.id == 2 { cancelled.wait() }
            while request.id == 1, !isCancelled() { Thread.sleep(forTimeInterval: 0.001) }
            if request.id == 1 { cancelled.signal() }
            return .success(request.payload)
        }
        host.receive(Golden.start)
        host.receive(request(1))
        host.receive(request(2, 7))
        for _ in 0..<2 { XCTAssertEqual(started.wait(timeout: .now() + 5), .success) }
        host.receive(IsolatedFrame(IsolatedFrame.Header(kind: .cancel, generation: 1, requestID: 1, operation: .echo)).encoded)
        let refusal = IsolatedFrame(IsolatedFrame.Header(kind: .failure, generation: 1, requestID: 1, operation: .echo, detail: IsolatedFailureCode.cancelled.rawValue)).encoded
        let reply = IsolatedFrame(IsolatedFrame.Header(kind: .reply, generation: 1, requestID: 2, operation: .echo), payload: Data([7])).encoded
        let (sent, exits) = wire.wait { sent, _ in sent.count >= Golden.ready.count + refusal.count + reply.count }
        XCTAssertTrue(sent == Golden.ready + refusal + reply || sent == Golden.ready + reply + refusal)
        XCTAssertEqual(exits, 0)
    }

    func testAHelperRefusesMoreRequestsThanItDeclares() throws {
        for (count, frames) in [(1, [request(1), request(2)]), (2, [request(1), request(2), request(3)]), (2, [request(2), request(1)]), (2, [request(1), request(1)])] {
            var session = IsolatedHelperSession(helper: IsolatedHelper(name: "wide", operations: [.echo], maximumConcurrentRequests: count))
            _ = try session.receive(Golden.start)
            _ = session.ready()
            for frame in frames.dropLast() { _ = try session.receive(frame) }
            XCTAssertThrowsError(try session.receive(XCTUnwrap(frames.last))) { XCTAssertEqual($0 as? IsolatedFrameError, .unexpectedFrame) }
        }
        XCTAssertEqual([-1, 0, 17].map { IsolatedHelper(name: "clamped", operations: [], maximumConcurrentRequests: $0).maximumConcurrentRequests }, [1, 1, 16])
    }
}
