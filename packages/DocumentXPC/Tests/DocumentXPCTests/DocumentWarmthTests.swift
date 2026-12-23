import DocumentRecords
import PlatformServices
import XCTest
@testable import DocumentXPC

final class DocumentWarmthTests: XCTestCase {
    private func client(_ helper: FakeDocumentHelper, budget: DocumentLossBudget = DocumentLossBudget(), retry: TimeInterval = 0.02) -> DocumentClient {
        let client = helper.client(lossBudget: budget)
        client.warmths.forEach { $0.retryInterval = retry }
        return client
    }

    private func spin(_ seconds: TimeInterval) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }

    func testWarmUpsCoalesceAndAskOnlyForTheirOwnParts() {
        let document = FakeDocumentHelper(), recognition = FakeDocumentHelper(.documentRecognition)
        let held = Locked<FakeDocumentHelper.Reply?>(nil)
        document.answerWarmUp { reply in held.withLock { $0 = reply } }
        let client = document.client(recognition: recognition)
        let ready = expectation(description: "both callers ready")
        ready.expectedFulfillmentCount = 2
        for _ in 0 ..< 2 { client.prewarm { XCTAssertTrue($0); ready.fulfill() } }
        awaitTrue("warming") { held.current != nil }
        held.current?(.reply(Data()))
        wait(for: [ready], timeout: 2)
        XCTAssertEqual(document.warmUps, [[.pdf, .text]])
        XCTAssertTrue(awaitCallback { client.prewarmRecognition(completion: $0) })
        XCTAssertTrue(awaitCallback { client.prewarmSubjectLifting(completion: $0) })
        XCTAssertEqual(recognition.warmUps, [.vision, .subject])
        XCTAssertEqual([document.launches, recognition.launches], [1, 1])
    }

    func testAFailedWarmUpReportsAndTheHelperStillServes() {
        let helper = FakeDocumentHelper()
        helper.answerWarmUp { $0(.failure(.internalError)) }
        let client = client(helper)
        XCTAssertFalse(awaitCallback { client.prewarm(completion: $0) })
        XCTAssertNotNil(richText(client, "healthy"))
        helper.answerWarmUp { $0(.unchecked(Data([1]))) }
        XCTAssertFalse(awaitCallback { client.prewarm(completion: $0) })
        XCTAssertNotNil(richText(client, "healthy"))
    }

    func testAnOpenChatBringsAKilledHelperBackAndStopsWhenClosed() {
        let helper = FakeDocumentHelper { _, _, reply in reply(.crash) }
        let client = client(helper)
        let lease = client.keepWarm()
        awaitTrue("warm") { helper.warmUps.count == 1 }
        XCTAssertNil(richText(client, "one"))
        awaitTrue("warm again") { helper.warmUps.count == 2 }
        XCTAssertNil(richText(client, "two"))
        awaitTrue("warm a third time") { helper.warmUps.count == 3 }
        XCTAssertEqual(helper.launches, 3)
        lease.cancel()
        spin(0.05)
        XCTAssertNil(richText(client, "three"))
        spin(0.2)
        XCTAssertEqual(helper.launches, 3)
        XCTAssertEqual(helper.warmUps.count, 3)
        withExtendedLifetime(client) {}
    }

    func testCrashingWarmUpsBackOffAndOpenOneBreakerForEveryLane() {
        let budget = DocumentLossBudget(), times = Locked<[TimeInterval]>([])
        let first = FakeDocumentHelper(), second = FakeDocumentHelper()
        for helper in [first, second] {
            helper.answerWarmUp { reply in
                times.withLock { $0.append(ProcessInfo.processInfo.systemUptime) }
                reply(.crash)
            }
        }
        let clients = [client(first, budget: budget), client(second, budget: budget)]
        let leases = clients.map { $0.keepWarm() }
        awaitTrue("breaker opens", timeout: 6) { !budget.allowsWarmth }
        spin(0.4)
        let count = times.current.count
        XCTAssertLessThanOrEqual(count, DocumentLossBudget.maximumWarmupFailures + 1)
        spin(0.4)
        XCTAssertEqual(times.current.count, count)
        XCTAssertFalse(awaitCallback { clients[0].prewarm(completion: $0) })
        first.answerWarmUp { $0(.reply(Data())) }
        XCTAssertNotNil(richText(clients[0], "requests ignore the breaker"))
        leases.forEach { $0.cancel() }

        let single = FakeDocumentHelper(), starts = Locked<[TimeInterval]>([])
        single.answerWarmUp { reply in
            starts.withLock { $0.append(ProcessInfo.processInfo.systemUptime) }
            reply(.crash)
        }
        let alone = client(single, retry: 0.05), lease = alone.keepWarm()
        awaitTrue("all attempts", timeout: 6) { starts.current.count == DocumentLossBudget.maximumWarmupFailures }
        let gaps = zip(starts.current.dropFirst(), starts.current).map { $0 - $1 }
        for (index, gap) in gaps.enumerated() { XCTAssertGreaterThanOrEqual(gap, 0.05 * Double(1 << index) * 0.95) }
        lease.cancel()
        withExtendedLifetime((clients, alone)) {}
    }

    func testARequestDoesNotWaitForTheWarmUpRetry() {
        let helper = FakeDocumentHelper()
        helper.answerWarmUp { $0(.crash) }
        let client = client(helper, retry: 30), lease = client.keepWarm()
        awaitTrue("warm-up crashed") { helper.warmUps.count == 1 }
        spin(0.05)
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertNotNil(richText(client, "healthy"))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1)
        lease.cancel()
    }

    func testMemoryPressureAndIdleTimeCloseOnlyAnUnusedHelper() {
        let helper = FakeDocumentHelper(limits: { $0.idleTime = 0.1 }), client = client(helper)
        let lease = client.keepWarm(prewarm: false)
        XCTAssertNotNil(richText(client, "one"))
        spin(0.3)
        client.trimForMemoryPressure()
        XCTAssertNotNil(richText(client, "two"))
        XCTAssertEqual(helper.launches, 1)
        lease.cancel()
        spin(0.4)
        XCTAssertNotNil(richText(client, "three"))
        XCTAssertEqual(helper.launches, 2)
        client.trimForMemoryPressure()
        spin(0.05)
        XCTAssertNotNil(richText(client, "four"))
        XCTAssertEqual(helper.launches, 3)
        XCTAssertTrue(helper.warmUps.allSatisfy(\.isEmpty))
    }

    func testLiftingStopsItsOwnWarmUp() throws {
        let helper = FakeDocumentHelper(.documentRecognition), client = helper.client(recognition: helper)
        helper.answerWarmUp { _ in }
        let stopped = expectation(description: "warm-up stopped")
        client.prewarmSubjectLifting { XCTAssertFalse($0); stopped.fulfill() }
        awaitTrue("warming") { helper.warmUps == [.subject] }
        XCTAssertNil(awaitCallback { client.liftSubject(image: try! makeTestImage(), point: nil, completion: $0) } as DocumentLiftedSubject?)
        wait(for: [stopped], timeout: 2)
        XCTAssertEqual(helper.requests.map(\.operation), [.liftSubject])
    }
}
