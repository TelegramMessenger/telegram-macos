import XCTest
import AppKit
import ImageIO
import IOSurface
import libwebp
import zlib
import BoundedMemory
import PlatformRasterMac
import ImageDecodeCore
import ImageDecodeNative
import ImageDecodeTransportNative
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

final class ImageDecodeTests: ImageDecodeLiveTestCase {
    private func encoded(_ type: String = "public.png", side: Int = 160) throws -> Data {
        try makeEncodedImage(type, width: side, overlay: true)
    }

    func testOutputTicketCoversTheAllocatedSurface() throws {
        guard SurfaceBytes.bgraAllocationAlignment != nil else { throw XCTSkip("No BGRA surfaces available") }
        let options = try XCTUnwrap(DecodeOptions(ImageDecodeOptions()))
        for (width, height) in [(1, 1), (93, 57), (128, 128)] {
            let image = try XCTUnwrap(MacRaster.image(width: width, height: height, space: ImageDecodeLimits.colorSpace) { _ in })
            let metadata = ImageDecodeReply(width: width, height: height)
            let first = try XCTUnwrap(ImageDecodeEngine.render(image, options: options, metadata: metadata, retainOutput: nil))
            let bytes = try XCTUnwrap(first.surface).allocationSize
            let short = ImageDecodeOutputBudget(maximumBytes: bytes - 1)
            XCTAssertThrowsError(try ImageDecodeEngine.render(image, options: options, metadata: metadata, budget: short, retainOutput: nil)) {
                XCTAssertEqual($0 as? ImageDecodeWorkingSet.Failure, .busy)
            }
            let budget = ImageDecodeOutputBudget(maximumBytes: bytes)
            var held: ImageDecodeServiceAdmission.Ticket?
            let reply = try XCTUnwrap(ImageDecodeEngine.render(image, options: options, metadata: metadata, budget: budget) { held = $0 })
            XCTAssertEqual(reply.surface?.allocationSize, bytes)
            XCTAssertNotNil(held)
            XCTAssertNil(budget.reserve(bytes: 1))
            held = nil
            XCTAssertNotNil(budget.reserve(bytes: bytes))
        }
    }

