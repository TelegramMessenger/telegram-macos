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
    private var tick: (() -> Void)?
    private var systemReads = 0
    private var systemBattery: PlatformBattery?
    private var time: TimeInterval = 0
    private let takenOut = UPowerDisplayDevice(isPresent: false, percentage: 0)

    override func setUp() { observe() }

    private func observe(readSystemBattery: LinuxPower.SystemBatteryRead? = nil, useBus: Bool = true) {
        observation = nil
        tick = nil
        bus.replies = []
        percents = []
        systemReads = 0
        systemBattery = nil
        time = 0
        let power = LinuxPower(bus: useBus ? bus : nil, readSystemBattery: { [unowned self] reply in
            self.systemReads += 1
            if let readSystemBattery { readSystemBattery(reply) } else { reply(self.systemBattery) }
        }, clock: { [unowned self] in self.time }, schedule: { [unowned self] action in
            self.tick = action
            return PlatformBlockObservation { [weak self] in self?.tick = nil }
        })
        observation = power.observeBattery(on: queue) { [unowned self] in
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

    func testMissingUPowerUsesTheSystemBatteryAndPollsForChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let supply = root.appendingPathComponent("BAT0")
        try FileManager.default.createDirectory(at: supply, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func setCapacity(_ capacity: Int) throws {
            let reading = "POWER_SUPPLY_TYPE=Battery\nPOWER_SUPPLY_CAPACITY=\(capacity)\n"
            try Data(reading.utf8).write(to: supply.appendingPathComponent("uevent"))
        }
        try setCapacity(65)
        observe(readSystemBattery: { $0(LinuxPower.battery(in: root)) })
        XCTAssertEqual(answer(nil), [])
        XCTAssertEqual(systemReads, 0)
        time = 30
        XCTAssertNotNil(tick)
        tick?()
        XCTAssertEqual(answer(nil), [65])
        XCTAssertEqual(systemReads, 1)
        try setCapacity(50)
        time = 60
        tick?()
        XCTAssertEqual(answer(nil), [65, 50])
        XCTAssertEqual(systemReads, 2)
    }

    func testUPowerTakesPrecedenceAndLossRestoresTheSystemBattery() {
        systemBattery = PlatformBattery(percent: 65)
        XCTAssertEqual(answer(nil), [])
        time = 30
        tick?()
        XCTAssertEqual(answer(nil), [65])
        bus.started?()
        XCTAssertEqual(answer(charged(80)), [65, 80])
        XCTAssertEqual(systemReads, 1)
        time = 60
        tick?()
        XCTAssertEqual(answer(charged(80)), [65, 80])
        XCTAssertEqual(systemReads, 1)
        systemBattery = PlatformBattery(percent: 50)
        bus.changed?()
        XCTAssertEqual(answer(nil), [65, 80])
        time = 90
        tick?()
        XCTAssertEqual(answer(nil), [65, 80, 50])
        XCTAssertEqual(systemReads, 2)
        systemBattery = nil
        time = 120
        tick?()
        XCTAssertEqual(answer(nil), [65, 80, 50])
        bus.started?()
        XCTAssertEqual(answer(takenOut), [65, 80, 50, nil])
        XCTAssertEqual(systemReads, 3)
    }

    func testTransientUPowerInvalidationDoesNotReportTheSystemBattery() {
        systemBattery = PlatformBattery(percent: 10)
        XCTAssertEqual(answer(charged(80)), [80])
        bus.changed?()
        XCTAssertEqual(answer(nil), [80])
        time = 1
        tick?()
        XCTAssertEqual(answer(nil), [80])
        XCTAssertEqual(systemReads, 0)
        time = 2
        bus.started?()
        XCTAssertEqual(answer(charged(79)), [80, 79])
        time = 31
        tick?()
        XCTAssertEqual(answer(charged(79)), [80, 79])
        XCTAssertEqual(systemReads, 0)
    }

    func testAnOlderUnknownReplyCannotStartTheFallbackGrace() {
        systemBattery = PlatformBattery(percent: 10)
        bus.changed?()
        XCTAssertEqual(bus.replies.count, 2)
        guard bus.replies.count == 2 else { return }
        bus.replies[1](charged(80))
        bus.replies[0](nil)
        bus.replies = []
        XCTAssertEqual(reported(), [80])
        time = 30
        tick?()
        XCTAssertEqual(answer(nil), [80])
        XCTAssertEqual(systemReads, 0)
        time = 60
        tick?()
        XCTAssertEqual(answer(nil), [80, 10])
        XCTAssertEqual(systemReads, 1)
    }

    func testLateSystemReadingCannotReplaceARecoveredUPowerReading() {
        var pending: ((PlatformBattery?) -> Void)?
        observe(readSystemBattery: { pending = $0 })
        XCTAssertEqual(answer(nil), [])
        XCTAssertNil(pending)
        time = 30
        tick?()
        XCTAssertEqual(answer(nil), [])
        XCTAssertNotNil(pending)
        bus.started?()
        XCTAssertEqual(answer(charged(80)), [80])
        pending?(PlatformBattery(percent: 65))
        XCTAssertEqual(reported(), [80])
    }

    func testCancellingRejectsAnOutstandingSystemReading() {
        var pending: ((PlatformBattery?) -> Void)?
        observe(readSystemBattery: { pending = $0 })
        XCTAssertEqual(answer(nil), [])
        time = 30
        tick?()
        XCTAssertEqual(answer(nil), [])
        XCTAssertNotNil(pending)
        observation?.cancel()
        pending?(PlatformBattery(percent: 65))
        XCTAssertEqual(reported(), [])
        XCTAssertNil(tick)
        XCTAssertNil(bus.started)
        XCTAssertNil(bus.changed)
    }

    func testTheSystemBatteryIsStillReadWithoutABus() {
        observe(readSystemBattery: { $0(PlatformBattery(percent: 42)) }, useBus: false)
        XCTAssertEqual(reported(), [42])
        XCTAssertEqual(systemReads, 1)
        tick?()
        XCTAssertEqual(reported(), [42])
        XCTAssertEqual(systemReads, 2)
        observation?.cancel()
        XCTAssertNil(tick)
    }

    func testCancellingStopsListening() {
        observation?.cancel()
        XCTAssertNil(bus.changed)
        XCTAssertNil(bus.started)
        XCTAssertNil(tick)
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
        try supply("BAT1", "TYPE=Battery", "ENERGY_FULL=10000000", "CAPACITY=95",
                   "CHARGE_NOW=200000", "CHARGE_FULL=1000000", "VOLTAGE_MIN_DESIGN=10000000")
        XCTAssertEqual(LinuxPower.battery(in: root)?.percent, 68)
        try supply("BAT0", "TYPE=Battery", "CAPACITY=80", "ENERGY_FULL=40000000")
        XCTAssertEqual(LinuxPower.battery(in: root)?.percent, 68)
        try supply("BAT0", "TYPE=Battery", "CAPACITY=101", "ENERGY_FULL=40000000")
        XCTAssertNil(LinuxPower.battery(in: root))
        try supply("BAT0", "TYPE=Battery", "CAPACITY=80")
        XCTAssertNil(LinuxPower.battery(in: root))
        try supply("BAT0", "TYPE=Battery", "ENERGY_NOW=30000000", "ENERGY_FULL=40000000", "ENERGY_EMPTY=10000000",
                   "ENERGY_FULL_DESIGN=50000000", "ENERGY_EMPTY_DESIGN=5000000")
        XCTAssertEqual(LinuxPower.battery(in: root)?.percent, 55)
        try supply("BAT1", "TYPE=Battery", "CHARGE_NOW=100000", "CHARGE_FULL_DESIGN=1200000",
                   "CHARGE_EMPTY_DESIGN=200000", "VOLTAGE_MIN_DESIGN=10000000")
        XCTAssertEqual(LinuxPower.battery(in: root)?.percent, 50)
        try supply("BAT1", "TYPE=Battery", "CAPACITY=40", "CHARGE_FULL_DESIGN=1200000",
                   "CHARGE_EMPTY_DESIGN=200000", "VOLTAGE_MIN_DESIGN=10000000")
        XCTAssertEqual(LinuxPower.battery(in: root)?.percent, 60)
        try supply("BAT1", "TYPE=Battery", "PRESENT=0")
        try supply("BAT0", "TYPE=Battery", "ENERGY_NOW=30000000", "ENERGY_FULL_DESIGN=50000000")
        XCTAssertEqual(LinuxPower.battery(in: root)?.percent, 60)
        try supply("BAT1", "TYPE=Battery", "PRESENT=1")
        XCTAssertNil(LinuxPower.battery(in: root))
    }

    func testUnreadableOrUntypedSiblingDoesNotHideAReadableBattery() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        func supply(_ name: String, _ content: String?) throws {
            let directory = root.appendingPathComponent(name)
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            if let content {
                try Data(content.utf8).write(to: directory.appendingPathComponent("uevent"))
            }
        }
        try supply("unreadable", nil)
        XCTAssertNil(LinuxPower.battery(in: root))
        try supply("untyped", "POWER_SUPPLY_NAME=ucsi\n")
        XCTAssertNil(LinuxPower.battery(in: root))
        try supply("BAT0", "POWER_SUPPLY_TYPE=Battery\nPOWER_SUPPLY_CAPACITY=73\n")
        XCTAssertEqual(LinuxPower.battery(in: root)?.percent, 73)
    }
}
