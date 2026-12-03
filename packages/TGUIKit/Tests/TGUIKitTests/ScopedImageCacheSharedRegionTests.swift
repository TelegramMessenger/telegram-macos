import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

private final class RegionClock {
    var now: CFAbsoluteTime = 1000
}

private func emojiImage(side: Int, seed: UInt32) -> CGImage {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    let words = context.data!.assumingMemoryBound(to: UInt32.self)
    for index in 0 ..< side * side {
        words[index] = 0xff000000 | ((seed &* 2654435761 &+ UInt32(index) &* 40503) & 0x00ffffff)
    }
    return context.makeImage()!
}

private func pixels(_ image: CGImage) -> Data {
    return Data(image.dataProvider!.data! as Data).prefix(image.bytesPerRow * image.height)
}

final class ScopedImageCacheSharedRegionTests: XCTestCase {
    private func filledCache(count: Int, side: Int, clock: RegionClock) -> (ScopedImageCache, [Data]) {
        let cache = ScopedImageCache(countLimit: 10000, byteLimit: 8 << 20, idleTimeout: 600, closedScopeGrace: 15, volatileAfter: 30, clock: { clock.now })
        var originals: [Data] = []
        for key in 0 ..< count {
            autoreleasepool {
                let image = emojiImage(side: side, seed: UInt32(key + 1))
                originals.append(pixels(image))
                cache.setImage(image, sampleBuffer: nil, forKey: key)
            }
        }
        return (cache, originals)
    }

    func testIdleSmallEntriesSharePurgeableRegionsAndComeBackIdentical() {
        let clock = RegionClock()
        let (cache, originals) = filledCache(count: 120, side: 36, clock: clock)
        let entryCost = 36 * 4 * 36
        XCTAssertLessThan(entryCost, ScopedImageCache.volatileMinimumCost)
        XCTAssertEqual(cache.residentCost, 120 * entryCost)
        clock.now += 20
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 0)
        clock.now += 20
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 120)
        XCTAssertEqual(cache.residentCost, 0)
        XCTAssertEqual(cache.residentCount, 0)
        let regions = cache.volatileRegionCount
        XCTAssertGreaterThan(regions, 0)
        XCTAssertLessThanOrEqual(regions, (120 * entryCost) / PurgeableImageStore.sharedRegionLimit + 1)
        XCTAssertTrue(cache.isVolatile(forKey: 0))
        XCTAssertTrue(cache.isVolatile(forKey: 119))
        for key in 0 ..< 120 {
            guard let restored = cache.image(forKey: key)?.0 else {
                XCTFail("entry \(key) missing after its region went volatile")
                continue
            }
            XCTAssertEqual(restored.width, 36)
            XCTAssertEqual(pixels(restored), originals[key])
            if key < 119 {
                XCTAssertTrue(cache.isVolatile(forKey: key + 1))
            }
        }
        XCTAssertEqual(cache.volatileCount, 0)
        XCTAssertEqual(cache.volatileRegionCount, 0)
        XCTAssertEqual(cache.residentCost, 120 * entryCost)
    }

    func testRestoredSmallEntryCanGoVolatileAgain() {
        let clock = RegionClock()
        let (cache, originals) = filledCache(count: 10, side: 32, clock: clock)
        clock.now += 60
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 10)
        XCTAssertEqual(cache.volatileRegionCount, 1)
        autoreleasepool {
            XCTAssertEqual(cache.image(forKey: 3).map { pixels($0.0) }, originals[3])
        }
        XCTAssertEqual(cache.volatileCount, 9)
        clock.now += 60
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 10)
        XCTAssertEqual(cache.volatileRegionCount, 2)
        XCTAssertEqual(cache.image(forKey: 3).map { pixels($0.0) }, originals[3])
        XCTAssertEqual(cache.image(forKey: 4).map { pixels($0.0) }, originals[4])
    }

    func testHeldSmallImageStaysResident() {
        let clock = RegionClock()
        let (cache, _) = filledCache(count: 4, side: 30, clock: clock)
        let held = cache.image(forKey: 2)?.0
        XCTAssertNotNil(held)
        clock.now += 60
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 3)
        XCTAssertFalse(cache.isVolatile(forKey: 2))
        XCTAssertTrue(cache.image(forKey: 2)?.0 === held)
    }

    func testPurgedSharedRegionMakesEveryMemberAMiss() {
        let clock = RegionClock()
        let (cache, _) = filledCache(count: 8, side: 32, clock: clock)
        clock.now += 60
        cache.sweep()
        XCTAssertEqual(cache.volatileRegionCount, 1)
        cache.simulatePurge(forKey: 0)
        XCTAssertNil(cache.image(forKey: 5))
        cache.sweep()
        XCTAssertEqual(cache.count, 0)
        cache.setImage(emojiImage(side: 32, seed: 77), sampleBuffer: nil, forKey: 5)
        XCTAssertEqual(cache.image(forKey: 5)?.0.width, 32)
    }

    func testUnusedReleaseStillFreesResidentSmallEntries() {
        let clock = RegionClock()
        let (cache, _) = filledCache(count: 6, side: 32, clock: clock)
        XCTAssertEqual(cache.removeUnused(), 6 * 32 * 4 * 32)
        XCTAssertEqual(cache.count, 0)
    }
}
