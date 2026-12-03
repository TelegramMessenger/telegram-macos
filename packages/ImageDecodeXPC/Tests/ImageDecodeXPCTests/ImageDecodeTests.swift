import XCTest
import AppKit
import ImageIO
import IOSurface
import libwebp
import zlib
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

final class ImageDecodeTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: ImageDecodeService!
    private var client: ImageDecodeClient!

    override func setUp() {
        service = ImageDecodeService()
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
    }

    override func tearDown() {
        client = nil
        service.invalidateAll()
        listener.invalidate()
        listener = nil
        service = nil
    }

    func testRuntimeFrameworkDiagnosticsReportsLoadedImagesAcrossXPC() {
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = ImageDecodeLimits.interface()
        connection.resume()
        defer { connection.invalidate() }
        let completed = expectation(description: "framework diagnostics")
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in
            XCTFail("framework diagnostics failed: \(error)")
            completed.fulfill()
        } as! ImageDecodeServiceXPC
        proxy.loadedFrameworks { paths, trace in
            XCTAssertTrue(paths.contains { $0.contains("/Foundation.framework/") })
            XCTAssertTrue(paths.contains { $0.contains("/AppKit.framework/") })
            XCTAssertTrue(paths.allSatisfy { $0.hasPrefix("/") && $0.contains(".framework/") })
            XCTAssertLessThanOrEqual(trace.count, 80)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 5)
    }

    private func bitmap(_ side: Int = 160) -> CGImage {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo)!
        context.setFillColor(CGColor(red: 0.1, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 0.5))
        context.fill(CGRect(x: 2, y: 3, width: side / 2, height: side / 2))
        return context.makeImage()!
    }

    private func encoded(_ type: String = "public.png", side: Int = 160) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, bitmap(side), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testPluginStaticRasterPolicyThroughClient() {
        let png = encoded(side: 160)
        let jpeg = encoded("public.jpeg")
        let pngOptions = ImageDecodeOptions(maxPixelSize: 1024, thumbnail: false, transform: false, format: .pluginPNG)
        let jpegOptions = ImageDecodeOptions(maxPixelSize: 1024, thumbnail: false, transform: false, format: .pluginJPEG)
        var probe = pngOptions
        probe.probeOnly = true
        let cases: [(Data, ImageDecodeOptions, String?, Int?)] = [
            (png, pngOptions, "public.png", 160),
            (jpeg, jpegOptions, "public.jpeg", 160),
            (png, probe, "public.png", nil),
            (jpeg, pngOptions, nil, nil),
            (png, jpegOptions, nil, nil),
            (encoded(side: 1025), pngOptions, nil, nil),
            (gzip(png), pngOptions, nil, nil),
            (png + Data(count: ImageDecodeLimits.maximumPluginImageBytes), pngOptions, nil, nil)
        ]
        for (data, options, type, width) in cases {
            let complete = expectation(description: "static image policy")
            client.decode(data, options: options) { result in
                XCTAssertEqual(result?.typeIdentifier, type)
                XCTAssertEqual(result?.image?.width, width)
                if type != nil { XCTAssertEqual(result?.frameCount, 1) }
                complete.fulfill()
            }
            wait(for: [complete], timeout: 5)
        }
    }

    func testPluginPolicyRejectsAnimatedPNG() throws {
        let bytes = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 2, nil))
        CGImageDestinationSetProperties(destination, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
        for _ in 0..<2 {
            CGImageDestinationAddImage(destination, bitmap(12), [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.1]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let data = bytes as Data
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 2)
        let options = ImageDecodeOptions(maxPixelSize: 1024, format: .pluginPNG)
        XCTAssertNil(ImageDecodeEngine.decode(data, options: options))
    }

    func testPluginRasterMutationsStayWithinStaticReplyPolicy() {
        let seeds = [(encoded(side: 8), ImageDecodeFormat.pluginPNG), (encoded("public.jpeg", side: 8), .pluginJPEG)]
        var random: UInt64 = 0x727b_1aa7_06d8_3642
        for i in 0..<512 {
            var (bytes, format) = seeds[i % seeds.count]
            random ^= random << 13
            random ^= random >> 7
            random ^= random << 17
            let offset = Int(random % UInt64(bytes.count))
            if i.isMultiple(of: 2) {
                bytes[offset] ^= UInt8(truncatingIfNeeded: random >> 32)
            } else {
                bytes = bytes.prefix(offset)
            }
            let options = ImageDecodeOptions(maxPixelSize: 1024, format: format)
            if let reply = ImageDecodeEngine.decode(bytes, options: options), reply.2["status"] == nil {
                let result = ImageDecodeResult(surface: reply.0, pixels: reply.1, metadata: reply.2, maximumPixelSize: 1024, expectsPixels: true)
                XCTAssertEqual(result?.typeIdentifier, format.pluginImageType)
                XCTAssertEqual(result?.frameCount, 1)
            }
        }
    }

    private func gzip(_ data: Data) -> Data {
        var stream = z_stream()
        XCTAssertEqual(deflateInit2_(&stream, 6, Z_DEFLATED, 31, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)), Z_OK)
        defer { deflateEnd(&stream) }
        var output = Data(count: data.count * 2 + 1024)
        let status = data.withUnsafeBytes { input in
            output.withUnsafeMutableBytes { destination in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = destination.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(destination.count)
                return deflate(&stream, Z_FINISH)
            }
        }
        XCTAssertEqual(status, Z_STREAM_END)
        output.count = Int(stream.total_out)
        return output
    }

    func testCompressedImagesInflateOnlyInsideService() throws {
        let png = encoded()
        let expected = try XCTUnwrap(remote(png, options: ImageDecodeOptions(maxPixelSize: 64))?.image)
        let actual = try XCTUnwrap(remote(gzip(png), options: ImageDecodeOptions(maxPixelSize: 64))?.image)
        XCTAssertEqual(actual.dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"24\"><path fill=\"black\" d=\"M0 0 H32 V24 H0 Z\"/></svg>".utf8)
        var options = ImageDecodeOptions(maxPixelSize: 32, format: .svgNano)
        options.size = CGSize(width: 32, height: 24)
        XCTAssertNotNil(remote(gzip(svg), options: options)?.image)
        XCTAssertNil(remote(gzip(png).dropLast()))
        var corrupt = gzip(png)
        corrupt[corrupt.count - 8] ^= 1
        XCTAssertNil(remote(corrupt))
        XCTAssertNil(remote(gzip(Data(repeating: 0, count: 8 * 1024 * 1024 + 1))))
    }

    private func remote(_ data: Data, options: ImageDecodeOptions = ImageDecodeOptions()) -> ImageDecodeResult? {
        let done = expectation(description: "decoded")
        var result: ImageDecodeResult?
        client.decode(data, options: options) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 15)
        return result
    }

    func testImageIOAndWebPMatchLocalPixelsAcrossXPC() throws {
        let inputs = [encoded(), encoded("public.jpeg"), try XCTUnwrap(convertToWebP(bitmap(512), 90))]
        for data in inputs {
            let options = ImageDecodeOptions(maxPixelSize: 64)
            let local = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options))
            let expected = try XCTUnwrap(ImageDecodeResult(surface: local.0, pixels: local.1, metadata: local.2)?.image)
            let result = try XCTUnwrap(remote(data, options: options))
            let image = try XCTUnwrap(result.image)
            XCTAssertEqual(image.width, 64)
            XCTAssertEqual(image.height, 64)
            XCTAssertEqual(image.dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
        }
    }

    func testProbeReturnsOriginalSizeWithoutPixels() throws {
        let result = try XCTUnwrap(remote(encoded(side: 320), options: ImageDecodeOptions(probeOnly: true)))
        XCTAssertNil(result.image)
        XCTAssertEqual(result.originalSize, CGSize(width: 320, height: 320))
        XCTAssertEqual(result.frameCount, 1)
        XCTAssertEqual(result.typeIdentifier, "public.png")
    }

    func testCacheIsTheOnlySynchronousMainThreadPath() throws {
        let data = encoded()
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertNil(client.decodeSynchronously(data))
        _ = try XCTUnwrap(remote(data))
        XCTAssertNotNil(client.decodeSynchronously(data)?.image)
    }

    func testMainThreadUsesLargeRetainedCacheIdentityWithoutScanningNewPayloads() throws {
        var data = encoded()
        data.append(Data(repeating: 0, count: ImageDecodeLimits.maximumMainThreadLookupBytes))
        _ = try XCTUnwrap(remote(data))
        XCTAssertNotNil(client.decodeSynchronously(data)?.image)
        let copy = data.withUnsafeBytes { Data(bytes: $0.baseAddress!, count: $0.count) }
        XCTAssertNil(client.decodeSynchronously(copy))
        XCTAssertNotNil(remote(copy)?.image)
        XCTAssertNotNil(client.decodeSynchronously(copy)?.image)
    }

    func testIdentityIndexDoesNotKeepLookupPayloadsAlive() throws {
        var data = encoded()
        data.append(Data(repeating: 0, count: ImageDecodeLimits.maximumMainThreadLookupBytes))
        _ = try XCTUnwrap(remote(data))
        let freed = expectation(description: "the lookup copy is freed once its owner lets go")
        try autoreleasepool {
            let bytes = UnsafeMutableRawPointer.allocate(byteCount: data.count, alignment: 16)
            data.copyBytes(to: bytes.assumingMemoryBound(to: UInt8.self), count: data.count)
            let copy = Data(bytesNoCopy: bytes, count: data.count, deallocator: .custom { pointer, _ in
                pointer.deallocate()
                freed.fulfill()
            })
            XCTAssertNil(client.decodeSynchronously(copy))
            XCTAssertNotNil(try XCTUnwrap(remote(copy)).image)
            XCTAssertNotNil(client.decodeSynchronously(copy)?.image)
        }
        wait(for: [freed], timeout: 2)
        let other = data.withUnsafeBytes { Data(bytes: $0.baseAddress!, count: $0.count) }
        XCTAssertNil(client.decodeSynchronously(other))
    }

    func testIdentityLookupMissesADifferentPayloadReusingTheSameAddress() throws {
        var data = encoded()
        data.append(Data(repeating: 0, count: ImageDecodeLimits.maximumMainThreadLookupBytes))
        _ = try XCTUnwrap(remote(data))
        let count = data.count
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: count, alignment: 16)
        defer { buffer.deallocate() }
        data.copyBytes(to: buffer.assumingMemoryBound(to: UInt8.self), count: count)
        let first = Data(bytesNoCopy: buffer, count: count, deallocator: .none)
        XCTAssertNotNil(try XCTUnwrap(remote(first)).image)
        XCTAssertNotNil(client.decodeSynchronously(first)?.image)

        let window = 64
        let oldWindows = (0 ..< 8).map { (count - window) * $0 / 7 }
        let changed = [100, 4096 + (count - 8192 - window) * 15 / 31 + 10, count - 100]
        for offset in changed {
            XCTAssertFalse(oldWindows.contains { offset >= $0 && offset < $0 + window })
            buffer.storeBytes(of: buffer.load(fromByteOffset: offset, as: UInt8.self) ^ 0x5A, toByteOffset: offset, as: UInt8.self)
            let other = Data(bytesNoCopy: buffer, count: count, deallocator: .none)
            XCTAssertNil(client.decodeSynchronously(other), "offset \(offset)")
            buffer.storeBytes(of: buffer.load(fromByteOffset: offset, as: UInt8.self) ^ 0x5A, toByteOffset: offset, as: UInt8.self)
        }
        XCTAssertNotNil(client.decodeSynchronously(Data(bytesNoCopy: buffer, count: count, deallocator: .none))?.image)
    }

    func testCachedBatchPreparationCompletesInSamePass() throws {
        let data = encoded()
        let options = ImageDecodeOptions(maxPixelSize: 64)
        _ = try XCTUnwrap(remote(data, options: options))
        var inline = false
        client.prefetchBatch([(data, options), (data, options)]) { inline = true }
        XCTAssertTrue(inline)
    }

    func testQueuedRequestsAreAdmittedBeforeTheirPayloadsAreCaptured() {
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        var first = true
        let client = ImageDecodeClient(cachesResults: false) {
            if first { first = false; entered.signal(); release.wait() }
            return nil
        }
        let completed = expectation(description: "all admitted and refused calls finish")
        completed.expectedFulfillmentCount = 100
        let payload = Data(repeating: 1, count: 9 * 1024 * 1024)
        client.decode(payload) { _ in completed.fulfill() }
        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
        for _ in 1 ..< 100 { client.decode(payload) { _ in completed.fulfill() } }
        XCTAssertEqual(client.admittedRequestCount, 14)
        XCTAssertEqual(client.admittedRequestBytes, 14 * payload.count)
        release.signal()
        wait(for: [completed], timeout: 15)
    }

    func testAdmissionIncludesTrustedSlotPixels() throws {
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        var first = true
        let client = ImageDecodeClient(cachesResults: false) {
            if first { first = false; entered.signal(); release.wait() }
            return nil
        }
        let slot = try XCTUnwrap(ImageDecodeSVGSlot(image: bitmap(1024), pattern: false))
        var options = ImageDecodeOptions(format: .svgNano)
        options.svgSlots = Array(repeating: slot, count: 4)
        let payload = Data([1])
        let completed = expectation(description: "slot requests completed")
        completed.expectedFulfillmentCount = 20
        client.decode(payload, options: options) { _ in completed.fulfill() }
        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
        for _ in 1 ..< 20 { client.decode(payload, options: options) { _ in completed.fulfill() } }
        XCTAssertEqual(client.admittedRequestCount, 7)
        XCTAssertEqual(client.admittedRequestBytes, 7 * (16 * 1024 * 1024 + 1))
        release.signal()
        wait(for: [completed], timeout: 15)
    }

    func testServiceFailsClosedWithoutSandbox() {
        let session = ImageDecodeSession(sandboxed: false)
        var answered = false
        session.decode(encoded(), options: ImageDecodeOptions().dictionary, slot: 0) { surface, pixels, metadata in
            XCTAssertNil(surface)
            XCTAssertNil(pixels)
            XCTAssertNil(metadata)
            answered = true
        }
        XCTAssertTrue(answered)
    }

    func testMalformedAndTruncatedInputsFailWithoutFallback() {
        XCTAssertNil(remote(Data("not an image".utf8)))
        let data = encoded()
        for length in [1, 8, 16, 32] { XCTAssertNil(remote(data.prefix(length))) }
    }

    func testHostRejectsMalformedSurfacesAndMetadata() throws {
        let output = try XCTUnwrap(ImageDecodeEngine.decode(encoded()))
        let surface = output.0
        XCTAssertNotNil(ImageDecodeResult(surface: surface, pixels: output.1, metadata: output.2))
        var metadata = output.2 as! [String: Any]
        for invalid in [0, -1, Int.max] {
            metadata["width"] = invalid
            XCTAssertNil(ImageDecodeResult(surface: surface, pixels: output.1, metadata: metadata as NSDictionary))
        }
        if let invalidSurface = IOSurface(properties: [.width: 32, .height: 32, .bytesPerElement: 1, .bytesPerRow: 32, .pixelFormat: 0]) {
            XCTAssertNil(ImageDecodeResult(surface: invalidSurface, metadata: output.2))
        }
        var badPixels = output.2 as! [String: Any]
        badPixels["rowBytes"] = Int.max
        XCTAssertNil(ImageDecodeResult(surface: nil, pixels: Data([0]), metadata: badPixels as NSDictionary))
    }

    func testRequestCapsRejectOverflowAndExtremeSizes() {
        XCTAssertNotNil(DecodeOptions(ImageDecodeOptions(maxPixelSize: 8192).dictionary))
        XCTAssertNil(DecodeOptions(ImageDecodeOptions(maxPixelSize: 8192, format: .svg).dictionary))
        for value in [0, -1, Int.max, 8193] {
            XCTAssertNil(DecodeOptions(ImageDecodeOptions(maxPixelSize: value).dictionary))
        }
        var options = ImageDecodeOptions()
        options.size = CGSize(width: CGFloat.infinity, height: 1)
        XCTAssertNil(DecodeOptions(options.dictionary))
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

    func testWatchdogMarksOnlyOverdueRequest() throws {
        let address = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        address.initialize(to: 0)
        defer { address.deinitialize(count: 1); address.deallocate() }
        var clock: TimeInterval = 0
        var deaths = 0
        let watchdog = ImageDecodeWatchdog(limit: 5, clock: { clock }, terminate: { deaths += 1 })
        watchdog.guarded(marker: address) {
            XCTAssertEqual(address.pointee, 1)
            clock = 6
            watchdog.check()
            XCTAssertEqual(address.pointee, 2)
        }
        XCTAssertEqual(deaths, 1)
        watchdog.check()
        XCTAssertEqual(deaths, 1)
    }

    func testOrientedJPEGMatchesIndependentImageIOReference() throws {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, bitmap(), [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data, nil))
        let reference = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 64] as CFDictionary))
        let context = try XCTUnwrap(CGContext(data: nil, width: reference.width, height: reference.height, bitsPerComponent: 8, bytesPerRow: reference.width * 4, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
        context.draw(reference, in: CGRect(x: 0, y: 0, width: reference.width, height: reference.height))
        let actual = try XCTUnwrap(remote(data as Data, options: ImageDecodeOptions(maxPixelSize: 64)))
        XCTAssertEqual(actual.orientation, 6)
        let expected = try XCTUnwrap(context.makeImage()?.dataProvider?.data as Data?)
        let image = try XCTUnwrap(actual.image)
        let actualPixels = try XCTUnwrap(image.dataProvider?.data as Data?)
        for row in 0 ..< image.height {
            XCTAssertEqual(actualPixels.subdata(in: row * image.bytesPerRow ..< row * image.bytesPerRow + image.width * 4), expected.subdata(in: row * image.width * 4 ..< (row + 1) * image.width * 4))
        }
    }

    func testIncrementalSourceAndFinalSourceReturnMetadata() throws {
        let data = encoded("public.jpeg", side: 320)
        let partial = try XCTUnwrap(remote(data.prefix(data.count - 2), options: ImageDecodeOptions(incremental: true, probeOnly: true)))
        let complete = try XCTUnwrap(remote(data, options: ImageDecodeOptions(probeOnly: true)))
        XCTAssertEqual(partial.originalSize, complete.originalSize)
        XCTAssertNotNil(remote(data, options: ImageDecodeOptions(incremental: true))?.image)
    }

    func testAnimatedWebPFramesAndDurations() throws {
        func little(_ value: Int, bytes: Int) -> Data { return Data((0 ..< bytes).map { UInt8((value >> ($0 * 8)) & 255) }) }
        func chunk(_ name: String, _ data: Data) -> Data {
            return Data(name.utf8) + little(data.count, bytes: 4) + data + (data.count % 2 == 0 ? Data() : Data([0]))
        }
        let first = try XCTUnwrap(convertToWebP(bitmap(32), 90))
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
        context.setFillColor(CGColor(red: 0.9, green: 0.7, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let second = try XCTUnwrap(convertToWebP(try XCTUnwrap(context.makeImage()), 90))
        var body = Data("WEBP".utf8)
        body += chunk("VP8X", Data([2, 0, 0, 0]) + little(31, bytes: 3) + little(31, bytes: 3))
        body += chunk("ANIM", Data(repeating: 0, count: 6))
        for (frame, duration) in [(first, 40), (second, 120)] {
            let header = Data(repeating: 0, count: 6) + little(31, bytes: 3) + little(31, bytes: 3) + little(duration, bytes: 3) + Data([2])
            body += chunk("ANMF", header + frame.dropFirst(12))
        }
        let data = Data("RIFF".utf8) + little(body.count, bytes: 4) + body
        let decoder = try XCTUnwrap(WebPImageDecoder(data: data, scale: 1))
        XCTAssertEqual(decoder.frameCount, 2)
        var previous: Data?
        for index in 0 ..< 2 {
            let result = try XCTUnwrap(remote(data, options: ImageDecodeOptions(frameIndex: index, format: .webP)))
            XCTAssertEqual(result.frameCount, 2)
            XCTAssertEqual((result.properties["duration"] as? NSNumber)?.doubleValue, decoder.frameDuration(at: UInt(index)))
            let pixels = try XCTUnwrap(result.image?.dataProvider?.data as Data?)
            if let previous = previous { XCTAssertNotEqual(previous, pixels) }
            previous = pixels
        }
    }

    func testSVGAndPreparedBounds() throws {
        let data = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"32\" height=\"24\"><path fill=\"black\" d=\"M0 0 H32 V24 H0 Z\"/></svg>".utf8)
        var options = ImageDecodeOptions(maxPixelSize: 32, format: .svgNano)
        options.size = CGSize(width: 32, height: 24)
        let result = try XCTUnwrap(remote(data, options: options))
        XCTAssertEqual(result.image?.width, 32)
        XCTAssertEqual(result.image?.height, 24)
        options.format = .svgPrepared
        for malformed in [Data(), Data([1, 2, 3]), Data([32, 0, 0, 0, 24, 0, 0, 0, 6, 0])] {
            XCTAssertNil(remote(malformed, options: options))
        }
        let header = Data([32, 0, 0, 0, 24, 0, 0, 0])
        XCTAssertTrue(ImageDecodeEngine.validPreparedSVG(header))
        for command in UInt8(0) ... UInt8(255) {
            let result = ImageDecodeEngine.validPreparedSVG(header + Data([command]))
            XCTAssertEqual(result, [3, 7, 8, 9, 10].contains(command))
        }
    }

    func testPerKeyMetadataFilteringKeepsGPSAndRejectsInvalidBranches() throws {
        let gps: [String: Any] = ["Latitude": 33.4, "LatitudeRef": "S", "Longitude": 70.7, "LongitudeRef": "W"]
        var deep: [String: Any] = ["value": 1]
        for _ in 0 ..< 6 { deep = ["nested": deep] }
        let invalidValues: [Any] = [deep, ["note": String(repeating: "x", count: 1025)], ["value": Double.nan], ["values": (0 ..< 257).map { _ in 1 }]]
        for invalid in invalidValues {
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
    }

    func testPerKeyMetadataFilteringSharesTheAggregateLimits() throws {
        let leaf = Dictionary(uniqueKeysWithValues: (0 ..< 128).map { (String($0), "x") })
        let tooManyNodes = Dictionary(uniqueKeysWithValues: (0 ..< 40).map { (String($0), leaf) })
        let tooManyBytes = Dictionary(uniqueKeysWithValues: (0 ..< 128).map { (String($0), ["a": String(repeating: "x", count: 1024), "b": String(repeating: "y", count: 1024)]) })
        for properties in [tooManyNodes, tooManyBytes] {
            let filtered = try XCTUnwrap(ImageDecodeLimits.filteredProperties(properties, skippingInvalidProperties: true))
            XCTAssertLessThan(filtered.count, properties.count)
            XCTAssertNotNil(ImageDecodeLimits.filteredProperties(filtered))
        }
        XCTAssertNil(ImageDecodeLimits.filteredProperties(Dictionary(uniqueKeysWithValues: (0 ..< 129).map { (String($0), 1) }), skippingInvalidProperties: true))
    }

    func testMetadataRejectsNonfiniteAndOversizedValues() throws {
        XCTAssertNil(ImageDecodeLimits.filteredProperties(["bad": Double.infinity]))
        XCTAssertNil(ImageDecodeLimits.filteredProperties(["bad": Double.nan]))
        let output = try XCTUnwrap(ImageDecodeEngine.decode(encoded()))
        var metadata = output.2 as! [String: Any]
        metadata["properties"] = ["duration": Double.nan]
        XCTAssertNil(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: metadata as NSDictionary))
        metadata = output.2 as! [String: Any]
        metadata["frameCount"] = Int.max
        metadata["rowBytes"] = 1
        XCTAssertNil(ImageDecodeResult(surface: nil, pixels: Data([0]), metadata: metadata as NSDictionary))
        let leaf = Dictionary(uniqueKeysWithValues: (0 ..< 128).map { (String($0), "x") })
        let oversized = Dictionary(uniqueKeysWithValues: (0 ..< 40).map { (String($0), leaf) })
        XCTAssertNil(ImageDecodeLimits.filteredProperties(oversized))
    }

    func testScreenfulBatchExceedsActiveSlotsWithoutDroppingImages() {
        let uncached = client.uncached()
        let thumbnails = (0 ..< 30).map { _ in (encoded("public.jpeg", side: 320), ImageDecodeOptions(maxPixelSize: 320)) }
        let avatars = (0 ..< 30).map { _ in (encoded("public.jpeg", side: 64), ImageDecodeOptions(maxPixelSize: 64)) }
        let done = expectation(description: "screenful")
        uncached.decodeBatch(thumbnails + avatars) { results in
            XCTAssertEqual(results.count, 60)
            XCTAssertTrue(results.prefix(30).allSatisfy { $0?.image?.width == 320 })
            XCTAssertTrue(results.suffix(30).allSatisfy { $0?.image?.width == 64 })
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
        XCTAssertEqual(uncached.admittedRequestCount, 0)
        XCTAssertEqual(uncached.admittedRequestBytes, 0)
    }

    func testIndependentConnectionsCompleteContendingScreenfulsWithoutBlankImages() {
        let second = client.uncached()
        let data = encoded(side: 640)
        let values = (0 ..< 60).map { index -> (Data, ImageDecodeOptions) in
            var distinct = data
            distinct.append(UInt8(index))
            return (distinct, ImageDecodeOptions(maxPixelSize: 320))
        }
        let done = expectation(description: "both connections complete every image")
        done.expectedFulfillmentCount = 2
        for client in [client!, second] {
            client.decodeBatch(values) { results in
                XCTAssertEqual(results.count, 60)
                XCTAssertTrue(results.allSatisfy { $0?.image?.width == 320 })
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 15)
        withExtendedLifetime(second) {}
    }

    func testDefaultSizeBatchUsesActualSourceDimensions() {
        let data = encoded(side: 64)
        let values = (0 ..< 60).map { _ in (data, ImageDecodeOptions()) }
        let done = expectation(description: "default screen keeps every small image")
        let uncached = client.uncached()
        uncached.decodeBatch(values) { results in
            XCTAssertEqual(results.count, 60)
            XCTAssertTrue(results.allSatisfy { $0?.image?.width == 64 })
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
        withExtendedLifetime(uncached) {}
    }

    func testInvalidBatchEntryDoesNotFailValidEntries() {
        let data = encoded(side: 64)
        let done = expectation(description: "only the invalid entry fails")
        client.decodeBatch([(data, ImageDecodeOptions()), (data, ImageDecodeOptions(maxPixelSize: 0)), (data, ImageDecodeOptions())]) { results in
            XCTAssertEqual(results.count, 3)
            XCTAssertEqual(results[0]?.image?.width, 64)
            XCTAssertNil(results[1])
            XCTAssertEqual(results[2]?.image?.width, 64)
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
    }

    func testQueuedCountIsBoundedIndependentlyOfActiveSlots() {
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        var first = true
        let client = ImageDecodeClient(cachesResults: false) {
            if first { first = false; entered.signal(); release.wait() }
            return nil
        }
        let completed = expectation(description: "bounded queue")
        completed.expectedFulfillmentCount = 200
        client.decode(Data([1])) { _ in completed.fulfill() }
        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
        for _ in 1 ..< 200 { client.decode(Data([1])) { _ in completed.fulfill() } }
        XCTAssertEqual(client.admittedRequestCount, ImageDecodeLimits.maximumQueued)
        release.signal()
        wait(for: [completed], timeout: 15)
    }

    func testMainThreadNeverStartsConnectionOrWaitsForColdDecode() {
        var connected = false
        let client = ImageDecodeClient { connected = true; return nil }
        let data = encoded()
        let started = ProcessInfo.processInfo.systemUptime
        XCTAssertNil(client.decodeSynchronously(data))
        XCTAssertFalse(connected)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 0.1)
    }

    func testConcurrentBatchCompletesAndReconnects() throws {
        let data = encoded()
        let done = expectation(description: "batch")
        client.decodeBatch((0 ..< 8).map { _ in (data, ImageDecodeOptions(maxPixelSize: 64)) }) { results in
            XCTAssertEqual(results.count, 8)
            XCTAssertTrue(results.allSatisfy { $0?.image?.width == 64 })
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
        service.invalidateAll()
        XCTAssertNotNil(remote(encoded(side: 320))?.image)
    }
}
