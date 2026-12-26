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

    private func started(_ change: (inout IsolatedLimits) -> Void = { _ in }) -> Harness {
        var harness = Harness(change)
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

    func testEveryOrderOfReplyCancelTimeoutAndCrashCompletesOnceAndNeverReplays() {
        enum Step: CaseIterable { case reply, cancel, timeout, crash }
        func orders(_ steps: [Step]) -> [[Step]] {
            steps.isEmpty ? [[]] : steps.flatMap { step in orders(steps.filter { $0 != step }).map { [step] + $0 } }
        }
        let expected: [Step: IsolatedServiceError?] = [.reply: nil, .cancel: .cancelled, .timeout: .timeLimitExceeded, .crash: .connectionLost]
        for order in orders(Step.allCases) {
            var harness = started()
            let next = harness.submit(Data([7]))
            for step in order {
                switch step {
                case .reply: harness.reply(1, generation: 1)
                case .cancel: harness.cancel(1)
                case .timeout: harness.advance(IsolatedOperation.echo.timeLimit)
                case .crash: harness.disconnect(1)
                }
            }
            XCTAssertEqual(harness.results[1]?.count, 1, "\(order)")
            XCTAssertEqual(harness.error(1), expected[order[0]] ?? nil, "\(order)")
            XCTAssertEqual(harness.launched, harness.results[next] == nil ? [1, 2] : [1], "\(order)")
            XCTAssertEqual(harness.terminated.first, 1, "\(order)")
            harness.reply(1, generation: 1)
            harness.ready()
            if harness.results[next] == nil { harness.reply(next, Data([7])) }
            XCTAssertEqual(harness.results[next]?.count, 1, "\(order)")
            XCTAssertEqual(harness.requestIDs.filter { $0 == 1 }.count, 1, "\(order)")
            let launches = harness.launched.count, fresh = harness.submit(Data([8]))
            if harness.launched.count > launches { harness.ready() }
            harness.reply(fresh, Data([8]))
            XCTAssertTrue(harness.succeeded(fresh), "\(order)")
            XCTAssertEqual(harness.launched, [1, 2], "\(order)")
            XCTAssertTrue(harness.isReleased, "\(order)")
            XCTAssertEqual(harness.requestIDs, harness.requestIDs.sorted(), "\(order)")
        }
    }

    func testALateReplyAfterCancelFreesTheHelperWithoutASecondCompletion() {
        var harness = started()
        let next = harness.submit(Data([7]))
        harness.cancel(1)
        XCTAssertEqual(harness.session.usage.requests, 1)
        XCTAssertEqual(harness.requestIDs, [1])
        harness.reply(1)
        XCTAssertEqual(harness.error(1), .cancelled)
        XCTAssertEqual(harness.requestIDs, [1, next])
        XCTAssertEqual(harness.launched, [1])
    }

    func testAHelperThatIgnoresACancelIsReplacedAfterTheGracePeriod() {
        var harness = started()
        let next = harness.submit(Data([7]))
        harness.cancel(1)
        harness.advance(0.25)
        XCTAssertEqual(harness.terminated, [1])
        XCTAssertEqual(harness.launched, [1, 2])
        harness.ready()
        harness.reply(next, Data([7]))
        XCTAssertTrue(harness.succeeded(next))
    }

    func testDeadlinesCoverQueuedActiveAndStartingRequests() {
        var harness = started { $0.startupTime = 3 }
        let queued = harness.submit(timeout: 0.5), patient = harness.submit()
        harness.advance(0.5)
        XCTAssertEqual(harness.error(queued), .deadlineExceeded)
        XCTAssertNil(harness.results[1])
        XCTAssertTrue(harness.terminated.isEmpty)
        harness.advance(1.5)
        XCTAssertEqual(harness.error(1), .timeLimitExceeded)
        XCTAssertEqual(harness.terminated, [1])
        harness.advance(3)
        XCTAssertEqual(harness.error(patient), .unavailable)
        XCTAssertEqual(harness.terminated, [1, 2])
        XCTAssertTrue(harness.isReleased)
        for timeout in [0, -1, TimeInterval.nan] {
            let id = harness.submit(timeout: timeout)
            XCTAssertEqual(harness.error(id), .deadlineExceeded)
        }
    }

    func testAShortDeadlineReachesTheHelperAndDrainsInsteadOfKillingIt() {
        var harness = Harness()
        let id = harness.submit(timeout: 0.1)
        harness.ready()
        XCTAssertEqual(harness.sent.last.map { Array($0[32..<36]) }, [0, 0, 0, 100])
        harness.advance(0.1)
        XCTAssertEqual(harness.error(id), .deadlineExceeded)
        XCTAssertTrue(harness.terminated.isEmpty)
        harness.reply(id)
        XCTAssertEqual(harness.session.nextWake, harness.now + IsolatedLimits().idleTime)
        XCTAssertEqual(harness.results[id]?.count, 1)
    }

    func testAnIdleHelperStopsAndTheNextRequestStartsAFreshOneAtOnce() {
        var harness = started { $0.idleTime = 5 }
        harness.reply(1)
        harness.advance(4.9)
        XCTAssertTrue(harness.terminated.isEmpty)
        let id = harness.submit()
        harness.advance(1)
        harness.reply(id)
        harness.advance(4.9)
        XCTAssertTrue(harness.terminated.isEmpty)
        harness.advance(0.1)
        XCTAssertEqual(harness.terminated, [1])
        XCTAssertNil(harness.session.nextWake)
        let next = harness.submit()
        XCTAssertEqual(harness.launched, [1, 2])
        harness.ready()
        harness.reply(next)
        XCTAssertTrue(harness.succeeded(next))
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

    func testATruncatedReplyFailsWhenTheHelperCloses() {
        for count in 1..<Golden.reply.count {
            var harness = started()
            harness.receive(Golden.reply.prefix(count))
            XCTAssertNil(harness.results[1])
            harness.disconnect(1)
            XCTAssertEqual(harness.error(1), .connectionLost)
            XCTAssertTrue(harness.isReleased)
        }
    }

    func testNoInputLeavesBeforeTheHelperIsReadyAndAFailedStartFailsClosed() {
        for reply in [Golden.reply, Golden.unknownVersion] {
            var harness = Harness()
            _ = harness.submit()
            _ = harness.submit()
            harness.receive(reply)
            XCTAssertEqual(harness.sent, [Golden.start])
            XCTAssertEqual([1, 2].map { harness.error($0) }, [.unavailable, .unavailable])
            XCTAssertEqual(harness.terminated, [1])
            XCTAssertTrue(harness.isReleased)
        }
    }

    func testAHelperThatADiskStartsSlowlyStillAnswers() {
        var harness = Harness()
        let id = harness.submit()
        harness.advance(20)
        XCTAssertNil(harness.results[id])
        harness.ready()
        harness.reply(1)
        XCTAssertTrue(harness.succeeded(id))
        XCTAssertEqual(harness.launched, [1])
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

    func testRepeatedCrashesSlowTheRelaunchAndASuccessResetsIt() {
        var harness = started()
        harness.disconnect(1)
        for (generation, delay) in [(UInt64(2), 0.25), (3, 0.5), (4, 1), (5, 2), (6, 2)] {
            let id = harness.submit()
            XCTAssertEqual(harness.launched.last, generation)
            harness.ready()
            harness.disconnect(generation)
            XCTAssertEqual(harness.error(id), .connectionLost)
            let waiting = harness.submit()
            XCTAssertEqual(harness.launched.last, generation)
            XCTAssertEqual(harness.session.nextWake ?? 0, harness.now + delay, accuracy: 0.001)
            harness.cancel(waiting)
            harness.now += delay
        }
        let recovered = harness.submit()
        harness.ready()
        harness.reply(harness.requestIDs.last ?? 0)
        XCTAssertTrue(harness.succeeded(recovered))
        harness.disconnect(7)
        _ = harness.submit()
        XCTAssertEqual(harness.launched.last, 8)
    }

    func testAHelperThatNeverStartsIsTriedOnceAMinuteAndRequestsFailAtOnce() {
        var harness = Harness()
        for (generation, delay) in [(UInt64(1), 0), (2, 0.25), (3, 0.5), (4, 1), (5, 60), (6, 60)] {
            let id = harness.submit()
            XCTAssertEqual(harness.launched.last, generation)
            harness.disconnect(generation)
            XCTAssertEqual(harness.error(id), .unavailable)
            guard delay > 0 else { continue }
            harness.now += delay / 2
            let paused = harness.submit()
            XCTAssertEqual(harness.error(paused), delay == 60 ? .unavailable : nil)
            harness.cancel(paused)
            XCTAssertEqual(harness.launched.last, generation)
            harness.now += delay / 2
        }
        _ = harness.submit()
        harness.ready()
        harness.disconnect(7)
        harness.now += 2
        _ = harness.submit()
        XCTAssertEqual(harness.launched.last, 8)
    }

    private func shared(_ count: Int, concurrency: Int = 4, _ change: (inout IsolatedLimits) -> Void = { _ in }) -> Harness {
        var harness = Harness(concurrency: concurrency, change)
        for index in 0..<count { _ = harness.submit(Data([UInt8(index + 1)])) }
        harness.ready()
        return harness
    }

    func testRepliesArriveInAnyOrderUpToTheConcurrencyOfTheHelper() {
        var harness = shared(6)
        XCTAssertEqual(harness.requestIDs, [1, 2, 3, 4])
        harness.reply(3, Data([3]))
        XCTAssertTrue(harness.succeeded(3))
        XCTAssertEqual(harness.requestIDs, [1, 2, 3, 4, 5])
        for id in [5, 1, 4, 2, 6] as [UInt64] { harness.reply(id, Data([UInt8(id)])) }
        XCTAssertTrue((1...6).allSatisfy { harness.succeeded($0) })
        XCTAssertEqual(harness.launched, [1])
        XCTAssertTrue(harness.isReleased)
        XCTAssertEqual(harness.session.nextWake, harness.now + IsolatedLimits().idleTime)
    }

    func testUserRequestsOvertakeBackgroundOnesAndKeepASlot() {
        var harness = Harness(concurrency: 3)
        for value in 1...5 { _ = harness.submit(Data([UInt8(value)]), priority: .background) }
        harness.ready()
        XCTAssertEqual(harness.sentPayloads, [1, 2])
        let user = harness.submit(Data([9])), second = harness.submit(Data([10]))
        XCTAssertEqual(harness.sentPayloads, [1, 2, 9])
        harness.reply(1, Data([1]))
        XCTAssertEqual(harness.sentPayloads, [1, 2, 9, 10])
        XCTAssertEqual(harness.requestIDs, [1, 2, 3, 4])
        harness.reply(3, Data([9]))
        harness.reply(4, Data([10]))
        XCTAssertTrue(harness.succeeded(user) && harness.succeeded(second))
        XCTAssertEqual(harness.sentPayloads, [1, 2, 9, 10, 3])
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

    private func queued(_ requests: Int) -> Harness {
        var harness = Harness(concurrency: 2, waiting: 2)
        for value in 1...requests { _ = harness.submit(Data([UInt8(value)])) }
        harness.ready()
        return harness
    }

    func testWaitingRequestsReachTheHelperAndTheirTimeLimitStartsWithTheirTurn() {
        var harness = queued(5)
        XCTAssertEqual(harness.requestIDs, [1, 2, 3, 4])
        harness.advance(1.5)
        harness.reply(2, Data([2]))
        XCTAssertEqual(harness.requestIDs, [1, 2, 3, 4, 5])
        harness.reply(1, Data([1]))
        harness.advance(1.5)
        XCTAssertTrue(harness.terminated.isEmpty)
        harness.reply(4, Data([4]))
        harness.advance(0.5)
        XCTAssertEqual(harness.terminated, [1])
        XCTAssertEqual([3, 5].map { harness.error($0) }, [.timeLimitExceeded, .connectionLost])
        XCTAssertTrue([1, 2, 4].allSatisfy { harness.succeeded($0) })
    }

    func testAWaitingRequestIsWithdrawnWithoutReplacingTheHelper() {
        var harness = queued(4)
        harness.cancel(4)
        harness.receive(IsolatedFrame(IsolatedFrame.Header(kind: .failure, generation: 1, requestID: 4, operation: .echo,
                                                           detail: IsolatedFailureCode.cancelled.rawValue)).encoded)
        for id in 1...3 as ClosedRange<UInt64> { harness.reply(id, Data([UInt8(id)])) }
        XCTAssertEqual(harness.error(4), .cancelled)
        XCTAssertTrue((1...3).allSatisfy { harness.succeeded($0) } && harness.isReleased && harness.terminated.isEmpty)
    }

    func testALostHelperReturnsItsWaitingRequestsToTheNextOneOnce() {
        var harness = queued(5)
        harness.disconnect(1)
        XCTAssertEqual([1, 2].map { harness.error($0) }, [.connectionLost, .connectionLost])
        XCTAssertTrue((3...5).allSatisfy { harness.results[$0] == nil })
        harness.ready()
        XCTAssertEqual(harness.sentPayloads, [1, 2, 3, 4, 3, 4, 5])
        harness = Harness(waiting: 2)
        for value in 1...3 { _ = harness.submit(Data([UInt8(value)])) }
        harness.ready()
        harness.disconnect(1)
        harness.ready()
        XCTAssertEqual(harness.sentPayloads, [1, 2, 3, 2, 3])
        harness.disconnect(2)
        XCTAssertEqual((1...3).map { harness.error($0) }, Array(repeating: .connectionLost, count: 3))
        XCTAssertTrue(harness.isReleased)
    }

    func testAWaitingRequestNamedForACrashIsNotReturned() {
        var harness = queued(4)
        harness.disconnect(1, culprits: [3])
        XCTAssertEqual((1...3).map { harness.error($0) }, [.connectionLost, .connectionLost, .crashed])
        harness.ready()
        XCTAssertEqual(harness.sentPayloads, [1, 2, 3, 4, 4])
    }

    func testNothingWaitsInTheHelperWhileABackgroundRequestIsQueued() {
        var harness = Harness(concurrency: 2, waiting: 2) { $0.userRequestsAheadOfBackground = 2 }
        for value in 1...2 { _ = harness.submit(Data([UInt8(value)])) }
        _ = harness.submit(Data([100]), priority: .background)
        for value in 3...4 { _ = harness.submit(Data([UInt8(value)])) }
        harness.ready()
        XCTAssertEqual(harness.sentPayloads, [1, 2])
        harness.reply(1, Data([1]))
        XCTAssertEqual(harness.sentPayloads, [1, 2, 100, 3, 4])
    }

    func testBackgroundRequestsLeaveBudgetForTheUser() {
        var harness = Harness { $0.maximumRequests = 4; $0.maximumBytes = 40 }
        func refusal(_ bytes: Int, _ priority: IsolatedRequestPriority) -> IsolatedServiceError? {
            let id = harness.submit(Data(count: bytes), priority: priority)
            return harness.error(id)
        }
        let first = harness.submit(Data(count: 35), priority: .background)
        XCTAssertNil(harness.error(first))
        XCTAssertEqual(refusal(1, .background), .overloaded)
        XCTAssertNil(refusal(1, .user))
        harness.cancel(first)
        for _ in 0..<2 { XCTAssertNil(refusal(1, .background)) }
        XCTAssertEqual(refusal(1, .background), .overloaded)
        XCTAssertNil(refusal(1, .user))
        XCTAssertEqual(refusal(1, .user), .overloaded)
    }

    func testALostHelperFailsOnlyTheRequestsItWasRunning() {
        var harness = shared(6)
        harness.disconnect(1)
        XCTAssertEqual((1...4).map { harness.error($0) }, Array(repeating: .connectionLost, count: 4))
        XCTAssertNil(harness.results[5])
        XCTAssertEqual(harness.launched, [1, 2])
        harness.ready()
        for id in [5, 6] as [UInt64] {
            harness.reply(id, Data([UInt8(id)]))
            XCTAssertTrue(harness.succeeded(id))
        }
        XCTAssertEqual(harness.requestIDs, [1, 2, 3, 4, 5, 6])
    }

    func testOnlyTheRunningRequestsAHelperNamesAreBlamedForItsCrash() {
        for (culprits, expected) in [([3, 9], [nil, nil, 3]), ([2], [nil, nil, nil]), ([1, 3], [1, nil, 3])] as [(Set<UInt64>, [UInt64?])] {
            var harness = shared(3)
            harness.cancel(2)
            harness.disconnect(1, culprits: culprits)
            for id in 1...3 as ClosedRange<UInt64> {
                XCTAssertEqual(harness.error(id), id == 2 ? .cancelled : expected.contains(id) ? .crashed : .connectionLost)
            }
        }
    }

    func testAHelperThatKeepsEndingWaitsOutTheMinute() {
        var harness = Harness { $0.maximumLossesPerMinute = 3 }
        for generation in 1...3 as ClosedRange<UInt64> {
            harness.now += 5
            let id = harness.submit()
            XCTAssertEqual(harness.launched.count, Int(generation))
            harness.ready()
            harness.reply(harness.requests.last?.header.requestID ?? 0)
            XCTAssertTrue(harness.succeeded(id))
            harness.disconnect(generation)
        }
        let waiting = harness.submit(timeout: 200)
        harness.advance(29)
        XCTAssertEqual(harness.launched.count, 3)
        XCTAssertNil(harness.results[waiting])
        harness.advance(22)
        XCTAssertEqual(harness.error(waiting), .deadlineExceeded)
        let next = harness.submit()
        XCTAssertEqual(harness.launched.count, 4)
        harness.ready()
        harness.reply(harness.requests.last?.header.requestID ?? 0)
        XCTAssertTrue(harness.succeeded(next))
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

    func testAnInvalidReplyAndAnExpiredTimeLimitBlameTheirOwnRequest() {
        var harness = shared(2)
        harness.reply(2, Data([99]))
        XCTAssertEqual([1, 2].map { harness.error($0) }, [.connectionLost, .invalidReply])
        XCTAssertEqual(harness.terminated, [1])
        harness = shared(1)
        harness.now += 1
        let late = harness.submit(Data([7]))
        harness.advance(1)
        XCTAssertEqual([1, late].map { harness.error($0) }, [.timeLimitExceeded, .connectionLost])
        XCTAssertEqual(harness.terminated, [1])
    }

    func testAReplyToAnUnknownOrAnsweredRequestEndsTheHelper() {
        for id in [2, 9] as [UInt64] {
            var harness = shared(3)
            harness.reply(2, Data([2]))
            harness.reply(id, Data([2]))
            XCTAssertEqual(harness.error(1), .protocolViolation(.unexpectedFrame))
            XCTAssertTrue(harness.succeeded(2))
            XCTAssertEqual(harness.terminated, [1])
        }
    }

    func testAnIgnoredCancelWaitsForTheOtherRequestsBeforeTheHelperIsReplaced() {
        var harness = shared(2)
        harness.cancel(1)
        harness.advance(0.25)
        XCTAssertTrue(harness.terminated.isEmpty)
        XCTAssertEqual(harness.session.nextWake, 102)
        let next = harness.submit(Data([7]))
        XCTAssertEqual(harness.requestIDs, [1, 2])
        harness.reply(2, Data([2]))
        XCTAssertTrue(harness.succeeded(2))
        harness.advance(0)
        XCTAssertEqual(harness.terminated, [1])
        XCTAssertEqual(harness.launched, [1, 2])
        harness.ready()
        harness.reply(3, Data([7]))
        XCTAssertTrue(harness.succeeded(next))
        XCTAssertEqual(harness.error(1), .cancelled)
    }

    func testACancelledRequestThatAnswersLateReleasesItsSlotAndKeepsTheHelper() {
        var harness = shared(2)
        harness.cancel(1)
        harness.advance(0.5)
        harness.reply(1, Data([1]))
        let next = harness.submit(Data([7]))
        harness.reply(3, Data([7]))
        XCTAssertTrue(harness.succeeded(next))
        XCTAssertTrue(harness.terminated.isEmpty)
        harness.advance(1.5)
        XCTAssertEqual(harness.error(2), .timeLimitExceeded)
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

    func testACancelledRequestKeepsItsLaneUntilTheHelperAnswers() {
        var harness = Harness(concurrency: 2) { $0.cancellationGrace = 60 }
        let lane = Self.operation(lane: 1)
        let first = harness.submit(as: lane), second = harness.submit(as: lane)
        harness.ready()
        harness.cancel(first)
        XCTAssertEqual(harness.requestIDs, [1])
        harness.reply(1)
        XCTAssertEqual(harness.requestIDs, [1, 2])
        harness.reply(2)
        XCTAssertTrue(harness.succeeded(second))
    }

    private func progress(_ id: UInt64, _ detail: UInt32, generation: UInt64 = 1, payload: Data = Data()) -> Data {
        IsolatedFrame(IsolatedFrame.Header(kind: .progress, generation: generation, requestID: id, operation: .echo, detail: detail), payload: payload).encoded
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

    func testForgedProgressEndsTheHelper() {
        let reporting = Self.operation(reportsProgress: true)
        for (operation, bytes) in [(Self.operation(), progress(1, 1)), (reporting, progress(2, 1)), (reporting, progress(1, 1_000_001)),
                                   (reporting, progress(1, 1, generation: 2)), (reporting, progress(1, 1, payload: Data([1])))] {
            var harness = Harness()
            let id = harness.submit(as: operation)
            harness.ready()
            harness.receive(bytes)
            XCTAssertEqual(harness.terminated, [1])
            XCTAssertEqual(harness.progress, [])
            guard case .protocolViolation? = harness.error(id) else { return XCTFail("\(String(describing: harness.error(id)))") }
        }
    }

    func testProgressBeforeTheHelperIsReadyEndsIt() {
        var harness = Harness()
        _ = harness.submit(as: Self.operation(reportsProgress: true))
        harness.receive(progress(1, 1))
        XCTAssertEqual(harness.terminated, [1])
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
