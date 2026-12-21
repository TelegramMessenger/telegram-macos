import XCTest
import CoreGraphics
@testable import UniqueGiftRenderer

extension UniqueGiftBackgroundRenderer {
    static func makeGlyphTemplate(from image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        let rect = CGRect(x: 0.0, y: 0.0, width: CGFloat(width), height: CGFloat(height))
        context.draw(image, in: rect)
        context.setBlendMode(.sourceIn)
        context.setFillColor(color(0xffffff))
        context.fill(rect)
        return context.makeImage()
    }

    static func makeGlyphMask(from image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
            return nil
        }
        let rect = CGRect(x: 0.0, y: 0.0, width: CGFloat(width), height: CGFloat(height))
        context.draw(image, in: rect)
        return context.makeImage()
    }
}

private func makeStickerLikeImage(seed: Int) -> CGImage {
    let size = UniqueGiftBackgroundRenderer.glyphPixelSize
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: UniqueGiftBackgroundRenderer.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    context.setFillColor(UniqueGiftBackgroundRenderer.color(0x204080 + UInt32(seed), alpha: 0.85))
    context.fillEllipse(in: CGRect(x: 6 + seed % 5, y: 9, width: size - 20, height: size - 24))
    context.setFillColor(UniqueGiftBackgroundRenderer.color(0xf0c030, alpha: 0.4))
    context.fill(CGRect(x: 20, y: 30, width: 40, height: 12))
    return context.makeImage()!
}

private func pixels(_ image: CGImage) -> [UInt8] {
    let width = image.width
    let height = image.height
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: UniqueGiftBackgroundRenderer.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return [UInt8](context.makeImage()!.dataProvider!.data! as Data)
}

private func footprint() -> Int {
    var words = [integer_t](repeating: 0, count: MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    var count = mach_msg_type_number_t(words.count)
    let result = task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), &words, &count)
    guard result == KERN_SUCCESS, let offset = MemoryLayout<task_vm_info_data_t>.offset(of: \task_vm_info_data_t.phys_footprint) else {
        return 0
    }
    let index = offset / MemoryLayout<integer_t>.size
    guard index + 1 < Int(count) else {
        return 0
    }
    return Int(UInt64(UInt32(bitPattern: words[index])) | UInt64(UInt32(bitPattern: words[index + 1])) << 32)
}

final class UniqueGiftGlyphTests: XCTestCase {
    func testGlyphFromAnImageKeepsOnlyTheMaskUntilTheTemplateIsAsked() {
        let glyph = UniqueGiftGlyph(image: makeStickerLikeImage(seed: 0))!
        let size = UniqueGiftBackgroundRenderer.glyphPixelSize
        XCTAssertFalse(glyph.hasTemplate)
        XCTAssertEqual(glyph.byteCost, glyph.mask.bytesPerRow * size)
        let template = glyph.template
        XCTAssertTrue(glyph.hasTemplate)
        XCTAssertTrue(glyph.template === template)
        XCTAssertEqual(glyph.byteCost, glyph.mask.bytesPerRow * size + template.bytesPerRow * size)
    }

