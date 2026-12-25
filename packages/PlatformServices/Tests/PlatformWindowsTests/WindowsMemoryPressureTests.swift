import PlatformServices
import PlatformWindows
import XCTest

final class WindowsMemoryPressureTests: XCTestCase {
    private final class FakeSource: WindowsMemorySource {
        var status: WindowsMemoryStatus?
        var changed: (() -> Void)?

        var reads = 0
        func currentMemoryStatus() -> WindowsMemoryStatus? { reads += 1; return status }

        func observeLowMemory(_ handler: @escaping () -> Void) -> PlatformObservation {
            changed = handler
            return PlatformBlockObservation { [weak self] in self?.changed = nil }
        }
    }

    private let source = FakeSource()
    private let queue = DispatchQueue(label: "windows-memory")
    private var now: TimeInterval = 0
    private var poll: (() -> Void)?
    private var levels: [PlatformMemoryPressureLevel] = []
    private var observation: PlatformObservation?

    override func setUp() { observe() }

    private func observe() {
        observation = nil
        levels = []
        observation = WindowsMemoryPressure(source: source, clock: { [unowned self] in self.now }) { [unowned self] action in
            self.poll = action
            return PlatformBlockObservation { self.poll = nil }
        }.observe(on: queue) { [unowned self] in self.levels.append($0) }
    }

    private func reported() -> [PlatformMemoryPressureLevel] { queue.sync { levels } }

    private func read(_ status: WindowsMemoryStatus?) -> [PlatformMemoryPressureLevel] {
        source.status = status
        now += 10
        poll?()
        return reported()
    }

    private func memory(low: Bool = false, available: UInt64, of limit: UInt64 = 1000) -> WindowsMemoryStatus {
        WindowsMemoryStatus(isPhysicalMemoryLow: low, availableCommit: available, commitLimit: limit)
    }

    func testLittleMemoryHasALevel() {
        for (status, expected) in [
            (memory(available: 1000), []), (memory(available: 100), []), (memory(available: 99), [.warning]), (memory(available: 50), [.warning]),
            (memory(available: 49), [.critical]), (memory(available: 0), [.critical]), (memory(low: true, available: 1000), [.warning]), (memory(low: true, available: 10), [.critical]),
            (memory(available: 0, of: 0), []), (memory(available: 11, of: 10), []),
            (memory(available: .max / 11, of: .max), [.warning]), (memory(available: .max, of: .max), []),
        ] as [(WindowsMemoryStatus, [PlatformMemoryPressureLevel])] {
            observe()
            XCTAssertEqual(read(status), expected, "\(status)")
        }
    }

    func testAnImpossibleCommitLimitIsIgnored() {
        let low = memory(low: true, available: 0, of: 0)
        XCTAssertEqual(read(low), [.warning])
        for _ in 0 ..< 7 { XCTAssertEqual(read(memory(available: 11, of: 10)), [.warning]) }
        XCTAssertEqual(read(low), [.warning])
    }

    func testTheNotificationOfWindowsIsReadAtOnce() {
        source.status = memory(low: true, available: 500)
        source.changed?()
        XCTAssertEqual(reported(), [.warning])
    }

    func testALongShortageIsReportedOnceAndAnUnreadableStatusDoesNotEndIt() {
        for _ in 0 ..< 100 { XCTAssertEqual(read(memory(low: true, available: 500)), [.warning]) }
        for _ in 0 ..< 20 { XCTAssertEqual(read(nil), [.warning]) }
        XCTAssertEqual(read(memory(low: true, available: 500)), [.warning])
        for _ in 0 ..< 7 { XCTAssertEqual(read(memory(available: 500)), [.warning]) }
        XCTAssertEqual(read(memory(low: true, available: 500)), [.warning, .warning])
    }

    func testCancellingStopsListening() {
        let changed = source.changed, poll = self.poll
        observation?.cancel()
        XCTAssertNil(source.changed)
        XCTAssertNil(self.poll)
        source.status = memory(low: true, available: 0)
        changed?()
        poll?()
        XCTAssertEqual(source.reads, 0)
        XCTAssertEqual(reported(), [])
    }
}