    private func gzip(_ data: Data) -> Data {
        var stream = z_stream()
        XCTAssertEqual(deflateInit2_(&stream, 6, Z_DEFLATED, 31, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)), Z_OK)
        defer { deflateEnd(&stream) }
        let source = CFDataCreateMutableCopy(nil, 0, data as CFData)!
        let output = CFDataCreateMutable(nil, 0)!
        CFDataSetLength(output, data.count * 2 + 1024)
        stream.next_in = CFDataGetMutableBytePtr(source)
        stream.avail_in = uInt(data.count)
        stream.next_out = CFDataGetMutableBytePtr(output)
        stream.avail_out = uInt(CFDataGetLength(output))
        XCTAssertEqual(withExtendedLifetime(source) { deflate(&stream, Z_FINISH) }, Z_STREAM_END)
        CFDataSetLength(output, Int(stream.total_out))
        return output as Data
    }

    private func surfaceHolding(_ data: Data) throws -> IOSurface {
        let rowBytes = 4096
        let height = (data.count + rowBytes - 1) / rowBytes
        let surface = try XCTUnwrap(IOSurface(properties: [.width: rowBytes / 4, .height: height, .bytesPerElement: 4, .bytesPerRow: rowBytes, .pixelFormat: 0x42475241]))
        XCTAssertTrue(SurfaceBytes.write(data, to: surface, at: 0))
        return surface
    }

    private func replyResponse(_ reply: ImageDecodeReply, options: ImageDecodeOptions = ImageDecodeOptions()) -> ImageDecodeResult? {
        var result: ImageDecodeResult?
        withFakeClient(.fixed(.uncheckedMessage(reply.message))) { client, _ in
            let done = expectation(description: "reply checked")
            client.decode(Data([1]), options: options) { result = $0; done.fulfill() }
            wait(for: [done], timeout: 5)
        }
        return result
    }

    private func checkAdmission(_ payload: Data, options: ImageDecodeOptions = ImageDecodeOptions(), count: Int, admitted: Int, bytes: Int? = nil) {
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        var first = true
        let client = ImageDecodeClient.unavailable { if first { first = false; entered.signal(); release.wait() } }.uncached()
        let completed = expectation(description: "all admitted and refused calls finish")
        completed.expectedFulfillmentCount = count
        client.decode(payload, options: options) { _ in completed.fulfill() }
        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
        for _ in 1 ..< count { client.decode(payload, options: options) { _ in completed.fulfill() } }
        XCTAssertEqual(client.admittedRequestCount, admitted)
        if let bytes { XCTAssertEqual(client.admittedRequestBytes, bytes) }
        release.signal()
        wait(for: [completed], timeout: 30)
    }

    func testPluginStaticRasterPolicyAnimatedRejectionAndMutations() throws {
        let png = try encoded(side: 160), jpeg = try encoded("public.jpeg")
        let pngOptions = ImageDecodeOptions(maxPixelSize: 1024, thumbnail: false, transform: false, format: .pluginPNG)
        let jpegOptions = ImageDecodeOptions(maxPixelSize: 1024, thumbnail: false, transform: false, format: .pluginJPEG)
        var probe = pngOptions; probe.probeOnly = true
        let cases: [(Data, ImageDecodeOptions, String?, Int?)] = [
            (png, pngOptions, "public.png", 160), (jpeg, jpegOptions, "public.jpeg", 160), (png, probe, "public.png", nil),
            (jpeg, pngOptions, nil, nil), (png, jpegOptions, nil, nil), (try encoded(side: 1025), pngOptions, nil, nil),
            (gzip(png), pngOptions, nil, nil), (png + Data(count: ImageDecodeLimits.maximumPluginImageBytes), pngOptions, nil, nil)
        ]
        for (data, options, type, width) in cases {
            let result = remote(data, options: options)
            XCTAssertEqual(result?.typeIdentifier, type)
            XCTAssertEqual(result?.image?.width, width)
            if type != nil { XCTAssertEqual(result?.frameCount, 1) }
        }

        let apng = try makeEncodedImage("public.png", width: 12, overlay: true, frames: 2, frameProperties: [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.1]] as CFDictionary, destinationProperties: [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
        XCTAssertEqual(CGImageSourceGetCount(try XCTUnwrap(CGImageSourceCreateWithData(apng as CFData, nil))), 2)
        XCTAssertNil(ImageDecodeEngine.reply(apng, options: ImageDecodeOptions(maxPixelSize: 1024, format: .pluginPNG)))

        let seeds = [(try encoded(side: 8), ImageDecodeFormat.pluginPNG), (try encoded("public.jpeg", side: 8), .pluginJPEG)]
        var random: UInt64 = 0x727b_1aa7_06d8_3642
        for i in 0 ..< 512 {
            var (bytes, format) = seeds[i % seeds.count]
            random ^= random << 13; random ^= random >> 7; random ^= random << 17
            let offset = Int(random % UInt64(bytes.count))
            if i.isMultiple(of: 2) { bytes[offset] ^= UInt8(truncatingIfNeeded: random >> 32) } else { bytes = bytes.prefix(offset) }
            if let reply = ImageDecodeEngine.reply(bytes, options: ImageDecodeOptions(maxPixelSize: 1024, format: format)) {
                let result = ImageDecodeResult(reply, options: ImageDecodeOptions(maxPixelSize: 1024), expectsPixels: true)
                XCTAssertEqual(result?.typeIdentifier, format.pluginImageType)
                XCTAssertEqual(result?.frameCount, 1)
            }
        }
    }

    func testInvalidPixelSizesSlicedRepliesAndNativeByteHelpers() throws {
        for bytes in [Int.min, 0, 3, 9, Int.max] {
            XCTAssertFalse(ImageDecodeLimits.validOutput(width: 1, height: 1, bytesPerPixel: bytes))
            XCTAssertNil(ImageDecodeLimits.thumbnailMaximum(width: 1, height: 1, requested: 1, bytesPerPixel: bytes))
        }
        var reply = ImageDecodeReply(width: 2, height: 1)
        (reply.pixelWidth, reply.pixelHeight, reply.rowBytes) = (2, 1, 8)
        for length in [0, 7, 9] { reply.pixels = Data(count: length); XCTAssertNil(ImageDecodeResult(reply)) }
        let sliced = Data((0 ..< 10).map(UInt8.init)).dropFirst(2)
        reply.pixels = sliced
        XCTAssertNotNil(ImageDecodeResult(reply)?.image)
        XCTAssertEqual(ImageDecodeSessionState.key(sliced), ImageDecodeSessionState.key(Data(sliced)))

        let surface = try XCTUnwrap(IOSurface(properties: [.width: 16, .height: 16, .bytesPerElement: 4, .bytesPerRow: 64, .pixelFormat: 0x42475241]))
        for count in [0, -1, surface.allocationSize + 1, Int.max] { XCTAssertNil(BMSurfaceCreateReadOnlyBytes(surface, count) as Data?) }
        XCTAssertTrue(SurfaceBytes.write(Data(repeating: 7, count: 64), to: surface, at: 0))
        let whole = try XCTUnwrap(BMSurfaceCreateReadOnlyBytes(surface, surface.allocationSize) as Data?)
        XCTAssertEqual(ImageDecodeDataStorageIdentity(whole), ImageDecodeDataStorageIdentity(try XCTUnwrap(BMSurfaceCreateReadOnlyBytes(surface, 64) as Data?)))
        XCTAssertEqual(whole.prefix(64), Data(repeating: 7, count: 64))
        XCTAssertEqual(try XCTUnwrap(ImageDecodeLimits.image(surface: surface)?.cgImage).dataProvider?.data.map { ($0 as Data).prefix(64) }, Data(repeating: 7, count: 64))

        let payload = Data(repeating: 1, count: 4096)
        XCTAssertEqual(ImageDecodeDataStorageIdentity(payload), ImageDecodeDataStorageIdentity(payload))
        XCTAssertNotEqual(ImageDecodeDataStorageIdentity(payload), ImageDecodeDataStorageIdentity(Data(Array(payload))))
        let optionsKey = ImageDecodeClient.OptionsKey(ImageDecodeOptions(maxPixelSize: 64))
        XCTAssertEqual(ImageDecodeClient.IdentityKey(data: payload, options: optionsKey), ImageDecodeClient.IdentityKey(data: payload, options: optionsKey))
        XCTAssertNotEqual(ImageDecodeClient.IdentityKey(data: payload, options: optionsKey), ImageDecodeClient.IdentityKey(data: Data(Array(payload)), options: optionsKey))

        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)), srgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let converter = try XCTUnwrap(ImageDecodeCreateDisplayConverter(p3, srgb))
        let wide = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 16, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        XCTAssertFalse(ImageDecodeConvertBitmapContextInPlace(converter, wide))
        var mediaBox = CGRect(x: 0, y: 0, width: 4, height: 4)
        let pdf = try XCTUnwrap(CGContext(consumer: try XCTUnwrap(CGDataConsumer(data: NSMutableData())), mediaBox: &mediaBox, nil))
        XCTAssertFalse(ImageDecodeConvertBitmapContextInPlace(converter, pdf))
        pdf.closePDF()
        let narrow = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: p3, bitmapInfo: ImageDecodeLimits.bitmapInfo))
        narrow.setFillColor(CGColor(colorSpace: p3, components: [1, 0, 0, 1])!)
        narrow.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        XCTAssertTrue(ImageDecodeConvertBitmapContextInPlace(converter, narrow))

        for (w, h, r, l) in [(0, 1, 4, 64), (1, 0, 4, 64), (1, 1, 0, 64), (4, 4, 16, 63), (Int.max, 2, Int.max, Int.max), (-1, 1, 4, 64)] {
            XCTAssertNil(HeapBytes.render(width: w, height: h, bytesPerRow: r, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo, limit: l) { _ in true })
        }
        XCTAssertNil(HeapBytes.render(width: 4, height: 4, bytesPerRow: 16, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo, limit: 64) { _ in false })
        let rendered = try XCTUnwrap(HeapBytes.render(width: 4, height: 4, bytesPerRow: 16, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo, limit: 64) {
            $0.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)); return true
        })
        XCTAssertEqual(rendered, Data(repeating: 255, count: 64))

        try withTempFile(data: Data(repeating: 9, count: 100)) { file in
            for count in [0, -1, 101, Int.max] {
                let fd = open(file.path, O_RDONLY); defer { close(fd) }
                XCTAssertNil(HeapBytes.read(descriptor: fd, count: count, positional: false))
            }
            XCTAssertNil(HeapBytes.read(descriptor: -1, count: 10, positional: false))
            let fd = open(file.path, O_RDONLY); defer { close(fd) }
            XCTAssertEqual(HeapBytes.read(descriptor: fd, count: 100, positional: false), Data(repeating: 9, count: 100))
        }
        XCTAssertEqual(try XCTUnwrap(ImageDecodeSVGSlot(image: try XCTUnwrap(narrow.makeImage()), pattern: false)).pixels.count, 64)
    }

    func testCompressedImagesInflateOnlyInsideService() throws {
        let png = try encoded()
        let expected = try XCTUnwrap(remote(png, options: ImageDecodeOptions(maxPixelSize: 64))?.image)
        let actual = try XCTUnwrap(remote(gzip(png), options: ImageDecodeOptions(maxPixelSize: 64))?.image)
        XCTAssertEqual(actual.dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"24\"><path fill=\"black\" d=\"M0 0 H32 V24 H0 Z\"/></svg>".utf8)
        var options = ImageDecodeOptions(maxPixelSize: 32, format: .svgNano); options.size = CGSize(width: 32, height: 24)
        XCTAssertNotNil(remote(gzip(svg), options: options)?.image)
        XCTAssertNil(remote(gzip(png).dropLast()))
        var corrupt = gzip(png); corrupt[corrupt.count - 8] ^= 1
        XCTAssertNil(remote(corrupt))
        XCTAssertNil(remote(gzip(Data(repeating: 0, count: 8 * 1024 * 1024 + 1))))
    }

    func testImageIOAndWebPProbeIncrementalAndOrientedMatchLocalPixels() throws {
        let inputs = [try encoded(), try encoded("public.jpeg"), try XCTUnwrap(convertToWebP(try makeBitmap(width: 512, overlay: true), 90))]
        for data in inputs {
            let options = ImageDecodeOptions(maxPixelSize: 64)
            let local = try XCTUnwrap(ImageDecodeEngine.reply(data, options: options))
            let expected = try XCTUnwrap(ImageDecodeResult(local)?.image)
            let image = try XCTUnwrap(remote(data, options: options)?.image)
            XCTAssertEqual(image.width, 64)
            XCTAssertEqual(image.height, 64)
            XCTAssertEqual(image.dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
        }

        let probe = try XCTUnwrap(remote(try encoded(side: 320), options: ImageDecodeOptions(probeOnly: true)))
        XCTAssertNil(probe.image)
        XCTAssertEqual(probe.originalSize, CGSize(width: 320, height: 320))
        XCTAssertEqual(probe.frameCount, 1)
        XCTAssertEqual(probe.typeIdentifier, "public.png")

        let oriented = try makeEncodedImage("public.jpeg", width: 160, overlay: true, frameProperties: [kCGImagePropertyOrientation: 6] as CFDictionary)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(oriented as CFData, nil))
        let ref = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 64] as CFDictionary))
        let ctx = try XCTUnwrap(CGContext(data: nil, width: ref.width, height: ref.height, bitsPerComponent: 8, bytesPerRow: ref.width * 4, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
        ctx.draw(ref, in: CGRect(x: 0, y: 0, width: ref.width, height: ref.height))
        let actual = try XCTUnwrap(remote(oriented, options: ImageDecodeOptions(maxPixelSize: 64)))
        XCTAssertEqual(actual.orientation, 6)
        XCTAssertEqual(try pixelRows(try XCTUnwrap(actual.image)), try pixelRows(try XCTUnwrap(ctx.makeImage())))

        let jpeg = try encoded("public.jpeg", side: 320)
        let partial = try XCTUnwrap(remote(jpeg.prefix(jpeg.count - 2), options: ImageDecodeOptions(incremental: true, probeOnly: true)))
        let complete = try XCTUnwrap(remote(jpeg, options: ImageDecodeOptions(probeOnly: true)))
        XCTAssertEqual(partial.originalSize, complete.originalSize)
        XCTAssertNotNil(remote(jpeg, options: ImageDecodeOptions(incremental: true))?.image)
    }

    func testMainThreadCacheIdentityLifetimeAndReuseSafety() throws {
        let small = try encoded()
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertNil(client.decodeSynchronously(small))
        _ = try XCTUnwrap(remote(small))
        XCTAssertNotNil(client.decodeSynchronously(small)?.image)

        var inline = false
        let batchOpt = ImageDecodeOptions(maxPixelSize: 64)
        _ = try XCTUnwrap(remote(small, options: batchOpt))
        client.prefetchBatch([(small, batchOpt), (small, batchOpt)]) { inline = true }
        XCTAssertTrue(inline)

        var connected = false
        let coldClient = ImageDecodeClient.unavailable { connected = true }
        let started = ProcessInfo.processInfo.systemUptime
        XCTAssertNil(coldClient.decodeSynchronously(small))
        XCTAssertFalse(connected)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 0.1)

        var data = small
        data.append(Data(repeating: 0, count: ImageDecodeLimits.maximumMainThreadLookupBytes))
        _ = try XCTUnwrap(remote(data))
        XCTAssertNotNil(client.decodeSynchronously(data)?.image)
        let copy = Data(Array(data))
        XCTAssertNil(client.decodeSynchronously(copy))
        XCTAssertNotNil(remote(copy)?.image)
        XCTAssertNotNil(client.decodeSynchronously(copy)?.image)

        let freed = expectation(description: "lookup copy freed")
        try autoreleasepool {
            let storage = NSMutableData(data: data)
            let temp = Data(bytesNoCopy: storage.mutableBytes, count: data.count, deallocator: .custom { _, _ in withExtendedLifetime(storage) {}; freed.fulfill() })
            XCTAssertNil(client.decodeSynchronously(temp))
            XCTAssertNotNil(try XCTUnwrap(remote(temp)).image)
            XCTAssertNotNil(client.decodeSynchronously(temp)?.image)
        }
        wait(for: [freed], timeout: 2)
        XCTAssertNil(client.decodeSynchronously(Data(Array(data))))

        let count = data.count
        let surface = try surfaceHolding(data)
        let first = try XCTUnwrap(BMSurfaceCreateReadOnlyBytes(surface, count) as Data?)
        XCTAssertNotNil(try XCTUnwrap(remote(first)).image)
        XCTAssertNotNil(client.decodeSynchronously(first)?.image)
        let window = 64
        let oldWindows = (0 ..< 8).map { (count - window) * $0 / 7 }
        for offset in [100, 4096 + (count - 8192 - window) * 15 / 31 + 10, count - 100] {
            XCTAssertFalse(oldWindows.contains { offset >= $0 && offset < $0 + window })
            XCTAssertTrue(SurfaceBytes.write(Data([data[offset] ^ 0x5A]), to: surface, at: offset))
            XCTAssertNil(client.decodeSynchronously(try XCTUnwrap(BMSurfaceCreateReadOnlyBytes(surface, count) as Data?)), "offset \(offset)")
            XCTAssertTrue(SurfaceBytes.write(Data([data[offset]]), to: surface, at: offset))
        }
        XCTAssertNotNil(client.decodeSynchronously(try XCTUnwrap(BMSurfaceCreateReadOnlyBytes(surface, count) as Data?))?.image)
    }

    func testStickerAnimatedWebPSVGAndPreparedBounds() throws {
        var stickerOpt = ImageDecodeOptions(maxPixelSize: 64, format: .stickerThumbnail)
        stickerOpt.foregroundRGBA = [1, 0, 0, 1]; stickerOpt.stickerSide = 64
        let sticker = Data([10, 138, 199, 50, 213, 50, 199, 10])
        let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(remote(sticker, options: stickerOpt)?.image))
        XCTAssertEqual(rep.colorAt(x: 20, y: 20)?.redComponent, 1)
        XCTAssertEqual(rep.colorAt(x: 55, y: 20)?.alphaComponent, 0)
        stickerOpt.stickerSide = 128
        XCTAssertEqual(NSBitmapImageRep(cgImage: try XCTUnwrap(remote(sticker, options: stickerOpt)?.image)).colorAt(x: 40, y: 20)?.alphaComponent, 0)
        XCTAssertNil(remote(Data(count: 16385), options: stickerOpt))

        let webp = try makeAnimatedWebP(canvas: 32, frames: 2, durations: [40, 120], frameImages: [try makeBitmap(width: 32, overlay: true), try makeBitmap(width: 32, red: 0.9, green: 0.7, blue: 0.1)])
        var previous: Data?
        for index in 0 ..< 2 {
            let result = try XCTUnwrap(remote(webp, options: ImageDecodeOptions(frameIndex: index, format: .webP)))
            XCTAssertEqual(result.frameCount, 2)
            XCTAssertEqual((result.properties["duration"] as? NSNumber)?.doubleValue, [0.04, 0.12][index])
            let pixels = try XCTUnwrap(result.image?.dataProvider?.data as Data?)
            if let previous { XCTAssertNotEqual(previous, pixels) }
            previous = pixels
        }

        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"24\"><path fill=\"black\" d=\"M0 0 H32 V24 H0 Z\"/></svg>".utf8)
        var svgOpt = ImageDecodeOptions(maxPixelSize: 32, format: .svgNano); svgOpt.size = CGSize(width: 32, height: 24)
        let svgResult = try XCTUnwrap(remote(svg, options: svgOpt))
        XCTAssertEqual(svgResult.image?.width, 32)
        XCTAssertEqual(svgResult.image?.height, 24)
        svgOpt.format = .svgPrepared
        for malformed in [Data(), Data([1, 2, 3]), Data([32, 0, 0, 0, 24, 0, 0, 0, 6, 0])] { XCTAssertNil(remote(malformed, options: svgOpt)) }
        let header = Data([32, 0, 0, 0, 24, 0, 0, 0])
        XCTAssertTrue(ImageDecodeEngine.validPreparedSVG(header))
        XCTAssertTrue(ImageDecodeEngine.validPreparedSVG(Data([0, 0, 1, 0, 1, 0, 0, 0])))
        XCTAssertFalse(ImageDecodeEngine.validPreparedSVG(Data([1, 0, 1, 0, 1, 0, 0, 0])))
        XCTAssertFalse(ImageDecodeEngine.validPreparedSVG(Data([0, 64, 0, 0, 0, 64, 0, 0])))
        for command in UInt8(0) ... UInt8(255) { XCTAssertEqual(ImageDecodeEngine.validPreparedSVG(header + Data([command])), [3, 7, 8, 9, 10].contains(command)) }
    }

    func testAdmissionQueueBoundsAndSlotPixels() throws {
        let payload = Data(repeating: 1, count: 9 * 1024 * 1024)
        checkAdmission(payload, count: 100, admitted: 14, bytes: 14 * payload.count)
        let slot = try XCTUnwrap(ImageDecodeSVGSlot(image: try makeBitmap(width: 1024, overlay: true), pattern: false))
        var options = ImageDecodeOptions(format: .svgNano)
        options.svgSlots = Array(repeating: slot, count: 4)
        checkAdmission(Data([1]), options: options, count: 20, admitted: 7, bytes: 7 * (16 * 1024 * 1024 + 1))
        checkAdmission(Data([1]), count: 200, admitted: ImageDecodeLimits.maximumQueued)
    }

    func testMalformedInputsAndRequestCaps() throws {
        XCTAssertNil(remote(Data("not an image".utf8)))
        let png = try encoded()
        for length in [1, 8, 16, 32] { XCTAssertNil(remote(png.prefix(length))) }

        let output = try XCTUnwrap(ImageDecodeEngine.reply(png))
        XCTAssertNotNil(ImageDecodeResult(output))
        for invalid in [0, -1, Int.max] {
            var reply = output
            reply.width = invalid
            XCTAssertNil(ImageDecodeResult(reply))
        }
        if let invalidSurface = IOSurface(properties: [.width: 32, .height: 32, .bytesPerElement: 1, .bytesPerRow: 32, .pixelFormat: 0]) {
            var reply = output
            (reply.surface, reply.pixels) = (invalidSurface, nil)
            XCTAssertNil(ImageDecodeResult(reply))
        }
        var badPixels = output
        (badPixels.surface, badPixels.pixels, badPixels.rowBytes) = (nil, Data([0]), Int.max)
        XCTAssertNil(ImageDecodeResult(badPixels))

        XCTAssertNotNil(DecodeOptions(ImageDecodeOptions(maxPixelSize: 8192)))
        XCTAssertNil(DecodeOptions(ImageDecodeOptions(maxPixelSize: 8192, format: .svg)))
        for value in [0, -1, Int.max, 8193] { XCTAssertNil(DecodeOptions(ImageDecodeOptions(maxPixelSize: value))) }
        var infOpt = ImageDecodeOptions(); infOpt.size = CGSize(width: CGFloat.infinity, height: 1)
        XCTAssertNil(DecodeOptions(infOpt))
        XCTAssertFalse(ImageDecodeLimits.validSource(width: Int.max, height: Int.max))
        XCTAssertFalse(ImageDecodeLimits.validOutput(width: Int.max, height: Int.max))
        XCTAssertEqual(ImageDecodeLimits.thumbnailMaximum(width: 10000, height: 10000, requested: 8192), 4096)
        XCTAssertEqual(ImageDecodeLimits.thumbnailMaximum(width: 12000, height: 1000, requested: 8192), 8192)
        for width in stride(from: 1, through: 16000, by: 113) {
            for height in stride(from: 1, through: 16000, by: 137) {
                guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: 8192) else { continue }
                let smaller = max(1, (min(width, height) * maximum + max(width, height) - 1) / max(width, height))
                XCTAssertLessThanOrEqual(maximum * smaller * 4, ImageDecodeLimits.maximumOutputBytes)
            }
        }
    }

    func testAdversarialRepliesAndSurfaceValuesAreRejectedOrSanitized() throws {
        var base = ImageDecodeReply(width: 64, height: 64)
        (base.pixelWidth, base.pixelHeight, base.rowBytes, base.type) = (64, 64, 256, "public.png")
        base.properties = ["PixelWidth": Int.max, "PixelHeight": Int.max, "Orientation": Int.max]
        XCTAssertNil(replyResponse(base))
        base.pixels = Data(count: 64 * 256)
        XCTAssertNil(replyResponse(base, options: ImageDecodeOptions(maxPixelSize: 16)))
        XCTAssertNil(replyResponse(base, options: ImageDecodeOptions(probeOnly: true)))
        let validated = try XCTUnwrap(replyResponse(base))
        XCTAssertEqual(validated.properties["PixelWidth"] as? Int, 64)
        XCTAssertEqual(validated.properties["PixelHeight"] as? Int, 64)
        XCTAssertEqual(validated.properties["Orientation"] as? Int, 1)

        let mutations: [(inout ImageDecodeReply) -> Void] = [
            { $0.rowBytes = .max }, { $0.properties = ["duration": -1] }, { $0.properties = ["{GIF}": ["DelayTime": Double.greatestFiniteMagnitude]] },
            { $0.properties = ["large": Array(repeating: 1, count: 257)] }, { $0.properties = ["bad": Double.nan] }, { $0.orientation = 9 }, { $0.count = .max },
            { $0.pixels?.removeLast() }, { $0.pixelWidth = 65 }, { $0.colorSpace = Data([1]) }, { $0.namedColorSpace = 1 }, { $0.sourceBitsPerComponent = 8 }
        ]
        for (index, mutate) in mutations.enumerated() {
            var reply = base
            mutate(&reply)
            XCTAssertNil(replyResponse(reply), "\(index)")
        }

        let surface = try XCTUnwrap(IOSurface(properties: [.width: 64, .height: 64, .bytesPerElement: 4, .bytesPerRow: 256, .pixelFormat: 0x42475241]))
        let hostile = Data(repeating: 0x41, count: 4096) as CFData
        IOSurfaceSetValue(surface, kIOSurfaceICCProfile, hostile)
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, hostile)
        IOSurfaceSetValue(surface, "IOSurfaceGammaLevel" as CFString, 4.0 as CFNumber)
        var shared = base
        shared.surface = surface
        XCTAssertNil(replyResponse(shared))
        (shared.pixels, shared.pixelWidth, shared.pixelHeight, shared.rowBytes) = (nil, 0, 0, 0)
        let surfaceResult = try XCTUnwrap(replyResponse(shared))
        for key in [kIOSurfaceICCProfile, kIOSurfaceColorSpace, "IOSurfaceGammaLevel" as CFString] { XCTAssertNil(IOSurfaceCopyValue(surface, key)) }
        let image = try XCTUnwrap(surfaceResult.image)
        XCTAssertEqual(image.colorSpace?.name, CGColorSpace.sRGB)
        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 64)
    }

    func testMetadataFilteringAndLimits() throws {
        let gps: [String: Any] = ["Latitude": 33.4, "LatitudeRef": "S", "Longitude": 70.7, "LongitudeRef": "W"]
        var deep: [String: Any] = ["value": 1]
        for _ in 0 ..< 6 { deep = ["nested": deep] }
        for invalid in [deep, ["note": String(repeating: "x", count: 1025)], ["value": Double.nan], ["values": (0 ..< 257).map { _ in 1 }]] as [Any] {
            let properties: [String: Any] = ["{GPS}": gps, "MakerNote": invalid, "PixelWidth": 64]
            XCTAssertNil(ImageDecodeLimits.filteredProperties(properties))
            let filtered = try XCTUnwrap(ImageDecodeLimits.filteredProperties(properties, skippingInvalidProperties: true))
            XCTAssertEqual((filtered["{GPS}"] as? [String: Any])?["Latitude"] as? Double, 33.4)
            XCTAssertEqual(filtered["PixelWidth"] as? Int, 64)
            XCTAssertNil(filtered["MakerNote"])
            XCTAssertNotNil(ImageDecodeLimits.filteredProperties(filtered))
        }
        let invalidGPS = try XCTUnwrap(ImageDecodeLimits.filteredProperties(["{GPS}": ["Latitude": Double.infinity], "PixelWidth": 64], skippingInvalidProperties: true))
        XCTAssertNil(invalidGPS["{GPS}"])
        XCTAssertEqual(invalidGPS["PixelWidth"] as? Int, 64)

        let leaf = Dictionary(uniqueKeysWithValues: (0 ..< 128).map { (String($0), "x") })
        let tooManyNodes = Dictionary(uniqueKeysWithValues: (0 ..< 40).map { (String($0), leaf) })
        let tooManyBytes = Dictionary(uniqueKeysWithValues: (0 ..< 128).map { (String($0), ["a": String(repeating: "x", count: 1024), "b": String(repeating: "y", count: 1024)]) })
        for properties in [tooManyNodes, tooManyBytes] {
            let filtered = try XCTUnwrap(ImageDecodeLimits.filteredProperties(properties, skippingInvalidProperties: true))
            XCTAssertLessThan(filtered.count, properties.count)
            XCTAssertNotNil(ImageDecodeLimits.filteredProperties(filtered))
        }
        XCTAssertNil(ImageDecodeLimits.filteredProperties(Dictionary(uniqueKeysWithValues: (0 ..< 129).map { (String($0), 1) }), skippingInvalidProperties: true))
        XCTAssertNil(ImageDecodeLimits.filteredProperties(["bad": Double.infinity]))
        XCTAssertNil(ImageDecodeLimits.filteredProperties(["bad": Double.nan]))
        XCTAssertNil(ImageDecodeLimits.filteredProperties(tooManyNodes))

        let output = try XCTUnwrap(ImageDecodeEngine.reply(try encoded()))
        var reply = output
        reply.properties = ["duration": Double.nan]
        XCTAssertNil(ImageDecodeResult(reply))
        reply = output
        (reply.surface, reply.pixels, reply.count, reply.rowBytes) = (nil, Data([0]), Int.max, 1)
        XCTAssertNil(ImageDecodeResult(reply))
    }

    func testBatchesContendingClientsAndInvalidEntries() throws {
        let uncached = client.uncached()
        let thumbnails = (0 ..< 30).map { _ in (try! encoded("public.jpeg", side: 320), ImageDecodeOptions(maxPixelSize: 320)) }
        let avatars = (0 ..< 30).map { _ in (try! encoded("public.jpeg", side: 64), ImageDecodeOptions(maxPixelSize: 64)) }
        let screenful = expectation(description: "screenful")
        uncached.decodeBatch(thumbnails + avatars) { results in
            XCTAssertEqual(results.count, 60)
            XCTAssertTrue(results.prefix(30).allSatisfy { $0?.image?.width == 320 })
            XCTAssertTrue(results.suffix(30).allSatisfy { $0?.image?.width == 64 })
            screenful.fulfill()
        }
        wait(for: [screenful], timeout: 15)
        XCTAssertEqual(uncached.admittedRequestCount, 0)
        XCTAssertEqual(uncached.admittedRequestBytes, 0)

        let second = client.uncached()
        let big = try encoded(side: 640)
        let values = (0 ..< 60).map { index -> (Data, ImageDecodeOptions) in
            var distinct = big; distinct.append(UInt8(index))
            return (distinct, ImageDecodeOptions(maxPixelSize: 320))
        }
        let both = expectation(description: "both connections")
        both.expectedFulfillmentCount = 2
        for current in [client!, second] {
            current.decodeBatch(values) { results in
                XCTAssertEqual(results.count, 60)
                XCTAssertTrue(results.allSatisfy { $0?.image?.width == 320 })
                both.fulfill()
            }
        }
        wait(for: [both], timeout: 15)

        let small = try encoded(side: 64)
        let defaults = expectation(description: "default batch")
        uncached.decodeBatch((0 ..< 60).map { _ in (small, ImageDecodeOptions()) }) { results in
            XCTAssertEqual(results.count, 60)
            XCTAssertTrue(results.allSatisfy { $0?.image?.width == 64 })
            defaults.fulfill()
        }
        wait(for: [defaults], timeout: 15)

        let partialInvalid = expectation(description: "invalid entry only")
        client.decodeBatch([(small, ImageDecodeOptions()), (small, ImageDecodeOptions(maxPixelSize: 0)), (small, ImageDecodeOptions())]) { results in
            XCTAssertEqual(results.count, 3)
            XCTAssertEqual(results[0]?.image?.width, 64)
            XCTAssertNil(results[1])
            XCTAssertEqual(results[2]?.image?.width, 64)
            partialInvalid.fulfill()
        }
        wait(for: [partialInvalid], timeout: 15)

        withExtendedLifetime((uncached, second)) {}
    }
}
