import IsolatedServiceFixtures
import XCTest
@testable import PlatformServices

final class IsolatedSessionTests: XCTestCase {
    private typealias Golden = IsolatedGoldenFrames

    private struct Harness {
        var session: IsolatedSession
        var now: TimeInterval = 100
        var results: [UInt64: [Result<Data, IsolatedServiceError>]] = [:]
        var sent: [Data] = []
        var launched: [UInt64] = []
        var terminated: [UInt64] = []
        var lost: [UInt64] = []
        var progress: [Double] = []
        var messages: [Data] = []

        init(concurrency: Int = 1, waiting: Int = 0, messages: IsolatedMessageLimits? = nil, _ change: (inout IsolatedLimits) -> Void = { _ in }) {
            var limits = IsolatedLimits()
            change(&limits)
            session = IsolatedSession(limits: limits, concurrency: concurrency, waiting: waiting, messages: messages)
        }

        mutating func collect() {
            for effect in session.takeEffects() {
                switch effect {
                case let .launch(generation): launched.append(generation)
                case let .send(frame, _): sent.append(frame.data)
                case let .terminate(generation): terminated.append(generation)
                case let .complete(id, result): results[id, default: []].append(result.map(\.data))
                case let .lost(lease): lost.append(lease)
                case let .progress(_, fraction): progress.append(fraction)
                case let .message(message): messages.append(message.data)
                }
            }
        }

        mutating func submit(_ payload: Data = Golden.payload, timeout: TimeInterval = .infinity, priority: IsolatedRequestPriority = .user, as operation: IsolatedOperation = .echo) -> UInt64 {
            defer { collect() }
            return session.submit(operation, message: IsolatedMessage(payload), timeout: timeout, priority: priority, now: now)
        }

        mutating func cancel(_ id: UInt64, onlyWaiting: Bool = false) { session.cancel(id, onlyWaiting: onlyWaiting, now: now); collect() }
        mutating func disconnect(_ generation: UInt64, culprits: Set<UInt64> = []) { session.disconnect(generation: generation, culprits: culprits, now: now); collect() }
        mutating func advance(_ interval: TimeInterval) { now += interval; session.tick(now: now); collect() }

        mutating func receive(_ bytes: Data, _ generation: UInt64 = 1) {
            session.receive(IsolatedMessage(bytes), generation: generation, now: now)
            while let candidate = session.nextCandidate(generation: generation, now: now) {
                session.settle(candidate, isValid: candidate.operation.accepts(reply: candidate.reply, to: candidate.request), now: now)
            }
            collect()
        }

        mutating func ready() {
            receive(IsolatedFrame(IsolatedFrame.Header(kind: .ready, generation: session.generation)).encoded, session.generation)
        }

        mutating func reply(_ id: UInt64, _ payload: Data = Golden.payload, generation: UInt64? = nil) {
            let generation = generation ?? session.generation
            receive(IsolatedFrame(IsolatedFrame.Header(kind: .reply, generation: generation, requestID: id, operation: .echo), payload: payload).encoded, generation)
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
        var requests: [IsolatedFrame] {
            sent.compactMap { bytes in
                var decoder = IsolatedFrameDecoder()
                decoder.append(bytes)
                guard let frame = try? decoder.next(admit: { _ in }), frame.header.kind == .request else { return nil }
                return frame
            }
        }
        var requestIDs: [UInt64] { requests.map(\.header.requestID) }
        var sentPayloads: [UInt8] { requests.map { $0.payload[0] } }
    }

    private func started() -> Harness {
        var harness = Harness()
        _ = harness.submit()
        harness.ready()
        return harness
    }

    func testALeaseKeepsAnIdleHelperAndEndsWithIt() {
        var harness = Harness()
        let lease = harness.session.lease(now: harness.now)
        XCTAssertNil(harness.session.nextWake)
        _ = harness.submit()
        harness.ready()
        harness.reply(1)
        harness.advance(10_000)
        XCTAssertEqual(harness.terminated, [])
        XCTAssertNil(harness.session.nextWake)
        let other = harness.session.lease(now: harness.now)
        harness.session.release(other, now: harness.now)
        XCTAssertNil(harness.session.nextWake)
        harness.disconnect(1)
        XCTAssertEqual(harness.lost, [lease])
        harness.disconnect(1)
        XCTAssertEqual(harness.lost, [lease])
        _ = harness.submit()
        harness.advance(1)
        harness.ready()
        XCTAssertEqual(harness.launched, [1, 2])
        let next = harness.session.lease(now: harness.now)
        harness.reply(2)
        harness.advance(10_000)
        XCTAssertEqual(harness.terminated, [1])
        harness.session.release(next, now: harness.now)
        harness.advance(91)
        XCTAssertEqual(harness.terminated, [1, 2])
        XCTAssertEqual(harness.lost, [lease])
        let last = harness.session.lease(now: harness.now)
        harness.session.invalidate()
        harness.collect()
        XCTAssertEqual(harness.lost, [lease, last])
    }

