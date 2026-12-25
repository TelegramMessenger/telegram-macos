import PlatformServices
import PlatformWindows
import XCTest

final class WindowsPowerTests: XCTestCase {
    private final class FakeSource: WindowsPowerSource {
        let queue = DispatchQueue(label: "windows")
        var reads = 0
        var status: WindowsPowerStatus?
        var changed: (() -> Void)?

        func currentPowerStatus() -> WindowsPowerStatus? {
            dispatchPrecondition(condition: .onQueue(queue))
            reads += 1
            return status
        }

        func observePowerChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
            changed = handler
            return PlatformBlockObservation { [weak self] in self?.changed = nil }
        }
    }

    private let source = FakeSource()
    private var percents: [Int?] = []

    private func observe() -> PlatformObservation {
        WindowsPower(source: source).observeBattery(on: source.queue) { [unowned self] in self.percents.append($0.percent) }
    }

    private func reported() -> [Int?] {
        source.queue.sync {}
        return source.queue.sync { percents }
    }

    private func change(to flag: UInt8, _ percent: UInt8) -> [Int?] {
        source.status = WindowsPowerStatus(batteryFlag: flag, batteryLifePercent: percent)
        source.changed?()
        return reported()
    }

    private func reports(flag: UInt8, percent: UInt8) -> [Int?] {
        percents = []
        source.status = WindowsPowerStatus(batteryFlag: flag, batteryLifePercent: percent)
        let observation = observe()
        defer { observation.cancel() }
        return reported()
    }

    func testOnlyTheLastQueuedPowerChangeNeedsARead() {
        let observation = source.queue.sync {
            let observation = observe()
            for _ in 0..<32 { source.changed?() }
            source.status = WindowsPowerStatus(batteryFlag: 1, batteryLifePercent: 80)
            return observation
        }
        XCTAssertEqual(reported(), [80])
        XCTAssertEqual(source.reads, 1)
        source.queue.sync {
            source.changed?()
            observation.cancel()
        }
        XCTAssertEqual(reported(), [80])
        XCTAssertEqual(source.reads, 1)
    }

    func testABatteryHasALevelWhateverItsChargeFlagsSay() {
        for (flag, percent) in [(0, 50), (1, 100), (2, 20), (6, 4), (6, 0), (8, 40), (9, 90), (10, 15)] as [(UInt8, UInt8)] {
            XCTAssertEqual(reports(flag: flag, percent: percent), [Int(percent)], "\(flag) \(percent)")
        }
    }

    func testAComputerWithoutABatteryReportsThat() {
        for percent in [0, 15, 100, 255] as [UInt8] { XCTAssertEqual(reports(flag: 128, percent: percent), [nil], "\(percent)") }
    }

    func testAnUnknownStatusIsNoReading() {
        for (flag, percent) in [(255, 255), (255, 0), (255, 50), (0, 255), (8, 255), (1, 101)] as [(UInt8, UInt8)] {
            XCTAssertEqual(reports(flag: flag, percent: percent), [], "\(flag) \(percent)")
        }
    }

    func testChangesAreReadAgainAndAnUnknownStatusKeepsTheLevel() {
        source.status = WindowsPowerStatus(batteryFlag: 2, batteryLifePercent: 15)
        let observation = observe()
        XCTAssertEqual(reported(), [15])
        XCTAssertEqual(change(to: 2, 15), [15])
        XCTAssertEqual(change(to: 255, 255), [15])
        source.status = nil
        source.changed?()
        XCTAssertEqual(reported(), [15])
        XCTAssertEqual(change(to: 128, 255), [15, nil])
        XCTAssertEqual(change(to: 10, 16), [15, nil, 16])
        observation.cancel()
        XCTAssertNil(source.changed)
    }

    func testALevelThatFlipsBetweenTwoPercentsIsReportedOnce() {
        source.status = WindowsPowerStatus(batteryFlag: 0, batteryLifePercent: 21)
        let observation = observe()
        for percent in [21, 20, 21, 20, 21] as [UInt8] { _ = change(to: 0, percent) }
        XCTAssertEqual(reported(), [21, 20])
        XCTAssertEqual(change(to: 8, 22), [21, 20, 22])
        observation.cancel()
    }

    func testAStatusReadAfterCancellingIsNotReported() {
        source.status = WindowsPowerStatus(batteryFlag: 0, batteryLifePercent: 21)
        source.queue.suspend()
        observe().cancel()
        source.queue.resume()
        XCTAssertEqual(reported(), [])
    }
}
