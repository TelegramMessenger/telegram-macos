import Foundation
import PlatformLinux
import XCTest

final class LinuxProcessUsageTests: XCTestCase {
    private var files: [String: String] = [:]
    private lazy var usage = LinuxProcessUsage(readFile: { [unowned self] in self.files[$0].map { Data($0.utf8) } }, ticksPerSecond: 100)

    func testProcessorTimeAddsUserAndSystemTicks() {
        files["/proc/self/stat"] = "42 (Telegram) S 1 42 42 0 -1 4194304 900 0 3 0 1250 250 7 8 20 0 12 0 99 1000 200\n"
        XCTAssertEqual(usage.cpuSeconds, 15)
    }

    func testProcessorTimeUsesTheKernelTickRate() {
        files["/proc/self/stat"] = "42 (Telegram) S 1 42 42 0 -1 4194304 900 0 3 0 1250 250 7 8 20 0 12 0 99 1000 200\n"
        let usage = LinuxProcessUsage(readFile: { [unowned self] in self.files[$0].map { Data($0.utf8) } }, ticksPerSecond: 250)
        XCTAssertEqual(usage.cpuSeconds, 6)
    }

    func testAProcessNameWithSpacesAndBracketsDoesNotShiftTheFields() {
        files["/proc/self/stat"] = "42 (a) b (c) S 1 42 42 0 -1 4194304 900 0 3 0 100 50 7 8 20 0 12 0 99 1000 200\n"
        XCTAssertEqual(usage.cpuSeconds, 1.5)
    }

    func testMemoryCountsAnonymousAndSwappedPages() {
        files["/proc/self/status"] = "Name:\tTelegram\nVmRSS:\t  9000 kB\nRssAnon:\t  2000 kB\nRssFile:\t  7000 kB\nVmSwap:\t    48 kB\n"
        XCTAssertEqual(usage.memoryBytes, 2048 * 1024)
    }

    func testAnOldKernelReportsAllResidentPages() {
        files["/proc/self/status"] = "Name:\tTelegram\nVmRSS:\t  9000 kB\n"
        XCTAssertEqual(usage.memoryBytes, 9000 * 1024)
    }

    func testMissingAndBrokenFilesGiveNoValue() {
        XCTAssertNil(usage.cpuSeconds)
        XCTAssertNil(usage.memoryBytes)
        files["/proc/self/stat"] = "42 (Telegram) S 1 42"
        files["/proc/self/status"] = "RssAnon:\t-1 kB\nVmSwap:\t10 kB\n"
        XCTAssertNil(usage.cpuSeconds)
        XCTAssertNil(usage.memoryBytes)
        files["/proc/self/status"] = "RssAnon:\t\(Int.max) kB\nVmSwap:\t10 kB\n"
        XCTAssertNil(usage.memoryBytes)
    }

    #if os(Linux)
    func testTheKernelReportsThisProcess() throws {
        let usage = LinuxProcessUsage()
        XCTAssertGreaterThan(try XCTUnwrap(usage.memoryBytes), 1 << 20)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(usage.cpuSeconds), 0)
    }
    #endif
}