    func testWithdrawingLeavesARunningRequestAlone() {
        var harness = started()
        let waiting = harness.submit()
        harness.cancel(1, onlyWaiting: true)
        harness.cancel(waiting, onlyWaiting: true)
        XCTAssertEqual(harness.error(waiting), .cancelled)
        XCTAssertNil(harness.results[1])
        harness.reply(1)
        XCTAssertTrue(harness.succeeded(1))
        XCTAssertEqual(harness.requestIDs, [1])
        XCTAssertTrue(harness.isReleased)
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

    func testAdmissionCapsQueuedRequestsAndBytesAndReleasesThem() {
        var harness = Harness { $0.maximumRequests = 3; $0.maximumBytes = 10 }
        let first = harness.submit(Data(count: 6))
        let tooLarge = harness.submit(Data(count: 5))
        XCTAssertEqual(harness.error(tooLarge), .overloaded)
        _ = harness.submit(Data(count: 1))
        _ = harness.submit(Data(count: 1))
        let tooMany = harness.submit(Data(count: 1))
        XCTAssertEqual(harness.error(tooMany), .overloaded)
        harness.cancel(first)
        XCTAssertTrue(harness.session.usage == (2, 2))
        _ = harness.submit(Data(count: 8))
        XCTAssertTrue(harness.session.usage == (3, 10))
        harness.session.invalidate()
        harness.collect()
        XCTAssertTrue(harness.isReleased)
        XCTAssertTrue(harness.results.values.allSatisfy { $0.count == 1 })
        XCTAssertEqual(harness.terminated, [1])
    }

    func testMalformedRepliesFailOneRequestAndReplaceTheHelper() {
        let cases: [(Data, IsolatedServiceError)] = [
            (Golden.unknownVersion, .protocolViolation(.unknownVersion(2))), (Golden.wrongMagic, .protocolViolation(.wrongMagic)),
            (Golden.unknownKind, .protocolViolation(.unknownKind(9))), (Golden.shortLength, .protocolViolation(.shortLength)),
            (Golden.excessLength, .protocolViolation(.excessLength)), (Golden.excessOperationLength, .protocolViolation(.excessLength)),
            (Golden.byteOrder, .protocolViolation(.unexpectedFrame)), (Golden.malformedInput, .protocolViolation(.unexpectedFrame)),
            (Golden.ready, .protocolViolation(.unexpectedFrame)), (Golden.request, .protocolViolation(.unexpectedFrame)),
            (Golden.reply.dropLast() + [0], .invalidReply),
        ]
        for (bytes, error) in cases {
            var harness = started()
            let next = harness.submit(Data([7]))
            harness.receive(bytes)
            XCTAssertEqual(harness.error(1), error)
            XCTAssertEqual(harness.terminated, [1])
            XCTAssertEqual(harness.launched, [1, 2])
            harness.ready()
            harness.reply(next, Data([7]))
            XCTAssertTrue(harness.succeeded(next))
            XCTAssertEqual(harness.requestIDs, [1, next])
        }
    }

    func testAHelperThatADiskStartsSlowlyIsNotGivenUp() {
        var harness = Harness(messages: IsolatedMessageLimits(maximumBytes: 1))
        let lease = harness.session.lease(now: harness.now)
        func giveUp() { harness.session.giveUp(under: lease, now: harness.now); harness.collect() }
        harness.session.post(IsolatedMessage(Data([1])), under: lease, now: harness.now)
        harness.advance(20)
        giveUp()
        XCTAssertEqual(harness.terminated, [])
        harness.ready()
        giveUp()
        XCTAssertEqual(harness.terminated, [1])
        XCTAssertEqual(harness.lost, [lease])
    }

    func testBackgroundRequestsAreNotStarvedByAStreamOfUserRequests() {
        var harness = Harness { $0.userRequestsAheadOfBackground = 3 }
        _ = harness.submit(Data([1]))
        harness.ready()
        _ = harness.submit(Data([100]), priority: .background)
        for value in 2...6 { _ = harness.submit(Data([UInt8(value)])) }
        for index in 0..<7 { harness.reply(UInt64(index + 1), Data([harness.sentPayloads[index]])) }
        XCTAssertEqual(harness.sentPayloads, [1, 2, 3, 4, 100, 5, 6])
        XCTAssertTrue(harness.isReleased)
    }

    func testOnlyTheRunningRequestsAHelperNamesAreBlamedForItsCrash() {
        for (culprits, expected) in [([3, 9], [nil, nil, 3]), ([2], [nil, nil, nil]), ([1, 3], [1, nil, 3])] as [(Set<UInt64>, [UInt64?])] {
            var harness = Harness(concurrency: 3)
            for value in 1...3 { _ = harness.submit(Data([UInt8(value)])) }
            harness.ready()
            harness.cancel(2)
            harness.disconnect(1, culprits: culprits)
            for id in 1...3 as ClosedRange<UInt64> {
                XCTAssertEqual(harness.error(id), id == 2 ? .cancelled : expected.contains(id) ? .crashed : .connectionLost)
            }
        }
    }

    func testPausedRequestsAreRefusedOnlyWhenTheHelperAsksForIt() {
        for refuses in [false, true] {
            var harness = Harness { ($0.maximumLossesPerMinute, $0.refusesPausedRequests, $0.startupTime) = (2, refuses, 6) }
            for generation in 1...2 as ClosedRange<UInt64> {
                harness.advance(5)
                let id = harness.submit()
                harness.ready()
                harness.disconnect(generation)
                XCTAssertEqual(harness.error(id), .connectionLost)
            }
            let brief = harness.submit(timeout: 3), patient = harness.submit(timeout: .infinity)
            XCTAssertEqual(harness.error(brief), refuses ? .unavailable : nil)
            XCTAssertEqual(harness.error(patient), refuses ? .unavailable : nil)
            XCTAssertEqual(harness.launched.count, 2)
            harness.advance(50)
            let soon = harness.submit(timeout: .infinity), late = harness.submit(timeout: 1)
            XCTAssertNil(harness.error(soon))
            XCTAssertEqual(harness.error(late), refuses ? .unavailable : nil)
            harness.advance(6)
            XCTAssertEqual(harness.launched.count, 3)
            harness.ready()
            harness.reply(harness.requests.last?.header.requestID ?? 0)
            XCTAssertTrue(harness.succeeded(soon))
        }
    }

    private static func operation(lane: UInt32? = nil, reportsProgress: Bool = false) -> IsolatedOperation {
        IsolatedOperation(id: .echo, maximumRequestBytes: 64, maximumReplyBytes: 64, timeLimit: 60, requestAttachments: .none, replyAttachments: .none,
                          lane: lane, reportsProgress: reportsProgress, validateRequest: { _ in true }, validateReply: { _, _ in true })
    }

    func testALaneRunsOneRequestWhileOtherLanesGoOn() {
        for waiting in [0, 2] {
            var harness = Harness(concurrency: 2, waiting: waiting)
            let first = Self.operation(lane: 1), second = Self.operation(lane: 2)
            let ids = [first, first, second, second, first].map { harness.submit(as: $0) }
            harness.ready()
            XCTAssertEqual(harness.requestIDs, [1, 2])
            harness.reply(2)
            XCTAssertTrue(harness.succeeded(ids[2]))
            harness.reply(3)
            XCTAssertTrue(harness.succeeded(ids[3]))
            XCTAssertEqual(harness.requestIDs, [1, 2, 3])
            for frame in [1, 4, 5] as [UInt64] { harness.reply(frame) }
            XCTAssertTrue(ids.allSatisfy(harness.succeeded))
            XCTAssertTrue(harness.isReleased)
        }
    }

    private func progress(_ id: UInt64, _ detail: UInt32) -> Data {
        IsolatedFrame(IsolatedFrame.Header(kind: .progress, generation: 1, requestID: id, operation: .echo, detail: detail)).encoded
    }

    func testProgressReachesItsRequestUntilItEnds() {
        var harness = Harness { $0.cancellationGrace = 60 }
        let first = harness.submit(as: Self.operation(reportsProgress: true)), second = harness.submit(as: Self.operation(reportsProgress: true))
        harness.ready()
        for detail in [0, 250_000, 1_000_000] as [UInt32] { harness.receive(progress(1, detail)) }
        XCTAssertEqual(harness.progress, [0, 0.25, 1])
        harness.reply(1)
        XCTAssertTrue(harness.succeeded(first))
        harness.cancel(second)
        harness.receive(progress(2, 500_000))
        XCTAssertEqual(harness.progress.count, 3)
        harness.reply(2)
        XCTAssertTrue(harness.isReleased)
        XCTAssertEqual(harness.terminated, [])
    }

    func testOnlyAnIdleHelperEndsOnRequest() {
        var harness = Harness()
        func endIfIdle() { harness.session.endIfIdle(now: harness.now); harness.collect() }
        let first = harness.submit()
        endIfIdle()
        harness.ready()
        endIfIdle()
        harness.reply(1)
        XCTAssertTrue(harness.succeeded(first))
        let lease = harness.session.lease(now: harness.now)
        endIfIdle()
        XCTAssertEqual(harness.terminated, [])
        harness.session.release(lease, now: harness.now)
        endIfIdle()
        XCTAssertEqual(harness.terminated, [1])
        XCTAssertEqual(harness.lost, [])
        let second = harness.submit()
        harness.ready()
        harness.reply(2, generation: 2)
        XCTAssertTrue(harness.succeeded(second))
    }
}
