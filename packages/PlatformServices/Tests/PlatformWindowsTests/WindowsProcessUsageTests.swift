import PlatformWindows
import XCTest

final class WindowsProcessUsageTests: XCTestCase {
    func testKernelAndUserTimeBecomeSeconds() {
        let usage = WindowsProcessUsage(times: { (kernel: 5_000_000, user: 20_000_000) }, privateBytes: { 4096 })
        XCTAssertEqual(usage.cpuSeconds, 2.5)
        XCTAssertEqual(usage.memoryBytes, 4096)
    }

    func testAFailedCallGivesNoValue() {
        let usage = WindowsProcessUsage(times: { nil }, privateBytes: { nil })
        XCTAssertNil(usage.cpuSeconds)
        XCTAssertNil(usage.memoryBytes)
        XCTAssertNil(WindowsProcessUsage(times: { nil }, privateBytes: { .max }).memoryBytes)
    }
}
