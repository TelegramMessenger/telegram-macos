import XCTest
import AppKit
import Darwin
@testable import TGUIKit
@testable import LoomNative

private final class HeapRestoreClock {
    var now: CFAbsoluteTime = 1000
}

private func taggedImageRegions() -> (count: Int, nonVolatileBytes: Int) {
    var address: vm_address_t = 0
    var count = 0
    var bytes = 0
    while true {
        var size: vm_size_t = 0
        var depth: natural_t = 0
        var info = vm_region_submap_info_data_64_t()
        var infoCount = mach_msg_type_number_t(MemoryLayout<vm_region_submap_info_data_64_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: Int32.self, capacity: Int(infoCount)) {
                vm_region_recurse_64(mach_task_self_, &address, &size, &depth, $0, &infoCount)
            }
        }
        if result != KERN_SUCCESS {
            break
        }
        if info.user_tag == VM_MEMORY_CGIMAGE {
            var state: Int32 = 0
            if vm_purgable_control(mach_task_self_, address, VM_PURGABLE_GET_STATE, &state) == KERN_SUCCESS, state & VM_PURGABLE_STATE_MASK == VM_PURGABLE_NONVOLATILE {
                count += 1
                bytes += Int(size)
            }
        }
        address += size
    }
    return (count, bytes)
}

private func emojiSizedImage(side: Int, seed: UInt32) -> CGImage {
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    let pixels = context.data!.bindMemory(to: UInt32.self, capacity: side * side)
    var value = seed &* 2654435761
    for index in 0 ..< side * side {
        value = value &* 1103515245 &+ 12345
        pixels[index] = value | 0xff000000
    }
    return context.makeImage()!
}

private func bytes(of image: CGImage) -> Data {
    return image.dataProvider!.data! as Data
}

final class ScopedImageCacheHeapRestoreTests: XCTestCase {
    private var clock: HeapRestoreClock!

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        clock = HeapRestoreClock()
    }

    private func makeCache() -> ScopedImageCache {
        let clock = self.clock!
        return ScopedImageCache(countLimit: 10000, byteLimit: 512 * 1024 * 1024, idleTimeout: 600, closedScopeGrace: 15, volatileAfter: 30, sweepInterval: 3600, clock: { clock.now })
    }

    func testSmallRestoredImagesLeaveTheirPurgeableRegions() throws {
        let cache = makeCache()
        let count = 300
        let side = 72
        var expected: [Data] = []
        autoreleasepool {
            for key in 0 ..< count {
                let image = emojiSizedImage(side: side, seed: UInt32(key))
                expected.append(bytes(of: image))
                cache.setImage(image, sampleBuffer: nil, forKey: key)
            }
        }
        let imageCost = cache.cost
        clock.now += 31
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, count)
        let baseline = taggedImageRegions()

        var held: [CGImage] = []
        for key in 0 ..< count {
            held.append(try XCTUnwrap(cache.image(forKey: key)).0)
        }
        let restored = taggedImageRegions()
        print("[heap-restore] \(count) restored \(side)x\(side) images: non-volatile CG Image regions \(baseline.count) -> \(restored.count) (\(restored.nonVolatileBytes - baseline.nonVolatileBytes) bytes), cache cost \(cache.cost) for \(imageCost) bytes of pixels")
        XCTAssertEqual(restored.count, baseline.count)
        XCTAssertEqual(cache.cost, imageCost)
        XCTAssertEqual(cache.volatileCount, 0)
        for key in 0 ..< count {
            XCTAssertEqual(bytes(of: held[key]), expected[key])
            XCTAssertTrue(try XCTUnwrap(cache.image(forKey: key)).0 === held[key])
        }

        held.removeAll()
        clock.now += 31
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, count)
        for key in 0 ..< count {
            XCTAssertEqual(bytes(of: try XCTUnwrap(cache.image(forKey: key)).0), expected[key])
        }
    }

    func testLargeRestoredImagesStayPinnedAndCountTheirPages() throws {
        let cache = makeCache()
        let side = 200
        autoreleasepool {
            cache.setImage(emojiSizedImage(side: side, seed: 9), sampleBuffer: nil, forKey: 1)
        }
        let imageCost = cache.cost
        clock.now += 31
        cache.sweep()
        XCTAssertTrue(cache.isVolatile(forKey: 1))
        let image = try XCTUnwrap(cache.image(forKey: 1)).0
        let pageMask = Int(vm_page_size) - 1
        XCTAssertEqual(cache.cost, (imageCost + pageMask) & ~pageMask)
        XCTAssertFalse(cache.isVolatile(forKey: 1))
        _ = image
    }

    func testRestoreTimingPinnedVersusHeap() throws {
        let side = 72
        let rounds = 2000
        let image = emojiSizedImage(side: side, seed: 1)
        let stores = (0 ..< rounds).map { _ in PurgeableImageStore(copying: image)! }
        var released = (0 ..< rounds).map { _ in PurgeableImageStore(copying: image)! }
        XCTAssertTrue(stores[0].restoresToHeap)

        var pinned: [CGImage] = []
        pinned.reserveCapacity(rounds)
        let pinnedStart = CFAbsoluteTimeGetCurrent()
        for store in stores {
            pinned.append(store.makeImage()!)
        }
        let pinnedTime = CFAbsoluteTimeGetCurrent() - pinnedStart

        var heap: [CGImage] = []
        heap.reserveCapacity(rounds)
        let heapStart = CFAbsoluteTimeGetCurrent()
        for index in 0 ..< rounds {
            heap.append(released[index].makeHeapImage()!)
        }
        let heapCopyTime = CFAbsoluteTimeGetCurrent() - heapStart
        let releaseStart = CFAbsoluteTimeGetCurrent()
        released.removeAll()
        let releaseTime = CFAbsoluteTimeGetCurrent() - releaseStart

        let pinnedReleaseStart = CFAbsoluteTimeGetCurrent()
        pinned.removeAll()
        let pinnedReleaseTime = CFAbsoluteTimeGetCurrent() - pinnedReleaseStart

        let perRestore: (Double) -> String = { String(format: "%.2f us", $0 / Double(rounds) * 1_000_000) }
        print("[heap-restore] restore \(side)x\(side): pinned \(perRestore(pinnedTime)) (+ \(perRestore(pinnedReleaseTime)) to re-volatile on release), heap copy \(perRestore(heapCopyTime)) + \(perRestore(releaseTime)) region release")

        let drawStart = CFAbsoluteTimeGetCurrent()
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        for image in heap {
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        print("[heap-restore] draw of a heap-restored image \(perRestore(CFAbsoluteTimeGetCurrent() - drawStart))")
    }
}
