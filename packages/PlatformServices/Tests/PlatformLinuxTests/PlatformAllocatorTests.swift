import PlatformLinux
import PlatformServices
import XCTest

final class PlatformAllocatorTests: XCTestCase {
    func testFreedMemoryGoesBackToTheSystem() throws {
        #if !os(Linux)
        throw XCTSkip("/proc is needed to read the memory of the process")
        #else
        let usage = LinuxProcessUsage()
        var blocks = (0 ..< 200_000).map { Array(repeating: UInt8(truncatingIfNeeded: $0), count: 1000) }
        let full = try XCTUnwrap(usage.memoryBytes)
        let last = blocks.removeLast()
        blocks = []
        let freed = try XCTUnwrap(usage.memoryBytes)
        _ = PlatformAllocator.releaseFreeMemory()
        let released = try XCTUnwrap(usage.memoryBytes)
        print("allocator: \(full / 1_048_576) MB in use, \(freed / 1_048_576) MB after the blocks are freed, \(released / 1_048_576) MB after the release")
        XCTAssertGreaterThan(freed - released, 100_000_000)
        XCTAssertEqual(last.count, 1000)
        #endif
    }
}
