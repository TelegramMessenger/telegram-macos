@testable import PlatformMac
import XCTest

final class MacMemoryPressureTests: XCTestCase {
    func testEventsHaveTheLevelOfTheSystem() {
        XCTAssertEqual(MacMemoryPressure.level(of: .warning), .warning)
        XCTAssertEqual(MacMemoryPressure.level(of: .critical), .critical)
        XCTAssertEqual(MacMemoryPressure.level(of: [.warning, .critical]), .critical)
    }

    func testAnObservationListensUntilItIsCancelled() {
        var isAlive: (() -> Bool)?
        let provider = MacMemoryPressure { queue in
            let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: queue)
            isAlive = { !source.isCancelled }
            return source
        }
        let observation = provider.observe(on: .main) { _ in }
        XCTAssertEqual(isAlive?(), true)
        observation.cancel()
        XCTAssertEqual(isAlive?(), false)
    }

    func testTheAppListensToTheSystem() {
        XCTAssertTrue(MacPlatform().memoryPressure is MacMemoryPressure)
    }
}
