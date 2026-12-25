@testable import PlatformServices
import XCTest

final class PlatformMemoryPressureTests: XCTestCase {
    private let queue = DispatchQueue(label: "memory")
    private var now: TimeInterval = 100
    private var levels: [PlatformMemoryPressureLevel] = []
    private lazy var shortages = PlatformMemoryShortages(queue: queue, clock: { [unowned self] in self.now }) { [unowned self] in
        dispatchPrecondition(condition: .onQueue(self.queue))
        self.levels.append($0)
    }

    private func reported() -> [PlatformMemoryPressureLevel] { queue.sync { levels } }

    private func report(_ level: PlatformMemoryPressureLevel?, after seconds: TimeInterval = 0) -> [PlatformMemoryPressureLevel] {
        now += seconds
        shortages.report(level)
        return reported()
    }

    func testALongShortageIsReportedOnce() {
        for _ in 0 ..< 1000 { XCTAssertEqual(report(.warning, after: 10), [.warning]) }
    }

    func testAShortageThatGetsWorseIsReportedAgainOnlyOnce() {
        XCTAssertEqual(report(.warning), [.warning])
        XCTAssertEqual(report(.critical, after: 10), [.warning, .critical])
        for level in [.warning, .critical, .warning, .critical] as [PlatformMemoryPressureLevel] {
            XCTAssertEqual(report(level, after: 10), [.warning, .critical])
        }
    }

    func testMemoryThatIsEnoughOnlyForAMomentDoesNotStartANewShortage() {
        XCTAssertEqual(report(.critical), [.critical])
        for _ in 0 ..< 100 {
            XCTAssertEqual(report(nil, after: 10), [.critical])
            XCTAssertEqual(report(nil, after: 10), [.critical])
            XCTAssertEqual(report(.critical, after: 39), [.critical])
        }
    }

    func testAShortageAfterACalmMinuteIsNew() {
        XCTAssertEqual(report(.critical), [.critical])
        XCTAssertEqual(report(nil, after: 600), [.critical])
        XCTAssertEqual(report(.warning, after: 60), [.critical, .warning])
        XCTAssertEqual(report(.critical, after: 1), [.critical, .warning, .critical])
        XCTAssertEqual(report(nil), [.critical, .warning, .critical])
        XCTAssertEqual(report(.critical, after: 60), [.critical, .warning, .critical, .critical])
    }

    func testEnoughMemoryIsNeverReported() {
        for _ in 0 ..< 3 { XCTAssertEqual(report(nil, after: 100), []) }
    }

    func testOnlyTheWorstLevelWaitsForABusyQueue() {
        queue.suspend()
        shortages.report(.warning)
        shortages.report(.critical)
        queue.resume()
        XCTAssertEqual(reported(), [.critical])
    }

    func testANewShortageDoesNotReplaceAWorseLevelThatWaits() {
        queue.suspend()
        shortages.report(.critical)
        shortages.report(nil)
        now += 60
        shortages.report(.warning)
        queue.resume()
        XCTAssertEqual(reported(), [.critical])
    }

    func testReleasingTheMemoryHandlerCanCancelTheSameObserver() {
        let stopped = expectation(description: "Stopped observing memory")
        weak var observation: PlatformMemoryShortages?
        let observer = PlatformMemoryShortages(queue: queue) { [token = PlatformBlockObservation { observation?.cancel() }] _ in
            token.cancel()
        }
        observation = observer
        queue.async { observer.cancel(); stopped.fulfill() }
        wait(for: [stopped], timeout: 3)
    }

    func testACancelledObserverIsNotCalledForAnEventOnItsWay() {
        queue.suspend()
        shortages.report(.critical)
        shortages.cancel()
        queue.resume()
        XCTAssertEqual(reported(), [])
        XCTAssertEqual(report(.critical, after: 1000), [])
    }

    func testADroppedObserverIsNotCalledAndStopsItsSource() {
        var stopped = 0, observer: PlatformMemoryShortages? = PlatformMemoryShortages(queue: queue) { [unowned self] in self.levels.append($0) }
        observer?.follow(PlatformBlockObservation { stopped += 1 })
        queue.suspend()
        observer?.report(.critical)
        observer = nil
        queue.resume()
        XCTAssertEqual(reported(), [])
        XCTAssertEqual(stopped, 1)
    }

    func testReportsFromSeveralThreadsAreOneShortage() {
        for _ in 0 ..< 200 {
            queue.sync { self.levels = [] }
            let shortages = PlatformMemoryShortages(queue: queue) { [unowned self] in self.levels.append($0) }
            DispatchQueue.concurrentPerform(iterations: 8) { shortages.report($0 == 5 ? .critical : .warning) }
            let levels = reported()
            XCTAssertEqual(levels.last, .critical)
            XCTAssertLessThanOrEqual(levels.count, 2)
        }
    }

    func testARepeatingObservationReadsAtOnceAndStops() {
        let lock = NSLock(), several = expectation(description: "several readings")
        var readings = 0
        let observation = PlatformBlockObservation.repeating(every: 0.02) {
            let count: Int = lock.withLock { readings += 1; return readings }
            if count == 3 { several.fulfill() }
        }
        wait(for: [several], timeout: 5)
        observation.cancel()
        Thread.sleep(forTimeInterval: 0.05)
        let stopped = lock.withLock { readings }
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(lock.withLock { readings }, stopped)
    }

    func testWithoutAProviderNothingIsReported() {
        let observation = Platform.headless().memoryPressure.observe(on: queue) { [unowned self] in self.levels.append($0) }
        XCTAssertEqual(reported(), [])
        observation.cancel()
    }
}
