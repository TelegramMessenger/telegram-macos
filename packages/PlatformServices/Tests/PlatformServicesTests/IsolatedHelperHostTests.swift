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

    func testAReplyGoesOutAsItsHeadAndThePayloadOfTheWork() {
        let wire = Wire(), replies = Wire(), payload = Wire()
        let host = IsolatedHelperHost(helper: .fixture, sendMessage: { wire.send($0.data) }, sendReply: { head, bytes in
            replies.send(Data(head) + bytes)
            payload.send(bytes)
        }, exit: wire.exit, messageWork: { [self] in answer($0, $1).map { IsolatedMessage($0) } })
        [Golden.start, Golden.request].forEach(host.receive)
        XCTAssertTrue(replies.wait { sent, _ in sent.count >= Golden.reply.count } == (Golden.reply, 0))
        XCTAssertTrue(payload.wait { sent, _ in sent.count >= Golden.payload.count } == (Golden.payload, 0))
        host.receive(Golden.secondRequest)
        let refused = Golden.ready + Golden.malformedInput
        XCTAssertTrue(wire.wait { sent, _ in sent.count >= refused.count } == (refused, 0))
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

    func testAWaitingRequestIsCancelledAtOnceAndTheNextRunsWhenAWorkerIsFree() {
        let wire = Wire(), helper = IsolatedHelper(name: "queue", operations: [.echo], maximumWaitingRequests: 2)
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let host = host(wire, helper) { request, _ in
            started.signal()
            if request.id == 1 { release.wait() }
            return .success(request.payload)
        }
        host.receive(Golden.start)
        for id in 1...3 as ClosedRange<UInt64> { host.receive(request(id, UInt8(id))) }
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        host.receive(IsolatedFrame(IsolatedFrame.Header(kind: .cancel, generation: 1, requestID: 2, operation: .echo)).encoded)
        var expected = Golden.ready + IsolatedFrame(IsolatedFrame.Header(kind: .failure, generation: 1, requestID: 2, operation: .echo,
                                                                         detail: IsolatedFailureCode.cancelled.rawValue)).encoded
        XCTAssertTrue(wire.wait { sent, _ in sent.count >= expected.count } == (expected, 0))
        XCTAssertEqual(started.wait(timeout: .now()), .timedOut)
        release.signal()
        let replies = [1, 3].map { IsolatedFrame(IsolatedFrame.Header(kind: .reply, generation: 1, requestID: UInt64($0), operation: .echo), payload: Data([UInt8($0)])).encoded }
        expected.append(contentsOf: replies.joined())
        let (sent, exits) = wire.wait { sent, _ in sent.count >= expected.count }
        XCTAssertEqual(exits, 0)
        XCTAssertEqual(sent.count, expected.count)
        XCTAssertTrue(replies.allSatisfy { sent.range(of: $0) != nil })
    }

    func testMoreRequestsThanMayWaitEndTheHelper() {
        let wire = Wire(), helper = IsolatedHelper(name: "queue", operations: [.echo], maximumWaitingRequests: 1), release = DispatchSemaphore(value: 0)
        let host = host(wire, helper) { request, _ in
            release.wait()
            return .success(request.payload)
        }
        host.receive(Golden.start)
        for id in 1...3 as ClosedRange<UInt64> { host.receive(request(id)) }
        XCTAssertEqual(wire.wait { $1 > 0 }.1, 1)
        release.signal()
        release.signal()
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

    func testProgressComesBeforeTheReplyAndStopsWithIt() {
        let helper = IsolatedHelper(name: "progress", operations: [IsolatedOperation(
            id: .echo, maximumRequestBytes: 8, maximumReplyBytes: 8, timeLimit: 60, requestAttachments: .none, replyAttachments: .none,
            reportsProgress: true, validateRequest: { _ in true }, validateReply: { _, _ in true })])
        let helpers = HeadlessLoop(helper: helper) { request, _ in
            for fraction in [-1, 0, 0.5, .nan, 2, 1] { request.control.report(fraction) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { request.control.report(0.75) }
            return .success(request.payload)
        }
        let done = expectation(description: "replies")
        done.expectedFulfillmentCount = 20
        let lock = NSLock()
        var fractions: [Double] = []
        for _ in 0 ..< 20 {
            helpers.service.submit(.echo, message: IsolatedMessage(Data([1])), timeout: 5, priority: .user,
                                   progress: { value in lock.withLock { fractions.append(value) } }) { result in
                XCTAssertEqual(try? result.get().data, Data([1]))
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 10)
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertTrue(lock.withLock { fractions }.allSatisfy { [0, 0.5, 1].contains($0) })
        XCTAssertEqual(helpers.launches, 1)
    }

    func testACancelReachesTheRunningWork() {
        let wire = Wire(), started = DispatchSemaphore(value: 0)
        let host = host(wire) { request, _ in
            let cancelled = DispatchSemaphore(value: 0)
            request.control.whenCancelled { cancelled.signal() }
            started.signal()
            XCTAssertEqual(cancelled.wait(timeout: .now() + 5), .success)
            XCTAssertTrue(request.control.isCancelled)
            return .success(request.payload)
        }
        host.receive(Golden.start)
        var expected = Golden.ready
        for (id, isEarly) in [(1, false), (2, true)] as [(UInt64, Bool)] {
            let request = IsolatedFrame(IsolatedFrame.Header(kind: .request, generation: 1, requestID: id, operation: .echo, detail: 2000), payload: Data([1])).encoded
            let cancel = IsolatedFrame(IsolatedFrame.Header(kind: .cancel, generation: 1, requestID: id, operation: .echo)).encoded
            host.receive(request)
            if !isEarly { started.wait() }
            host.receive(cancel)
            expected.append(IsolatedFrame(IsolatedFrame.Header(kind: .failure, generation: 1, requestID: id, operation: .echo, detail: IsolatedFailureCode.cancelled.rawValue)).encoded)
            XCTAssertTrue(wire.wait { sent, _ in sent.count >= expected.count } == (expected, 0))
        }
    }
}

private final class HeadlessLoop: IsolatedBackend {
    private let work: IsolatedHelperHost.Work
    private(set) var launches = 0
    private(set) lazy var service: IsolatedService = IsolatedTransport(helper: helper, backend: Weak(self))
    private let helper: IsolatedHelper

    init(helper: IsolatedHelper, work: @escaping IsolatedHelperHost.Work) {
        self.helper = helper
        self.work = work
    }

    func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        launches += 1
        return Link(IsolatedHelperHost(helper: helper, send: { events(.received($0)) }, exit: { events(.closed) }, work: work))
    }

    private final class Weak: IsolatedBackend {
        private weak var backend: IsolatedBackend?
        init(_ backend: IsolatedBackend) { self.backend = backend }
        func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
            guard let backend else { throw IsolatedServiceError.unavailable }
            return try backend.launch(helper, events: events)
        }
    }

    private final class Link: IsolatedConnection {
        private let host: IsolatedHelperHost
        init(_ host: IsolatedHelperHost) { self.host = host }
        func send(_ frame: Data) { host.receive(frame) }
        func terminate() {}
    }
}
