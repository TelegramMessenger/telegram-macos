import XCTest
import AppKit
import Darwin
import ImageIO
import SwiftSignalKit
@testable import TGUIKit
@testable import LoomNative

private final class VolatileClock {
    var now: CFAbsoluteTime = 1000
}

private func physFootprint() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    precondition(result == KERN_SUCCESS)
    return Int(info.phys_footprint)
}

private func vmCounters() -> (footprint: Int, internal: Int) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    precondition(result == KERN_SUCCESS)
    return (Int(info.phys_footprint), Int(info.internal))
}

private func vmBackedImage(width: Int, height: Int, seed: UInt32) -> CGImage {
    let bytesPerRow = width * 4
    let length = bytesPerRow * height
    var address: vm_address_t = 0
    precondition(vm_allocate(mach_task_self_, &address, vm_size_t(length), VM_FLAGS_ANYWHERE) == KERN_SUCCESS)
    let bytes = UnsafeMutableRawPointer(bitPattern: address)!
    memset(bytes, Int32(seed & 0x7f) + 1, length)
    let provider = CGDataProvider(dataInfo: nil, data: bytes, size: length, releaseData: { _, data, size in
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: data)), vm_size_t(size))
    })!
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
}

private func megabytes(_ value: Int) -> String {
    return String(format: "%.2f MB", Double(value) / 1048576)
}

private func filledImage(width: Int, height: Int, seed: UInt32) -> CGImage {
    let context = DrawingContext(size: CGSize(width: width, height: height), scale: 1, clear: false)
    let words = context.bytes.assumingMemoryBound(to: UInt32.self)
    let stride = context.bytesPerRow / 4
    for y in 0 ..< height {
        for x in 0 ..< width {
            let value = seed &* 2654435761 &+ UInt32(y * width + x) &* 40503
            words[y * stride + x] = 0xff000000 | (value & 0x00ffffff)
        }
    }
    return context.generateImage()!
}

private func pixelBytes(_ image: CGImage) -> Data {
    let data = image.dataProvider!.data! as Data
    return data.prefix(image.bytesPerRow * image.height)
}

private func rendered(_ image: CGImage) -> Data {
    let width = image.width
    let height = image.height
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return Data(bytes: context.data!, count: width * height * 4)
}

private func purgeAllVolatileMemory() {
    var state: Int32 = 0
    _ = vm_purgable_control(mach_task_self_, 0, VM_PURGABLE_PURGE_ALL, &state)
}

