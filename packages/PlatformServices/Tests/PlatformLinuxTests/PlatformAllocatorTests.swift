import PlatformLinux
import PlatformServices
import XCTest

final class PlatformAllocatorTests: XCTestCase {
    func testFreedMemoryGoesBackToTheSystem() throws {
        #if !os(Linux)
        throw XCTSkip("/proc is needed to read the memory of the process")
        #else
        func used() throws -> Int {
            try String(contentsOfFile: "/proc/self/status", encoding: .utf8).split(separator: "\n").map { $0.split(whereSeparator: \.isWhitespace) }
                .filter { ["RssAnon:", "VmSwap:"].contains($0[0]) }.reduce(0) { try $0 + XCTUnwrap(Int($1[1])) } * 1024
        }
        var blocks = (0 ..< 200_000).map { Array(repeating: UInt8(truncatingIfNeeded: $0), count: 1000) }
        let full = try used()
        let last = blocks.removeLast()
        blocks = []
        let freed = try used()
        _ = PlatformAllocator.releaseFreeMemory()
        let released = try used()
        print("allocator: \(full / 1_048_576) MB in use, \(freed / 1_048_576) MB after the blocks are freed, \(released / 1_048_576) MB after the release")
        XCTAssertGreaterThan(freed - released, 100_000_000)
        XCTAssertEqual(last.count, 1000)
        #endif
    }

    func testManyThreadsShareFewPoolsOfMemory() throws {
        #if !os(Linux)
        throw XCTSkip("only glibc keeps a pool of memory for each thread")
        #else
        guard ProcessInfo.processInfo.environment["FEW_POOLS"] != nil else {
            setenv("FEW_POOLS", "4", 1)
            let program = URL(fileURLWithPath: try FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe"))
            let alone = try Process.run(program, arguments: ["PlatformLinuxTests.PlatformAllocatorTests/testManyThreadsShareFewPoolsOfMemory"])
            alone.waitUntilExit()
            return XCTAssertEqual(alone.terminationStatus, 0)
        }
        PlatformAllocator.shareFewPools()
        let started = DispatchSemaphore(value: 0), end = DispatchSemaphore(value: 0)
        for _ in 0 ..< 40 {
            Thread.detachNewThread {
                withExtendedLifetime([UInt8](repeating: 1, count: 1000)) { _ = (started.signal(), end.wait()) }
            }
        }
        for _ in 0 ..< 40 { started.wait() }
        let areas = try String(contentsOfFile: "/proc/self/maps", encoding: .utf8).split(separator: "\n").map { $0.split { " -".contains($0) } }
        let ends = Set(areas.compactMap { UInt64($0[1], radix: 16) })
        let pools = areas.compactMap { UInt64($0[0], radix: 16) }.filter { $0 % (64 << 20) == 0 && ends.contains($0 + (64 << 20)) }
        for _ in 0 ..< 40 { end.signal() }
        XCTAssertLessThanOrEqual(pools.count, 4)
        #endif
    }
}
