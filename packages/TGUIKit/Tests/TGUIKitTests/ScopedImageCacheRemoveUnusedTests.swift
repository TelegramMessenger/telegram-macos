import XCTest
import AppKit
import Darwin
@testable import TGUIKit
@testable import LoomNative

private final class UnusedClock {
    var now: CFAbsoluteTime = 1000
}

private func image(width: Int, height: Int, seed: UInt32) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    let words = context.data!.assumingMemoryBound(to: UInt32.self)
    for index in 0 ..< width * height {
        words[index] = 0xff000000 | ((seed &* 2654435761 &+ UInt32(index) &* 40503) & 0x00ffffff)
    }
    return context.makeImage()!
}

final class ScopedImageCacheRemoveUnusedTests: XCTestCase {
    func testRemovesSmallUnheldImagesAndKeepsVolatileOnes() {
        let clock = UnusedClock()
        let cache = ScopedImageCache(countLimit: 100, byteLimit: 100 << 20, idleTimeout: 3600, closedScopeGrace: 15, volatileAfter: 30, clock: { clock.now })
        var held: CGImage? = image(width: 64, height: 64, seed: 1)
        cache.setImage(held!, sampleBuffer: nil, forKey: 1)
        cache.setImage(image(width: 64, height: 64, seed: 2), sampleBuffer: nil, forKey: 2)
        cache.setImage(image(width: 64, height: 64, seed: 3), sampleBuffer: nil, forKey: 3)
        clock.now += 60
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 2)
        cache.setImage(image(width: 16, height: 16, seed: 4), sampleBuffer: nil, forKey: 4)
        XCTAssertEqual(cache.count, 4)

        XCTAssertEqual(cache.removeUnused(), 16 * 4 * 16)

        XCTAssertEqual(cache.count, 3)
        XCTAssertEqual(cache.volatileCount, 2)
        XCTAssertTrue(cache.image(forKey: 1)?.0 === held)
        XCTAssertNil(cache.image(forKey: 4))
        XCTAssertEqual(cache.image(forKey: 2)?.0.width, 64)
        XCTAssertTrue(cache.isSweeping)

        held = nil
        cache.removeUnused()
        XCTAssertEqual(cache.count, 3)
        XCTAssertEqual(cache.volatileCount, 3)
    }

    func testRecentlyUsedLargeImagesGoVolatileInsteadOfAway() {
        let cache = ScopedImageCache(countLimit: 100, byteLimit: 100 << 20, idleTimeout: 3600, closedScopeGrace: 15, volatileAfter: 30)
        var pixels = Data()
        autoreleasepool {
            let original = image(width: 96, height: 96, seed: 9)
            pixels = Data(original.dataProvider!.data! as Data)
            cache.setImage(original, sampleBuffer: nil, forKey: 1)
        }
        XCTAssertEqual(cache.removeUnused(), 0)
        XCTAssertEqual(cache.count, 1)
        XCTAssertTrue(cache.isVolatile(forKey: 1))
        let restored = cache.image(forKey: 1)!.0
        XCTAssertEqual(Data(restored.dataProvider!.data! as Data).prefix(96 * 4 * 96), pixels.prefix(96 * 4 * 96))
    }

    func testCachesWithoutVolatileStorageDropUnheldImages() {
        let cache = ScopedImageCache(countLimit: 100, byteLimit: 100 << 20, idleTimeout: 3600, closedScopeGrace: 15)
        cache.setImage(image(width: 96, height: 96, seed: 9), sampleBuffer: nil, forKey: 1)
        XCTAssertEqual(cache.removeUnused(), 96 * 4 * 96)
        XCTAssertEqual(cache.count, 0)
        XCTAssertFalse(cache.isSweeping)
    }

    func testAnImageReturnedByAReadIsKeptWhileTheCallerHoldsIt() {
        let cache = ScopedImageCache(countLimit: 100, byteLimit: 100 << 20, idleTimeout: 3600, closedScopeGrace: 15)
        cache.setImage(image(width: 32, height: 32, seed: 1), sampleBuffer: nil, forKey: 1)
        let shown = cache.image(forKey: 1)?.0
        XCTAssertNotNil(shown)
        cache.removeUnused()
        XCTAssertTrue(cache.image(forKey: 1)?.0 === shown)
        withExtendedLifetime(shown) {}
    }

    func testRemoveUnusedFromAllReachesEveryLiveCache() {
        let first = ScopedImageCache(countLimit: 100, byteLimit: 100 << 20, idleTimeout: 3600, closedScopeGrace: 15)
        let second = ScopedImageCache(countLimit: 100, byteLimit: 100 << 20, idleTimeout: 3600, closedScopeGrace: 15)
        first.setImage(image(width: 8, height: 8, seed: 1), sampleBuffer: nil, forKey: 1)
        second.setImage(image(width: 8, height: 8, seed: 2), sampleBuffer: nil, forKey: 1)
        XCTAssertGreaterThanOrEqual(ScopedImageCache.removeUnusedFromAll(), 2 * 8 * 4 * 8)
        XCTAssertEqual(first.count, 0)
        XCTAssertEqual(second.count, 0)
    }

    func testIdleEmojiSizedEntriesAreFreedAndTheCallIsCheap() {
        let cache = ScopedImageCache(countLimit: 10000, byteLimit: 8 << 20, idleTimeout: 600, closedScopeGrace: 15, volatileAfter: 30)
        let freed = FreedBytes()
        var stored = 0
        for key in 0 ..< 2000 {
            autoreleasepool {
                let image = trackedImage(width: 32, height: 32, freed: freed)
                stored += image.bytesPerRow * image.height
                cache.setImage(image, sampleBuffer: nil, forKey: key)
            }
        }
        cache.sweep()
        XCTAssertEqual(cache.count, 2000)
        XCTAssertEqual(cache.volatileCount, 0)
        XCTAssertEqual(freed.value, 0)
        let start = CFAbsoluteTimeGetCurrent()
        cache.removeUnused()
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        print("ScopedImageCache 2000 x 32x32 (below the volatile minimum): \(stored >> 10) KB held, \(freed.value >> 10) KB freed by removeUnused in \(String(format: "%.2f", elapsed * 1000)) ms")
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(freed.value, stored)
        XCTAssertLessThan(elapsed, 0.05)
    }
}

private final class FreedBytes {
    private let lock = NSLock()
    private var bytes = 0
    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return bytes
    }
    func add(_ count: Int) {
        lock.lock()
        bytes += count
        lock.unlock()
    }
}

private func trackedImage(width: Int, height: Int, freed: FreedBytes) -> CGImage {
    let length = width * height * 4
    let bytes = malloc(length)!
    memset(bytes, 0x40, length)
    let info = Unmanaged.passRetained(freed).toOpaque()
    let provider = CGDataProvider(dataInfo: info, data: bytes, size: length, releaseData: { info, data, size in
        let freed = Unmanaged<FreedBytes>.fromOpaque(info!).takeRetainedValue()
        freed.add(size)
        free(UnsafeMutableRawPointer(mutating: data))
    })!
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}
