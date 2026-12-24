@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxPowerTests: XCTestCase {
    private final class FakeBus: UPowerBus {
        var replies: [(UPowerDisplayDevice?) -> Void] = []
        var changed: (() -> Void)?
        var started: (() -> Void)?

        func readDisplayDevice(_ reply: @escaping (UPowerDisplayDevice?) -> Void) { replies.append(reply) }

        func onDisplayDeviceChange(_ handler: @escaping () -> Void) -> PlatformObservation {
            changed = handler
            return PlatformBlockObservation { [weak self] in self?.changed = nil }
        }

        func onServiceStart(_ handler: @escaping () -> Void) -> PlatformObservation {
            started = handler
            return PlatformBlockObservation { [weak self] in self?.started = nil }
        }
    }

    private let bus = FakeBus()
    private let queue = DispatchQueue(label: "upower")
    private var percents: [Int?] = []
    private var observation: PlatformObservation?
    private let takenOut = UPowerDisplayDevice(isPresent: false, percentage: 0)

    override func setUp() { observe() }

    private func observe() {
        observation = nil
        bus.replies = []
        percents = []
        observation = LinuxPower(bus: bus).observeBattery(on: queue) { [unowned self] in
            dispatchPrecondition(condition: .onQueue(self.queue))
            self.percents.append($0.percent)
        }
    }

    private func reported() -> [Int?] { queue.sync { percents } }

    private func charged(_ percentage: Double) -> UPowerDisplayDevice { UPowerDisplayDevice(isPresent: true, percentage: percentage) }

    private func answer(_ device: UPowerDisplayDevice?) -> [Int?] {
        XCTAssertEqual(bus.replies.count, 1)
        bus.replies.popLast()?(device)
        return reported()
    }

    private func reports(of device: UPowerDisplayDevice) -> [Int?] {
        observe()
        return answer(device)
    }

    func testAPresentBatteryHasALevel() {
        for (percentage, percent) in [(0.4, 1), (15, 15), (37.4285, 38), (39.49999999999999, 40), (100, 100)] as [(Double, Int)] {
            XCTAssertEqual(reports(of: charged(percentage)), [percent], "\(percentage)")
        }
    }

    func testTwoFullBatteriesAreFullDespiteTheRoundingError() {
        let energy = 41.72 + 58.29, percentage = 100 * energy / energy
        XCTAssertGreaterThan(percentage, 100)
        XCTAssertEqual(reports(of: charged(percentage)), [100])
        XCTAssertEqual(reports(of: charged(20.000000000000004)), [20])
    }

    func testAComputerWithoutABatteryReportsThat() {
        XCTAssertEqual(reports(of: takenOut), [nil])
        XCTAssertEqual(reports(of: UPowerDisplayDevice(isPresent: false, percentage: 15)), [nil])
    }

    func testAnUnreadableBatteryIsNoReading() {
        for percentage in [0, -1, 100.5, 204.351, .nan, .infinity, -.infinity] {
            XCTAssertEqual(reports(of: charged(percentage)), [], "\(percentage)")
        }
        XCTAssertEqual(reports(of: charged(15)), [15])
        for percentage in [0, .nan] {
            bus.changed?()
            XCTAssertEqual(answer(charged(percentage)), [15], "\(percentage)")
        }
    }

    func testUPowerIsReadWhenItAppears() {
        XCTAssertEqual(answer(nil), [])
        bus.started?()
        XCTAssertEqual(answer(charged(15)), [15])
    }

    func testARestartedUPowerIsReadAgainAndTheLevelStaysUntilThen() {
        XCTAssertEqual(answer(charged(15)), [15])
        bus.changed?()
        XCTAssertEqual(answer(nil), [15])
        bus.started?()
        XCTAssertEqual(answer(charged(15)), [15])
        bus.started?()
        XCTAssertEqual(answer(charged(60)), [15, 60])
        bus.started?()
        XCTAssertEqual(answer(takenOut), [15, 60, nil])
    }

    func testABatteryThatIsTakenOutAndPutBackIsFollowed() {
        XCTAssertEqual(answer(charged(15)), [15])
        bus.changed?()
        XCTAssertEqual(answer(takenOut), [15, nil])
        bus.changed?()
        XCTAssertEqual(answer(charged(16)), [15, nil, 16])
    }

    func testAnAnswerToAnOlderQuestionIsIgnored() {
        bus.changed?()
        XCTAssertEqual(bus.replies.count, 2)
        bus.replies[1](charged(50))
        bus.replies[0](charged(20))
        XCTAssertEqual(reported(), [50])
    }

    func testALevelThatFlipsBetweenTwoPercentsIsReportedOnce() {
        for percentage in [20.9, 20, 20.1, 19.9, 20.4, 21] {
            _ = answer(charged(percentage))
            bus.changed?()
        }
        XCTAssertEqual(reported(), [21, 20])
        XCTAssertEqual(answer(charged(21.3)), [21, 20, 22])
    }

    func testCancellingStopsListening() {
        observation?.cancel()
        XCTAssertNil(bus.changed)
        XCTAssertNil(bus.started)
        XCTAssertEqual(answer(charged(15)), [])
    }

    func testSystemBatteriesWithoutUPower() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        func supply(_ name: String, _ fields: String...) throws {
            let directory = root.appendingPathComponent(name)
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            let text = fields.map { "POWER_SUPPLY_" + $0 }.joined(separator: "\n")
            try Data(text.utf8).write(to: directory.appendingPathComponent("uevent"))
        }
        XCTAssertNil(LinuxPower.battery(in: root))
        defer { try? files.removeItem(at: root) }
        try supply("AC", "TYPE=Mains")
        try supply("mouse", "TYPE=Battery", "SCOPE=Device", "CAPACITY=10")
        try supply("BAT1", "TYPE=Battery", "PRESENT=0")
        XCTAssertEqual(LinuxPower.battery(in: root), .absent)
        try supply("BAT0", "TYPE=Battery", "CAPACITY=80", "ENERGY_NOW=32000000", "ENERGY_FULL=40000000")
        XCTAssertEqual(LinuxPower.battery(in: root)?.percent, 80)
        try supply("BAT1", "TYPE=Battery", "CHARGE_NOW=200000", "CHARGE_FULL=1000000", "VOLTAGE_MIN_DESIGN=10000000")
        XCTAssertEqual(LinuxPower.battery(in: root)?.percent, 68)
        try supply("BAT0", "TYPE=Battery", "ENERGY_NOW=30000000", "ENERGY_FULL=40000000", "ENERGY_EMPTY=10000000",
                   "ENERGY_FULL_DESIGN=50000000", "ENERGY_EMPTY_DESIGN=5000000")
        XCTAssertEqual(LinuxPower.battery(in: root)?.percent, 55)
        try supply("BAT1", "TYPE=Battery", "CHARGE_NOW=100000", "CHARGE_FULL_DESIGN=1200000",
                   "CHARGE_EMPTY_DESIGN=200000", "VOLTAGE_MIN_DESIGN=10000000")
        XCTAssertEqual(LinuxPower.battery(in: root)?.percent, 50)
        try supply("BAT1", "TYPE=Battery", "PRESENT=0")
        try supply("BAT0", "TYPE=Battery", "ENERGY_NOW=30000000", "ENERGY_FULL_DESIGN=50000000")
        XCTAssertEqual(LinuxPower.battery(in: root)?.percent, 60)
        try supply("BAT1", "TYPE=Battery", "PRESENT=1")
        XCTAssertNil(LinuxPower.battery(in: root))
    }
}
