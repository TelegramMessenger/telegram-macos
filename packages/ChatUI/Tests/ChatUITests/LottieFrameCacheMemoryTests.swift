import XCTest
import AppKit
import SwiftSignalKit
import Compression
@testable import LottiePlayer

final class LottieFrameCacheMemoryTests: XCTestCase {
    private var directory: String!

    override func setUpWithError() throws {
        directory = NSTemporaryDirectory() + "lottie-memory-\(UUID().uuidString)/"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: directory)
        super.tearDown()
    }

    private func mallocInUse() -> Int {
        var stats = malloc_statistics_t(); malloc_zone_statistics(nil, &stats); return stats.size_in_use
    }

    private func makeSupplyment(_ name: String, side: CGFloat) -> (LottieFileSupplyment, Int) {
        let animation = LottieAnimation(compressed: Data(), key: LottieAnimationEntryKey(key: .bundle("memtest-\(name)-\(UUID().uuidString)"), size: CGSize(width: side, height: side), backingScale: 2))
        let supplyment = LottieFileSupplyment(animation, bufferSize: animation.bufferSize, queue: Queue(), directory: directory)
        supplyment.initialize(fps: 30, startFrame: 0, endFrame: 2)
        return (supplyment, animation.bufferSize)
    }

    private func frame(_ seed: UInt8, size: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: size)
        for i in stride(from: 0, to: size, by: 4) { bytes[i] = seed; bytes[i + 1] = UInt8(truncatingIfNeeded: i / 4); bytes[i + 3] = 255 }
        return bytes
    }

    func testEncoderBufferReleasePoolIdleTrimAndReadBack() {
        let count = 40, scratch = compression_encode_scratch_buffer_size(COMPRESSION_LZFSE)
        for (tag, side, includeBuffer) in [("large", CGFloat(64), true), ("small", CGFloat(20), false)] {
            let before = mallocInUse()
            let supplyments = (0 ..< count).map { i -> (LottieFileSupplyment, Int) in
                let pair = makeSupplyment("\(tag)-\(i)", side: side)
                pair.0.addFrame(pixels: frame(UInt8(i), size: pair.1), frame: 0)
                return pair
            }
            for (s, _) in supplyments { _ = s.fps }
            let grown = mallocInUse() - before + (includeBuffer ? LottieFrameBufferPool.shared.pooled : 0)
            let budget = count * (scratch + (includeBuffer ? supplyments[0].1 : 0)) / 4
            XCTAssertLessThan(grown, budget, tag)
            let (first, size) = supplyments[0]
            first.markFinished(); _ = first.fps
            XCTAssertTrue(first.isFinished && first.readFrame(frame: 0) == frame(0, size: size))
            let second = frame(9, size: size)
            first.addFrame(pixels: second, frame: 1); _ = first.fps
            XCTAssertTrue(first.readFrame(frame: 1) == second && first.readFrame(frame: 0) == frame(0, size: size))
        }

        let pool = LottieFrameBufferPool(byteLimit: 1024 * 1024, idleTrim: 0.05), size = 64 * 64 * 4
        let buffers = (0 ..< 8).compactMap { _ in pool.take(size) }
        XCTAssertEqual(buffers.count, 8)
        for b in buffers { pool.give(b, size: size) }
        XCTAssertEqual(pool.pooled, 8 * LottieFrameBufferPool.length(size))
        let reused = pool.take(size)
        XCTAssertTrue(buffers.contains { $0 == reused })
        pool.give(reused!, size: size)
        let deadline = Date().addingTimeInterval(2)
        while pool.pooled > 0, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(pool.pooled, 0)
    }
}
