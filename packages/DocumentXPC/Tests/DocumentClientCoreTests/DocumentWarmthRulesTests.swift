import DocumentRecords
@testable import PlatformServices
import XCTest
@testable import DocumentClientCore

final class DocumentWarmthRulesTests: XCTestCase {
    private final class Helper: IsolatedService {
        struct Request {
            let operation: IsolatedOperationID
            let parts: [UInt8]
            let timeout: TimeInterval
            let priority: IsolatedRequestPriority
            let finish: (Result<IsolatedMessage, IsolatedServiceError>) -> Void
        }

        private let lock = NSLock()
        private var sent: [Request] = []
        private var losses: [() -> Void] = []
        private var ended = 0
        private var profiles = 0
        private var lines: [String] = []
        private var results: [Bool] = []
        var refusesMessages = false

        var requests: [Request] { lock.withLock { sent } }
        var parts: [[UInt8]] { requests.map(\.parts) }
        var leases: Int { lock.withLock { losses.count } }
        var endedLeases: Int { lock.withLock { ended } }
        var preparedProfiles: Int { lock.withLock { profiles } }
        var notes: [String] { lock.withLock { lines } }
        var answers: [Bool] { lock.withLock { results } }

        func submit(_ operation: IsolatedOperationID, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority, progress _: ((Double) -> Void)?,
                    completion: @escaping (Result<IsolatedMessage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle {
            lock.withLock { sent.append(Request(operation: operation, parts: Array(message.data), timeout: timeout, priority: priority, finish: completion)) }
            return IsolatedRequestHandle(id: 0) { _ in completion(.failure(.cancelled)) }
        }

        func lease(onLoss: @escaping () -> Void) -> IsolatedLease {
            lock.withLock { losses.append(onLoss) }
            return IsolatedLease { self.lock.withLock { self.ended += 1 } }
        }

        func request(_ index: Int) -> Request? { lock.withLock { sent.indices.contains(index) ? sent[index] : nil } }
        func endIfIdle() {}
        func lose() { lock.withLock { losses.last }?() }
        func answer(_ isReady: Bool) { lock.withLock { results.append(isReady) } }

        func warmth(_ parts: DocumentWarmupParts, budget: DocumentLossBudget = DocumentLossBudget()) -> DocumentWarmth {
            DocumentWarmth(service: { self }, parts: parts, budget: budget,
                           message: { self.refusesMessages ? nil : IsolatedMessage(Data([UInt8($0.rawValue)])) },
                           prewarmDisplayProfile: { self.lock.withLock { self.profiles += 1 } }) { line in self.lock.withLock { self.lines.append(line) } }
        }
    }

    private let ready = Result<IsolatedMessage, IsolatedServiceError>.success(IsolatedMessage(Data()))

    private func expect<Value: Equatable>(_ expected: Value, line: UInt = #line, _ value: () -> Value) {
        let deadline = Date(timeIntervalSinceNow: 5)
        while value() != expected, Date() < deadline { Thread.sleep(forTimeInterval: 0.001) }
        XCTAssertEqual(value(), expected, line: line)
    }

    func testOneRequestAnswersEveryCallerAndOnlyPDFPreparesTheDisplayProfile() {
        let pdf = Helper(), documents = pdf.warmth([.pdf, .text])
        for _ in 0 ..< 2 { documents.prepare(completion: pdf.answer) }
        expect(1) { pdf.requests.count }
        XCTAssertEqual(pdf.parts, [[3]])
        XCTAssertEqual(pdf.request(0)?.operation.rawValue, DocumentOperation.warmUp.rawValue)
        XCTAssertEqual(pdf.request(0)?.timeout, 120)
        XCTAssertEqual(pdf.request(0)?.priority, .user)
        pdf.request(0)?.finish(ready)
        expect([true, true]) { pdf.answers }
        XCTAssertEqual(pdf.requests.count, 1)
        XCTAssertEqual(pdf.preparedProfiles, 1)

        let lifting = Helper(), subject = lifting.warmth(.subject)
        subject.prepare(completion: lifting.answer)
        expect(1) { lifting.requests.count }
        XCTAssertEqual(lifting.request(0)?.operation.rawValue, DocumentOperation.warmUpSubject.rawValue)
        lifting.request(0)?.finish(ready)
        expect([true]) { lifting.answers }
        XCTAssertEqual(lifting.preparedProfiles, 0)
    }

    func testTheSeventeenthWaitingCallerIsRefused() {
        let helper = Helper(), warmth = helper.warmth(.text)
        for _ in 0 ..< 17 { warmth.prepare(completion: helper.answer) }
        expect([false]) { helper.answers }
        helper.request(0)?.finish(ready)
        expect([false] + Array(repeating: true, count: 16)) { helper.answers }
    }

    func testNothingIsSentWithoutAMessage() {
        let helper = Helper(), warmth = helper.warmth(.pdf)
        helper.refusesMessages = true
        for _ in 0 ..< 17 { warmth.prepare(completion: helper.answer) }
        expect([false]) { helper.answers }
        XCTAssertEqual(helper.requests.count, 0)
        XCTAssertEqual(helper.preparedProfiles, 0)
    }

    func testCallersWithOtherPartsAreWarmedNext() {
        let helper = Helper(), warmth = helper.warmth(.text), hold = warmth.hold(prewarm: false)
        expect([[0]]) { helper.parts }
        warmth.prepare(completion: helper.answer)
        helper.request(0)?.finish(ready)
        expect([[0], [2]]) { helper.parts }
        XCTAssertEqual(helper.answers, [])
        helper.request(1)?.finish(ready)
        expect([true]) { helper.answers }
        hold.cancel()
    }

    func testHoldsShareOneLeaseUntilTheLastOneEnds() {
        let helper = Helper(), warmth = helper.warmth(.text)
        let first = warmth.hold(prewarm: true), second = warmth.hold(prewarm: true)
        expect(1) { helper.leases }
        first.cancel()
        let third = warmth.hold(prewarm: true)
        second.cancel()
        warmth.prepare(completion: helper.answer)
        expect(1) { helper.requests.count }
        helper.request(0)?.finish(ready)
        expect([true]) { helper.answers }
        XCTAssertEqual([helper.leases, helper.endedLeases], [1, 0])
        third.cancel()
        expect(1) { helper.endedLeases }
        helper.lose()
        warmth.prepare(completion: helper.answer)
        expect(2) { helper.requests.count }
        XCTAssertEqual(helper.leases, 1)
        XCTAssertEqual(helper.notes, [])
    }

    func testALostHelperIsWarmedAgainAfterDoublingDelays() {
        let helper = Helper(), warmth = helper.warmth(.text)
        warmth.retryInterval = 0.01
        warmth.maximumRetryInterval = 0.05
        let hold = warmth.hold(prewarm: false)
        for lease in 1 ... 5 {
            expect(lease) { helper.leases }
            helper.lose()
        }
        expect(6) { helper.leases }
        warmth.succeeded()
        helper.lose()
        expect(7) { helper.leases }
        helper.request(0)?.finish(ready)
        helper.lose()
        expect(8) { helper.leases }
        XCTAssertEqual(helper.notes, ["0.01", "0.02", "0.04", "0.05", "0.05", "0.01", "0.01"].map { "lost while warm, retrying in \($0) s" })
        XCTAssertEqual(helper.endedLeases, 7)
        hold.cancel()
        expect(8) { helper.endedLeases }
    }

    func testOnlyOneRetryWaitsAndCallersDoNotWaitForIt() {
        let helper = Helper(), warmth = helper.warmth(.text)
        warmth.retryInterval = 30
        let hold = warmth.hold(prewarm: true)
        expect(1) { helper.requests.count }
        helper.request(0)?.finish(.failure(.crashed))
        helper.lose()
        helper.lose()
        warmth.prepare(completion: helper.answer)
        expect(2) { helper.requests.count }
        helper.request(1)?.finish(ready)
        expect([true]) { helper.answers }
        XCTAssertEqual(helper.notes, ["warmup failed: crashed", "lost while warm, retrying in 30.00 s"])
        XCTAssertEqual([helper.leases, helper.endedLeases], [1, 1])
        hold.cancel()
    }

    func testSixFailuresStopWarmingButCancelledAndRefusedRequestsDoNotCount() {
        let helper = Helper(), budget = DocumentLossBudget(), warmth = helper.warmth(.text, budget: budget)
        let errors: [IsolatedServiceError] = [.cancelled, .overloaded, .crashed, .unavailable, .invalidReply, .connectionLost, .timeLimitExceeded, .rejected(.internalError)]
        for (index, error) in errors.enumerated() {
            warmth.prepare(completion: helper.answer)
            expect(index + 1) { helper.requests.count }
            XCTAssertTrue(budget.allowsWarmth)
            helper.request(index)?.finish(.failure(error))
            expect(index + 1) { helper.answers.count }
        }
        XCTAssertEqual(budget.failureCount, 6)
        XCTAssertEqual(helper.notes.count, 7)
        XCTAssertEqual(helper.notes.last, "warmup breaker open after 6 failures; warmth stops for this process")
        warmth.prepare(completion: helper.answer)
        expect(Array(repeating: false, count: 9)) { helper.answers }
        let hold = warmth.hold(prewarm: true)
        warmth.prepare(completion: helper.answer)
        expect(10) { helper.answers.count }
        XCTAssertEqual([helper.requests.count, helper.leases], [8, 0])
        hold.cancel()
    }

    func testYieldCancelsTheRunningWarmUp() {
        let helper = Helper(), warmth = helper.warmth(.subject)
        warmth.yield()
        warmth.prepare(completion: helper.answer)
        warmth.yield()
        expect([false]) { helper.answers }
        XCTAssertEqual(helper.requests.count, 1)
        XCTAssertEqual(helper.notes, [])
    }
}
