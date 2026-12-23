import XCTest
@testable import PlatformMac

final class MacPowerTests: XCTestCase {
    private let queue = DispatchQueue(label: "battery")
    private let lock = NSLock()
    private var script: [Double?] = [nil, 101.2, 19.6, 19.2, nil, 20.1]
    private var readings = 0
    private var percents: [Int?] = []

    private func observe(every interval: TimeInterval, _ finished: XCTestExpectation) -> PlatformObservation {
        let power = MacPower(interval: interval) { [unowned self] in
            self.lock.withLock {
                self.readings += 1
                if self.readings == self.script.count + 1 { finished.fulfill() }
                return self.readings <= self.script.count ? self.script[self.readings - 1] : nil
            }
        }
        return power.observeBattery(on: queue) { [unowned self] in self.percents.append($0.percent) }
    }

    func testReadingsAreFollowedUntilCancelled() {
        let finished = expectation(description: "script finished"), observation = observe(every: 0.02, finished)
        wait(for: [finished], timeout: 5)
        observation.cancel()
        XCTAssertEqual(queue.sync { percents }, [100, 20, 21])
        script.append(5)
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertEqual(queue.sync { percents }, [100, 20, 21])
        XCTAssertLessThanOrEqual(lock.withLock { readings }, 8)
    }

    func testTheFirstReadingComesAfterOneInterval() {
        let early = expectation(description: "early reading")
        early.isInverted = true
        script = []
        let observation = observe(every: 60, early)
        wait(for: [early], timeout: 0.1)
        observation.cancel()
    }
}
