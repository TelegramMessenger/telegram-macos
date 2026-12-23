import PlatformServices
import XCTest
@testable import PlatformMac

final class MacProcessUsageTests: XCTestCase {
    func testTheFootprintAndProcessorTimeOfThisProcessAreRead() throws {
        let usage = MacProcessUsage()
        let memory = try XCTUnwrap(usage.memoryBytes)
        XCTAssertGreaterThan(memory, 1_000_000)
        XCTAssertLessThan(memory, 1 << 40)
        XCTAssertGreaterThan(try XCTUnwrap(usage.cpuSeconds), 0)
    }
}