    func testGlyphMaskMatchesTheWhiteTemplateForEveryAlphaValue() throws {
        let rgb = UniqueGiftBackgroundRenderer.colorSpace
        let gray = CGColorSpaceCreateDeviceGray()
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let formats: [(CGColorSpace, Int, UInt32)] = [
            (rgb, 8, CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            (p3, 8, CGImageAlphaInfo.premultipliedLast.rawValue),
            (gray, 8, CGImageAlphaInfo.premultipliedLast.rawValue),
            (rgb, 16, CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue),
            (rgb, 8, CGImageAlphaInfo.noneSkipLast.rawValue),
        ]
        func check(_ image: CGImage) throws {
            let template = try XCTUnwrap(UniqueGiftBackgroundRenderer.makeGlyphTemplate(from: image))
            let reference = try XCTUnwrap(UniqueGiftBackgroundRenderer.makeGlyphMask(from: template))
            let glyph = try XCTUnwrap(UniqueGiftGlyph(image: image))
            let actual = pixels(glyph.mask)
            let expected = pixels(reference)
            let differences = zip(actual, expected).filter { $0 != $1 }
            XCTAssertEqual(differences.count, 0, "depth \(image.bitsPerComponent), bitmap \(image.bitmapInfo.rawValue), mask \(image.isMask)")
        }
        for (space, depth, info) in formats {
            let context = try XCTUnwrap(CGContext(data: nil, width: 256, height: 4, bitsPerComponent: depth, bytesPerRow: 0, space: space, bitmapInfo: info))
            for column in 0 ..< 256 {
                for row in 0 ..< 4 {
                    let component = min(65535, column * 257 + row * 43)
                    context.setFillColor(UniqueGiftBackgroundRenderer.color(0x984abd, alpha: CGFloat(component) / 65535.0))
                    context.fill(CGRect(x: CGFloat(column), y: CGFloat(row), width: 1.0, height: 1.0))
                }
            }
            try check(XCTUnwrap(context.makeImage()))
        }
        let ramp = Data(0 ... 255)
        let provider = try XCTUnwrap(CGDataProvider(data: ramp as CFData))
        try check(XCTUnwrap(CGImage(maskWidth: 256, height: 1, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 256, provider: provider, decode: nil, shouldInterpolate: false)))
    }

    func testTemplateBuiltFromTheMaskMatchesTheEagerTemplate() {
        for seed in 0 ..< 4 {
            let image = makeStickerLikeImage(seed: seed)
            let eager = UniqueGiftBackgroundRenderer.makeGlyphTemplate(from: image)!
            let lazy = UniqueGiftGlyph(image: image)!.template
            XCTAssertEqual(lazy.width, eager.width)
            XCTAssertEqual(lazy.height, eager.height)
            XCTAssertEqual(lazy.alphaInfo, eager.alphaInfo)
            let a = pixels(eager)
            let b = pixels(lazy)
            var maxDelta = 0
            for index in 0 ..< a.count {
                maxDelta = max(maxDelta, abs(Int(a[index]) - Int(b[index])))
            }
            XCTAssertLessThanOrEqual(maxDelta, 1, "seed \(seed)")
        }
    }

    func testMaskFromTheLazyTemplateRoundTrips() {
        let glyph = UniqueGiftGlyph(image: makeStickerLikeImage(seed: 2))!
        let mask = UniqueGiftBackgroundRenderer.makeGlyphMask(from: glyph.template)!
        let a = pixels(glyph.mask)
        let b = pixels(mask)
        var maxDelta = 0
        for index in 0 ..< a.count {
            maxDelta = max(maxDelta, abs(Int(a[index]) - Int(b[index])))
        }
        XCTAssertLessThanOrEqual(maxDelta, 1)
    }

    func testTemplateIsBuiltOnceUnderConcurrentAccess() {
        let glyph = UniqueGiftGlyph(image: makeStickerLikeImage(seed: 1))!
        var seen = [ObjectIdentifier](repeating: ObjectIdentifier(glyph.mask), count: 16)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: 16) { index in
            let template = glyph.template
            lock.lock()
            seen[index] = ObjectIdentifier(template)
            lock.unlock()
        }
        XCTAssertEqual(Set(seen).count, 1)
    }

    func testCacheEvictsTheLeastRecentlyUsedBeyondCapacity() {
        let cache = UniqueGiftGlyphCache(capacity: 3, idleTimeout: .infinity)
        let glyph = UniqueGiftGlyph(image: makeStickerLikeImage(seed: 0))!
        cache.set(glyph, for: 1)
        cache.set(glyph, for: 2)
        cache.set(glyph, for: 3)
        XCTAssertNotNil(cache.glyph(for: 1))
        cache.set(glyph, for: 4)
        XCTAssertEqual(cache.count, 3)
        XCTAssertNotNil(cache.glyph(for: 1))
        XCTAssertNil(cache.glyph(for: 2))
        XCTAssertNotNil(cache.glyph(for: 3))
        XCTAssertNotNil(cache.glyph(for: 4))
        XCTAssertFalse(cache.isSweeping)
    }