final class ScopedImageCacheVolatileTests: XCTestCase {
    private var clock: VolatileClock!

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        clock = VolatileClock()
    }

    override func tearDown() {
        clock = nil
        super.tearDown()
    }

    private func makeCache(countLimit: Int = 1000, byteLimit: Int = 512 * 1024 * 1024, volatileByteLimit: Int? = nil, idleTimeout: TimeInterval = 600, grace: TimeInterval = 15, volatileAfter: TimeInterval = 30) -> ScopedImageCache {
        let clock = self.clock!
        return ScopedImageCache(countLimit: countLimit, byteLimit: byteLimit, volatileByteLimit: volatileByteLimit, idleTimeout: idleTimeout, closedScopeGrace: grace, volatileAfter: volatileAfter, sweepInterval: 3600, clock: { clock.now })
    }

    private func insert(_ cache: ScopedImageCache, key: Int, width: Int = 128, height: Int = 128) -> Data {
        return autoreleasepool {
            let image = filledImage(width: width, height: height, seed: UInt32(key))
            cache.setImage(image, sampleBuffer: nil, forKey: key)
            return pixelBytes(image)
        }
    }

    func testIdleSolelyOwnedEntryBecomesVolatileAndComesBackIdentical() {
        let cache = makeCache()
        let expected = autoreleasepool { () -> (Data, Data) in
            let image = filledImage(width: 96, height: 80, seed: 7)
            cache.setImage(image, sampleBuffer: nil, forKey: 1)
            return (pixelBytes(image), rendered(image))
        }
        clock.now += 29
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 0)
        clock.now += 1
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 1)
        XCTAssertTrue(cache.isVolatile(forKey: 1))
        XCTAssertEqual(cache.count, 1)

        let restored = cache.image(forKey: 1)?.0
        XCTAssertNotNil(restored)
        XCTAssertFalse(cache.isVolatile(forKey: 1))
        XCTAssertEqual(cache.volatileCount, 0)
        if let restored {
            XCTAssertEqual(restored.width, 96)
            XCTAssertEqual(restored.height, 80)
            XCTAssertEqual(pixelBytes(restored), expected.0)
            XCTAssertEqual(rendered(restored), expected.1)
            XCTAssertTrue(cache.image(forKey: 1)?.0 === restored)
        }
    }

    func testRestoredImageKeepsItsFormat() throws {
        let cache = makeCache()
        let original = autoreleasepool { () -> (CGColorSpace?, CGBitmapInfo, Int, Bool, CGColorRenderingIntent) in
            let image = filledImage(width: 64, height: 64, seed: 3)
            cache.setImage(image, sampleBuffer: nil, forKey: 1)
            return (image.colorSpace, image.bitmapInfo, image.bytesPerRow, image.shouldInterpolate, image.renderingIntent)
        }
        clock.now += 31
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 1)
        let restored = try XCTUnwrap(cache.image(forKey: 1)).0
        XCTAssertTrue(CFEqual(restored.colorSpace, original.0))
        XCTAssertEqual(restored.bitmapInfo, original.1)
        XCTAssertEqual(restored.bytesPerRow, original.2)
        XCTAssertEqual(restored.shouldInterpolate, original.3)
        XCTAssertEqual(restored.renderingIntent, original.4)
        XCTAssertEqual(restored.bitsPerComponent, 8)
        XCTAssertEqual(restored.bitsPerPixel, 32)
    }

    func testImageHeldElsewhereIsNeverMadeVolatile() {
        let cache = makeCache()
        let held = filledImage(width: 64, height: 64, seed: 1)
        let heldBytes = pixelBytes(held)
        cache.setImage(held, sampleBuffer: nil, forKey: 1)
        let layer = CALayer()
        autoreleasepool {
            layer.contents = filledImage(width: 64, height: 64, seed: 2)
            cache.setImage(layer.contents as! CGImage, sampleBuffer: nil, forKey: 2)
        }
        clock.now += 120
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 0)
        XCTAssertTrue(cache.image(forKey: 1)?.0 === held)
        XCTAssertTrue(cache.image(forKey: 2)?.0 === (layer.contents as! CGImage))
        XCTAssertEqual(pixelBytes(held), heldBytes)

        layer.contents = nil
        clock.now += 31
        cache.sweep()
        XCTAssertFalse(cache.isVolatile(forKey: 1))
        XCTAssertTrue(cache.isVolatile(forKey: 2))
    }

    func testOnScreenLayerKeepsItsImageAndReleasingItAllowsVolatile() throws {
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 200, 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSView(frame: NSMakeRect(0, 0, 200, 200))
        view.wantsLayer = true
        window.contentView = view
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }
        let cache = makeCache()
        _ = insert(cache, key: 1)
        clock.now += 31
        cache.sweep()
        XCTAssertTrue(cache.isVolatile(forKey: 1))

        let layer = CALayer()
        layer.frame = CGRect(x: 0, y: 0, width: 64, height: 64)
        try autoreleasepool {
            layer.contents = try XCTUnwrap(cache.image(forKey: 1)).0
            view.layer?.addSublayer(layer)
            CATransaction.flush()
            window.displayIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertFalse(cache.isVolatile(forKey: 1))
        clock.now += 120
        cache.sweep()
        XCTAssertFalse(cache.isVolatile(forKey: 1), "an image a layer shows must keep its pixels")
        XCTAssertEqual(cache.volatileCount, 0)

        autoreleasepool {
            layer.removeFromSuperlayer()
            layer.contents = nil
            CATransaction.flush()
            window.displayIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        clock.now += 31
        cache.sweep()
        XCTAssertTrue(cache.isVolatile(forKey: 1), "after the layer lets go, the entry goes volatile again without a copy")
    }

    func testPinnedImageSurvivesPurgeAttemptsAndEviction() throws {
        let cache = makeCache()
        let expected = insert(cache, key: 1)
        clock.now += 31
        cache.sweep()
        let held = try XCTUnwrap(cache.image(forKey: 1)).0
        cache.simulatePurge(forKey: 1)
        if ProcessInfo.processInfo.environment["TG_PURGE_ALL"] == "1" {
            purgeAllVolatileMemory()
        }
        XCTAssertEqual(pixelBytes(held), expected)
        cache.removeImage(forKey: 1)
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(pixelBytes(held), expected)
        XCTAssertEqual(rendered(held).count, 128 * 128 * 4)
    }

    func testPurgedEntryIsAMissAndCanBeRefilled() throws {
        let cache = makeCache()
        _ = insert(cache, key: 1)
        let second = insert(cache, key: 2)
        clock.now += 31
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 2)
        let costBefore = cache.cost
        cache.simulatePurge(forKey: 1)

        XCTAssertNil(cache.image(forKey: 1))
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache.cost, costBefore / 2)
        XCTAssertEqual(pixelBytes(try XCTUnwrap(cache.image(forKey: 2)).0), second)

        let refilled = insert(cache, key: 1)
        XCTAssertEqual(pixelBytes(try XCTUnwrap(cache.image(forKey: 1)).0), refilled)
    }

    func testSweepDropsPurgedEntries() {
        let cache = makeCache()
        for key in 0 ..< 4 {
            _ = insert(cache, key: key)
        }
        clock.now += 31
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 4)
        cache.simulatePurge(forKey: 0)
        cache.simulatePurge(forKey: 2)
        cache.sweep()
        XCTAssertEqual(cache.count, 2)
        XCTAssertNil(cache.image(forKey: 0))
        XCTAssertNotNil(cache.image(forKey: 1))
        XCTAssertNil(cache.image(forKey: 2))
        XCTAssertNotNil(cache.image(forKey: 3))
    }

    func testSystemWidePurgeTurnsEveryVolatileHitIntoAMiss() throws {
        guard ProcessInfo.processInfo.environment["TG_PURGE_ALL"] == "1" else {
            throw XCTSkip("VM_PURGABLE_PURGE_ALL empties every process's volatile memory; set TG_PURGE_ALL=1 to run it")
        }
        let cache = makeCache()
        var expected: [Int: Data] = [:]
        for key in 0 ..< 16 {
            expected[key] = insert(cache, key: key)
        }
        clock.now += 31
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 16)
        let pinned = try XCTUnwrap(cache.image(forKey: 5)).0
        purgeAllVolatileMemory()
        for key in 0 ..< 16 where key != 5 {
            XCTAssertNil(cache.image(forKey: key), "key \(key)")
        }
        XCTAssertEqual(pixelBytes(pinned), expected[5])
        XCTAssertEqual(pixelBytes(try XCTUnwrap(cache.image(forKey: 5)).0), expected[5])
        XCTAssertEqual(cache.count, 1)
    }

    func testVolatileEntriesLeaveThePhysicalFootprint() throws {
        let cache = makeCache()
        let count = 48
        let side = 512
        try autoreleasepool {
            for key in 0 ..< count {
                cache.setImage(vmBackedImage(width: side, height: side, seed: UInt32(key)), sampleBuffer: nil, forKey: key)
            }
        }
        let bytes = cache.cost
        XCTAssertEqual(bytes, count * side * side * 4)
        let before = physFootprint()
        clock.now += 31
        cache.sweep()
        let after = physFootprint()
        XCTAssertEqual(cache.volatileCount, count)
        print("[volatile] footprint \(megabytes(before)) -> \(megabytes(after)), drop \(megabytes(before - after)) for \(megabytes(bytes)) of idle images")
        XCTAssertGreaterThan(before - after, bytes * 9 / 10)

        let restored = try (0 ..< count / 2).map { try XCTUnwrap(cache.image(forKey: $0)).0 }
        let pinnedFootprint = physFootprint()
        print("[volatile] after \(restored.count) hits \(megabytes(pinnedFootprint)), +\(megabytes(pinnedFootprint - after))")
        XCTAssertGreaterThan(pinnedFootprint - after, bytes / 2 * 9 / 10)
        XCTAssertLessThan(pinnedFootprint - after, bytes / 2 * 11 / 10)
        withExtendedLifetime(restored) {}
    }

    func testVolatileCopyOfAMallocBackedImageAddsNothingToTheFootprint() {
        let cache = makeCache()
        let count = 32
        let side = 512
        autoreleasepool {
            for key in 0 ..< count {
                _ = insert(cache, key: key, width: side, height: side)
            }
        }
        let before = vmCounters()
        clock.now += 31
        cache.sweep()
        let after = vmCounters()
        XCTAssertEqual(cache.volatileCount, count)
        print("[volatile] malloc-backed: footprint \(megabytes(before.footprint)) -> \(megabytes(after.footprint)), resident internal +\(megabytes(after.internal - before.internal)); the freed originals leave the footprint when the kernel trims malloc's deferred-reclaim buffer")
        XCTAssertLessThan(after.footprint - before.footprint, 2 * 1024 * 1024)
    }

    func testRestoredImagesGoVolatileAgainWithoutACopy() throws {
        let cache = makeCache()
        let count = 16
        let side = 512
        for key in 0 ..< count {
            _ = insert(cache, key: key, width: side, height: side)
        }
        clock.now += 31
        cache.sweep()
        try autoreleasepool {
            let restored = try (0 ..< count).map { try XCTUnwrap(cache.image(forKey: $0)).0 }
            XCTAssertEqual(restored.count, count)
        }
        XCTAssertEqual(cache.volatileCount, 0)
        let before = physFootprint()
        clock.now += 31
        cache.sweep()
        let after = physFootprint()
        XCTAssertEqual(cache.volatileCount, count)
        print("[volatile] second round drop \(megabytes(before - after)) for \(megabytes(cache.cost))")
        XCTAssertGreaterThan(before - after, cache.cost * 9 / 10)
    }

    func testOddFormatEntriesStayResidentAndSmallOnesGoVolatile() {
        let cache = makeCache()
        autoreleasepool {
            cache.setImage(filledImage(width: 16, height: 16, seed: 1), sampleBuffer: nil, forKey: 1)
            let gray = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            cache.setImage(gray.makeImage()!, sampleBuffer: nil, forKey: 2)
            let wide = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 16, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)!
            cache.setImage(wide.makeImage()!, sampleBuffer: nil, forKey: 3)
        }
        clock.now += 31
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 1)
        XCTAssertTrue(cache.isVolatile(forKey: 1))
        XCTAssertFalse(cache.isVolatile(forKey: 2))
        XCTAssertFalse(cache.isVolatile(forKey: 3))
        XCTAssertEqual(cache.count, 3)
        XCTAssertEqual(cache.image(forKey: 1)?.0.width, 16)
    }

    func testDisabledByDefault() {
        let clock = self.clock!
        let cache = ScopedImageCache(countLimit: 100, byteLimit: .max, idleTimeout: 600, closedScopeGrace: 15, sweepInterval: 3600, clock: { clock.now })
        _ = insert(cache, key: 1)
        clock.now += 500
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 0)
    }

    func testVolatileEntriesLeaveTheResidentBudgetAndKeepTheirOwnCapAndIdleExpiry() throws {
        let unit = 128 * 128 * 4
        let cache = makeCache(byteLimit: unit * 3, volatileByteLimit: unit * 4, idleTimeout: 300)
        var pixels: [Int: Data] = [:]
        for key in 0 ..< 3 {
            pixels[key] = insert(cache, key: key)
            clock.now += 1
        }
        clock.now += 31
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 3)
        XCTAssertEqual(cache.residentCost, 0)
        XCTAssertEqual(cache.cost, unit * 3)

        for key in 3 ..< 6 {
            pixels[key] = insert(cache, key: key)
            clock.now += 1
        }
        XCTAssertEqual(cache.count, 6)
        XCTAssertEqual(cache.residentCost, unit * 3)
        XCTAssertTrue(cache.isVolatile(forKey: 0))

        pixels[6] = insert(cache, key: 6)
        XCTAssertEqual(cache.count, 6)
        XCTAssertEqual(cache.residentCost, unit * 3)
        XCTAssertNil(cache.image(forKey: 3))
        XCTAssertTrue(cache.isVolatile(forKey: 0))

        clock.now += 31
        cache.sweep()
        XCTAssertEqual(cache.residentCost, 0)
        XCTAssertLessThanOrEqual(cache.cost, unit * 4)
        XCTAssertEqual(cache.count, 4)
        XCTAssertNil(cache.image(forKey: 0))
        XCTAssertNil(cache.image(forKey: 1))
        XCTAssertEqual(pixelBytes(try XCTUnwrap(cache.image(forKey: 2)).0), pixels[2])
        XCTAssertEqual(pixelBytes(try XCTUnwrap(cache.image(forKey: 6)).0), pixels[6])

        clock.now += 300
        cache.sweep()
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.cost, 0)
    }

    func testCountLimitAppliesToResidentEntriesOnly() throws {
        let cache = makeCache(countLimit: 2, idleTimeout: 300)
        var pixels: [Int: Data] = [:]
        for key in 0 ..< 2 {
            pixels[key] = insert(cache, key: key)
            clock.now += 1
        }
        clock.now += 31
        cache.sweep()
        XCTAssertEqual(cache.volatileCount, 2)
        XCTAssertEqual(cache.residentCount, 0)
        for key in 2 ..< 5 {
            pixels[key] = insert(cache, key: key)
            clock.now += 1
        }
        XCTAssertEqual(cache.residentCount, 2)
        XCTAssertEqual(cache.count, 4)
        XCTAssertNil(cache.image(forKey: 2))
        XCTAssertTrue(cache.isVolatile(forKey: 0))
        XCTAssertTrue(cache.isVolatile(forKey: 1))
        XCTAssertEqual(pixelBytes(try XCTUnwrap(cache.image(forKey: 0)).0), pixels[0])
        XCTAssertEqual(cache.residentCount, 2)
        XCTAssertEqual(cache.count, 3)
    }

    func testRestoringVolatileEntriesKeepsTheResidentBudget() throws {
        let unit = 128 * 128 * 4
        let cache = makeCache(byteLimit: unit * 2, idleTimeout: 300)
        var pixels: [Int: Data] = [:]
        for key in 0 ..< 4 {
            pixels[key] = insert(cache, key: key)
            clock.now += 1
            if key == 1 {
                clock.now += 31
                cache.sweep()
            }
        }
        XCTAssertEqual(cache.count, 4)
        XCTAssertEqual(cache.volatileCount, 2)
        XCTAssertEqual(cache.residentCost, unit * 2)
        clock.now += 1
        try autoreleasepool {
            XCTAssertEqual(pixelBytes(try XCTUnwrap(cache.image(forKey: 0)).0), pixels[0])
        }
        XCTAssertLessThanOrEqual(cache.residentCost, unit * 2)
        XCTAssertEqual(cache.count, 3)
        XCTAssertNil(cache.image(forKey: 2))
        XCTAssertTrue(cache.isVolatile(forKey: 1))
    }

    func testClosedScreenStillReleasesVolatileEntries() {
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 200, 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: NSMakeRect(0, 0, 200, 200))
        let cache = makeCache(grace: 15)
        weak var closedScroll: NSScrollView?
        autoreleasepool {
            let image = filledImage(width: 64, height: 64, seed: 9)
            cache.setImage(image, sampleBuffer: nil, forKey: 1)
            let scroll = NSScrollView(frame: NSMakeRect(0, 0, 200, 200))
            let document = NSView(frame: NSMakeRect(0, 0, 200, 800))
            scroll.documentView = document
            window.contentView?.addSubview(scroll)
            let view = TransformImageView(frame: NSMakeRect(0, 0, 50, 50))
            document.addSubview(view)
            view.image = image
            view.image = nil
            view.removeFromSuperview()
            closedScroll = scroll
        }
        clock.now += 31
        cache.sweep()
        XCTAssertTrue(cache.isVolatile(forKey: 1))
        autoreleasepool {
            closedScroll?.removeFromSuperview()
        }
        let deadline = Date().addingTimeInterval(3)
        while closedScroll != nil && Date() < deadline {
            autoreleasepool {
                CATransaction.flush()
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
        }
        XCTAssertNil(closedScroll)
        clock.now += 15
        cache.sweep()
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.cost, 0)
        window.contentView = nil
    }

    func testConcurrentAccessNeverReturnsWrongOrDamagedPixels() {
        let cache = ScopedImageCache(countLimit: 40, byteLimit: 64 * 64 * 4 * 32, idleTimeout: 600, closedScopeGrace: 0, volatileAfter: 0, sweepInterval: 3600)
        let keys = 48
        let expected = (0 ..< keys).map { key in autoreleasepool { pixelBytes(filledImage(width: 64, height: 64, seed: UInt32(key))) } }
        let failures = Atomic<Int>(value: 0)
        let hits = Atomic<Int>(value: 0)
        DispatchQueue.concurrentPerform(iterations: 8) { worker in
            for step in 0 ..< 1500 {
                autoreleasepool {
                    let key = (worker * 37 + step * 7) % keys
                    switch step % 6 {
                    case 0, 3:
                        let image = filledImage(width: 64, height: 64, seed: UInt32(key))
                        cache.setImage(image, sampleBuffer: nil, forKey: key)
                    case 1, 4:
                        if let image = cache.image(forKey: key)?.0 {
                            _ = hits.modify { $0 + 1 }
                            if pixelBytes(image) != expected[key] {
                                _ = failures.modify { $0 + 1 }
                            }
                        }
                    case 2:
                        if step % 12 == 2 {
                            cache.removeImage(forKey: key)
                        } else {
                            cache.sweep()
                        }
                    default:
                        if step % 30 == 5 {
                            cache.simulatePurge(forKey: key)
                        }
                    }
                }
            }
        }
        print("[volatile] concurrent hits \(hits.with { $0 }), volatile now \(cache.volatileCount)")
        XCTAssertEqual(failures.with { $0 }, 0)
        XCTAssertGreaterThan(hits.with { $0 }, 0)
        XCTAssertLessThanOrEqual(cache.residentCount, 40)
        XCTAssertLessThanOrEqual(cache.residentCost, cache.byteLimit)
        XCTAssertLessThanOrEqual(cache.cost - cache.residentCost, cache.volatileByteLimit)
        for key in 0 ..< keys {
            if let image = cache.image(forKey: key)?.0 {
                XCTAssertEqual(pixelBytes(image), expected[key])
            }
        }
        cache.removeAll()
        XCTAssertEqual(cache.cost, 0)
    }

    func testTimings() {
        let iterations = 2000
        let cache = makeCache(countLimit: 10000)
        let sides = [(64, 64), (200, 200), (580, 848)]
        for (width, height) in sides {
            let key = width * 10000 + height
            let image = filledImage(width: width, height: height, seed: 1)
            cache.setImage(image, sampleBuffer: nil, forKey: key)

            var start = CFAbsoluteTimeGetCurrent()
            for _ in 0 ..< iterations {
                _ = cache.image(forKey: key)
            }
            let hot = (CFAbsoluteTimeGetCurrent() - start) / Double(iterations)

            start = CFAbsoluteTimeGetCurrent()
            for _ in 0 ..< iterations {
                _ = cache.image(forKey: -1)
            }
            let miss = (CFAbsoluteTimeGetCurrent() - start) / Double(iterations)

            start = CFAbsoluteTimeGetCurrent()
            var copies = 0
            for _ in 0 ..< 50 {
                if PurgeableImageStore(copying: image) != nil {
                    copies += 1
                }
            }
            let copy = (CFAbsoluteTimeGetCurrent() - start) / 50
            XCTAssertEqual(copies, 50)

            let store = PurgeableImageStore(copying: image)!
            start = CFAbsoluteTimeGetCurrent()
            for _ in 0 ..< iterations {
                autoreleasepool {
                    _ = store.makeImage()
                }
            }
            let restore = (CFAbsoluteTimeGetCurrent() - start) / Double(iterations)

            let encoded = NSMutableData()
            let destination = CGImageDestinationCreateWithData(encoded, "public.jpeg" as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            start = CFAbsoluteTimeGetCurrent()
            for _ in 0 ..< 50 {
                autoreleasepool {
                    let source = CGImageSourceCreateWithData(encoded, nil)!
                    let decoded = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)!
                    let context = DrawingContext(size: CGSize(width: width, height: height), scale: 1, clear: true)
                    context.withContext { $0.draw(decoded, in: CGRect(x: 0, y: 0, width: width, height: height)) }
                    _ = context.generateImage()
                }
            }
            let generate = (CFAbsoluteTimeGetCurrent() - start) / 50

            print(String(format: "[volatile] %dx%d: hot hit %.2f us, miss %.2f us, volatile hit (re-pin + CGImage) %.2f us, copy into purgeable %.1f us, re-decode JPEG + draw (a real miss) %.1f us", width, height, hot * 1e6, miss * 1e6, restore * 1e6, copy * 1e6, generate * 1e6))
            XCTAssertLessThan(restore, 0.0005)
        }
    }
}
