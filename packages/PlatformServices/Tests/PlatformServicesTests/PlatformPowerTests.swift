import PlatformServices
import XCTest

final class PlatformPowerTests: XCTestCase {
    private let queue = DispatchQueue(label: "power")
    private var percents: [Int?] = []

    private func reported() -> [Int?] { queue.sync { percents } }

    private func feed(_ levels: [Double], to watch: PlatformWatch<PlatformBattery>) {
        for battery in levels.compactMap(PlatformBattery.init(percent:)) {
            watch.refresh { $0(battery) }
            _ = reported()
        }
    }

    func testAWholePercentDecidesLikeTheExactLevel() throws {
        for tenth in 0...1000 {
            let level = Double(tenth) / 10, percent = try XCTUnwrap(PlatformBattery(percent: level)?.percent)
            for limit in 0...100 where (percent <= limit) != (level <= Double(limit)) { XCTFail("\(level) at \(limit)") }
        }
    }

    func testAnImpossibleLevelIsNoReading() {
        for level in [-0.1, 100.1, 255, .nan, .infinity, -.infinity] { XCTAssertNil(PlatformBattery(percent: level), "\(level)") }
    }

    func testAComputerWithoutABatteryIsNotAnEmptyOne() {
        XCTAssertNil(PlatformBattery.absent.percent)
        XCTAssertNotEqual(PlatformBattery.absent, PlatformBattery(percent: 0))
    }

    func testWithoutAProviderNoLevelIsReported() {
        let observation = Platform.headless().power.observeBattery(on: queue) { [unowned self] in self.percents.append($0.percent) }
        XCTAssertEqual(reported(), [])
        observation.cancel()
    }

    func testALevelThatWobblesInsideOnePercentIsReportedOnce() {
        feed([49.2, 49.9, .nan, 49.1, 50, 48.9, 48.2], to: PlatformWatch(queue: queue) { [unowned self] in self.percents.append($0.percent) })
        XCTAssertEqual(reported(), [50, 49])
    }

    private func reportsIgnoringRisesOfOnePercent(_ levels: [Int?]) -> [Int?] {
        percents = []
        let report = PlatformBattery.ignoringRisesOfOnePercent { [unowned self] in self.percents.append($0.percent) }
        levels.forEach { report($0.flatMap { PlatformBattery(percent: Double($0)) } ?? .absent) }
        return percents
    }

    func testAFallIsReportedAtOnceAndARiseOnlyAfterMoreThanOnePercent() {
        XCTAssertEqual(reportsIgnoringRisesOfOnePercent([50, 49, 48, 49, 48, 50, 51, 52, 51, 80]), [50, 49, 48, 50, 52, 51, 80])
    }

    func testALevelThatFlipsBetweenTwoPercentsSettlesOnTheLowerOne() {
        for low in 0..<100 {
            XCTAssertEqual(reportsIgnoringRisesOfOnePercent([low, low + 1, low, low + 1, low]), [low])
            XCTAssertEqual(reportsIgnoringRisesOfOnePercent([low + 1, low, low + 1, low, low + 1]), [low + 1, low])
        }
    }

    func testTheReportedPercentIsTheRealOneOrOneLess() {
        for last in 0...100 {
            for level in 0...100 {
                let reported = reportsIgnoringRisesOfOnePercent([last, level]).last ?? nil
                XCTAssertTrue(reported == level || reported == level - 1, "\(last), then \(level)")
            }
        }
    }

    func testABatteryThatIsTakenOutOrPutBackIsReportedAtOnce() {
        XCTAssertEqual(reportsIgnoringRisesOfOnePercent([20, nil, nil, 21, nil, 1, 2, nil, 0, nil]), [20, nil, 21, nil, 1, nil, 0, nil])
    }

    func testALevelFromSeveralThreadsIsReportedOnce() {
        let lock = NSLock(), battery = PlatformBattery(percent: 50)
        for _ in 0..<500 {
            var reports = 0
            let report = PlatformBattery.ignoringRisesOfOnePercent { _ in lock.withLock { reports += 1 } }
            DispatchQueue.concurrentPerform(iterations: 8) { _ in battery.map(report) }
            XCTAssertEqual(reports, 1)
        }
    }

    func testAnObserverThatCancelsInItsCallbackHearsNothingMore() {
        var observation: PlatformObservation?
        let watch = PlatformWatch<PlatformBattery>(queue: queue) { [unowned self] in
            self.percents.append($0.percent)
            observation?.cancel()
        }
        observation = watch
        feed([50, 40, 30], to: watch)
        XCTAssertEqual(reported(), [50])
    }
}