    func testIdleGlyphsExpireAndTheSweepStopsWhenEmpty() {
        var now: CFAbsoluteTime = 1000
        let cache = UniqueGiftGlyphCache(capacity: 64, idleTimeout: 600, clock: { now })
        let glyph = UniqueGiftGlyph(image: makeStickerLikeImage(seed: 0))!
        cache.set(glyph, for: 1)
        cache.set(glyph, for: 2)
        XCTAssertTrue(cache.isSweeping)
        now += 400
        XCTAssertNotNil(cache.glyph(for: 2))
        now += 300
        cache.sweep()
        XCTAssertNil(cache.glyph(for: 1))
        XCTAssertNotNil(cache.glyph(for: 2))
        XCTAssertTrue(cache.isSweeping)
        now += 600
        cache.sweep()
        XCTAssertEqual(cache.count, 0)
        XCTAssertFalse(cache.isSweeping)
        cache.set(glyph, for: 3)
        XCTAssertTrue(cache.isSweeping)
        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
        XCTAssertFalse(cache.isSweeping)
    }

    func testTheSweepTimerRunsOnItsQueue() {
        let queue = DispatchQueue(label: "glyph-cache-test")
        var now: CFAbsoluteTime = 0
        let lock = NSLock()
        let cache = UniqueGiftGlyphCache(capacity: 8, idleTimeout: 1, sweepInterval: 0.05, queue: queue, clock: {
            lock.lock()
            defer { lock.unlock() }
            return now
        })
        queue.sync {
            cache.set(UniqueGiftGlyph(image: makeStickerLikeImage(seed: 0))!, for: 1)
        }
        lock.lock()
        now = 5
        lock.unlock()
        let deadline = Date().addingTimeInterval(2)
        var count = 1
        while count > 0, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
            count = queue.sync { cache.count }
        }
        XCTAssertEqual(count, 0)
        XCTAssertFalse(queue.sync { cache.isSweeping })
    }

    func testSixtyFourGlyphsCostAFifthOfTheEagerLayout() {
        let images = (0 ..< 64).map { makeStickerLikeImage(seed: $0) }
        var eager: [CGImage] = []
        var lazy: [UniqueGiftGlyph] = []
        let start = footprint()
        for image in images {
            let template = UniqueGiftBackgroundRenderer.makeGlyphTemplate(from: image)!
            eager.append(template)
            eager.append(UniqueGiftBackgroundRenderer.makeGlyphMask(from: template)!)
        }
        let afterEager = footprint()
        for image in images {
            lazy.append(UniqueGiftGlyph(image: image)!)
        }
        let afterLazy = footprint()
        let eagerBytes = eager.reduce(0) { $0 + $1.bytesPerRow * $1.height }
        let lazyBytes = lazy.reduce(0) { $0 + $1.byteCost }
        print("UniqueGiftGlyph x64: eager \(eagerBytes >> 10) KB (footprint +\((afterEager - start) >> 10) KB), mask-only \(lazyBytes >> 10) KB (footprint +\((afterLazy - afterEager) >> 10) KB)")
        XCTAssertEqual(lazyBytes * 5, eagerBytes)

        let timing = UniqueGiftGlyph(image: images[0])!
        let clock = CFAbsoluteTimeGetCurrent()
        for _ in 0 ..< 200 {
            _ = UniqueGiftBackgroundRenderer.makeGlyphTemplate(fromMask: timing.mask)
        }
        let perTemplate = (CFAbsoluteTimeGetCurrent() - clock) / 200
        print("UniqueGiftGlyph template from mask: \(String(format: "%.1f", perTemplate * 1e6)) us")
        XCTAssertLessThan(perTemplate, 0.005)
        withExtendedLifetime((eager, lazy)) {}
    }
}
