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
