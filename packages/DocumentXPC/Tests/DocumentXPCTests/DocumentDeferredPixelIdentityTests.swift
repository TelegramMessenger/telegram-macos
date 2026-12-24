import XCTest
import AppKit
import CommonCrypto
import IOSurface
import BoundedMemory
import PlatformRasterMac
@testable import DocumentXPC

final class DocumentDeferredPixelIdentityTests: XCTestCase {
    func testRecognitionReservesBothAlignedSurfacesBeforeSubmitting() throws {
        let helper = FakeDocumentHelper(), client = helper.client()
        let image = try makeTestImage(width: 71, height: 197)
        let full = try recognitionSurface(image)
        let strip = try XCTUnwrap(DocumentLimits.makeSurface(width: image.width, height: 64))
        let remaining = DocumentLimits.maximumPendingBytes - full.allocationSize - strip.allocationSize
        XCTAssertTrue(client.requests.reserve(remaining + 1))
        XCTAssertNil(awaitCallback { client.recognize(image: image, mode: .text, completion: $0) })
        XCTAssertTrue(helper.requests.isEmpty)
        client.requests.release(remaining + 1)
        XCTAssertTrue(client.requests.reserve(remaining))
        XCTAssertNotNil(awaitCallback { client.recognize(image: image, mode: .text, completion: $0) })
        XCTAssertEqual(helper.requests.count, 1)
        client.requests.release(remaining)
        XCTAssertEqual(client.requests.usage.bytes, 0)
    }

    func testInputSurfacesMatchPackedPixelsAndClearRowAndPagePadding() throws {
        let device = CGColorSpaceCreateDeviceRGB()
        let alignment = DocumentLimits.alignedRow(width: 1) / 4
        let sizes = [(1, 8192), (max(1, alignment - 1), 63), (alignment, 64), (alignment + 1, 65), (4096, 1), (8192, 1)]
        for space in [device, try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))] {
            for bgra in [false, true] {
                for (width, height) in sizes {
                    let image = try makeTestImage(width: width, height: height, space: space, bgra: bgra) { context in
                        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 0.5))
                        context.fill(CGRect(x: 0, y: 0, width: (width + 1) / 2, height: (height + 1) / 2))
                    }
                    let surface: IOSurface
                    let target: CGColorSpace
                    if width <= DocumentSubjectWire.maximumSide && height <= DocumentSubjectWire.maximumSide {
                        let helper = FakeDocumentHelper(), client = helper.client()
                        XCTAssertNil(awaitCallback { client.liftSubject(image: image, point: nil, completion: $0) })
                        let request = try XCTUnwrap(helper.requests.first)
                        target = try XCTUnwrap(DocumentSubjectWire.decode(XCTUnwrap(request.copyData())))
                        XCTAssertTrue(CFEqual(space, target))
                        surface = try XCTUnwrap(request.surface)
                        XCTAssertTrue(client.requests.usage == (0, 0))
                    } else {
                        surface = try recognitionSurface(image)
                        target = device
                    }
                    XCTAssertEqual(surface.pixelFormat, bgra ? 0x42475241 : 0x52474241)
                    XCTAssertEqual(surface.bytesPerRow, IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4))
                    XCTAssertEqual(surface.allocationSize, NSRoundUpToMultipleOfPageSize(surface.bytesPerRow * height))
                    let packed = try XCTUnwrap(image.bytes(in: target, bgra ? .bgra : .rgba, limit: surface.allocationSize))
                    var expected = Data(count: surface.allocationSize)
                    for row in 0 ..< height {
                        let start = row * surface.bytesPerRow
                        expected.replaceSubrange(start ..< start + width * 4, with: packed[row * width * 4 ..< (row + 1) * width * 4])
                    }
                    XCTAssertEqual(SurfaceBytes.copy(surface, offset: 0, count: surface.allocationSize), expected)
                }
            }
        }
    }

    func testMismatchedAllocationsAreNeitherDrawnNorSubmittedAndReturnTheirBudget() throws {
        let image = try makeTestImage(width: 7, height: 3)
        let row = DocumentLimits.alignedRow(width: image.width)
        let wrong = try [
            XCTUnwrap(DocumentLimits.makeSurface(width: 6, height: 3)),
            XCTUnwrap(DocumentLimits.makeSurface(width: 7, height: 2)),
            XCTUnwrap(DocumentLimits.makeSurface(width: 7, height: 3, bgra: true)),
            XCTUnwrap(IOSurface(properties: [.width: 7, .height: 3, .bytesPerElement: 4, .bytesPerRow: row * 2, .pixelFormat: 0x52474241])),
            XCTUnwrap(IOSurface(properties: [.width: 7, .height: 3, .bytesPerElement: 4, .bytesPerRow: row, .allocSize: NSPageSize() * 2, .pixelFormat: 0x52474241]))
        ]
        let next = Locked<IOSurface?>(nil)
        let raster = DocumentInputRaster(allocate: { _, _, _, _ in next.current })
        let helper = FakeDocumentHelper()
        let client = DocumentClient(name: "test", poisonFile: nil, parts: .vision, lossBudget: DocumentLossBudget(), recognition: nil, raster: raster) { helper.transport }
        XCTAssertNil(awaitCallback { client.recognize(image: image, mode: .text, completion: $0) })
        for surface in wrong {
            XCTAssertTrue(DocumentLimits.validSurface(surface))
            let sentinel = Data(repeating: 0x57, count: surface.allocationSize)
            XCTAssertTrue(SurfaceBytes.write(sentinel, to: surface, at: 0))
            next.withLock { $0 = surface }
            XCTAssertNil(awaitCallback { client.recognize(image: image, mode: .text, completion: $0) })
            XCTAssertNil(awaitCallback { client.liftSubject(image: image, point: nil, completion: $0) })
            XCTAssertTrue(client.requests.usage == (0, 0))
            XCTAssertTrue(helper.requests.isEmpty)
            XCTAssertEqual(SurfaceBytes.copy(surface, offset: 0, count: sentinel.count), sentinel)
        }
        next.withLock { $0 = DocumentLimits.makeSurface(width: 7, height: 3) }
        XCTAssertNotNil(awaitCallback { client.recognize(image: image, mode: .text, completion: $0) })
        XCTAssertEqual(helper.calls, 1)
        XCTAssertTrue(client.requests.usage == (0, 0))
    }

    func testCancellationDuringAllocationReturnsTheReservationWithoutSubmitting() throws {
        let image = try makeTestImage(width: 71, height: 197, bgra: true)
        let started = expectation(description: "allocating"), resume = DispatchSemaphore(value: 0)
        let surface = try XCTUnwrap(DocumentLimits.makeSurface(width: image.width, height: image.height, bgra: true))
        let raster = DocumentInputRaster(allocate: { _, _, _, _ in
            started.fulfill()
            XCTAssertEqual(resume.wait(timeout: .now() + 3), .success)
            return surface
        })
        let helper = FakeDocumentHelper()
        let client = DocumentClient(name: "test", poisonFile: nil, parts: .vision, lossBudget: DocumentLossBudget(), recognition: nil, raster: raster) { helper.transport }
        let cancellation = client.liftSubject(image: image, point: nil) { _ in XCTFail("cancelled input delivered") }
        wait(for: [started], timeout: 2)
        let pixels = try XCTUnwrap(DocumentPixelLayout(image))
        let profile = try XCTUnwrap(DocumentSubjectWire.transport(image.colorSpace))
        XCTAssertEqual(client.requests.usage.bytes, profile.data.count + pixels.surfaceBytes + pixels.scratchBytes)
        cancellation.cancel()
        resume.signal()
        awaitTrue("reservation released") { client.requests.usage == (0, 0) }
        XCTAssertTrue(helper.requests.isEmpty)
        XCTAssertEqual(SurfaceBytes.copy(surface, offset: 0, count: surface.allocationSize), Data(count: surface.allocationSize))
    }

    private func context(width: Int = 71, height: Int = 41) throws -> CGContext {
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return context
    }

    private func digest(prefix: String, context: CGContext) throws -> Data {
        var hash = CC_SHA256_CTX()
        CC_SHA256_Init(&hash)
        let header = Array(prefix.utf8CString)
        CC_SHA256_Update(&hash, header, CC_LONG(header.count))
        let pixels = [UInt8](try XCTUnwrap(context.makeImage()?.dataProvider?.data) as Data)
        XCTAssertEqual(pixels.count, context.bytesPerRow * context.height)
        CC_SHA256_Update(&hash, pixels, CC_LONG(pixels.count))
        var result = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&result, &hash)
        return Data(result)
    }

    func testDeferredDigestDeterminismNamespacesAndMutationIsolation() throws {
        let image = try XCTUnwrap(context().makeImage())
        let transport = try context()
        transport.clear(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        transport.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let expected = try digest(prefix: "vision:71:41", context: transport)
        XCTAssertEqual(DocumentDigest.pixels(image, prefix: "vision:71:41"), expected)
        let other = try XCTUnwrap(context(width: 72).makeImage())
        XCTAssertNotEqual(expected, DocumentDigest.pixels(other, prefix: "vision:72:41"))
        XCTAssertNotEqual(expected, DocumentDigest.pixels(image, prefix: "native-pixels:71:41"))
    }

    func testCopyStagingStreamsTilesAndMatchesSixKDigestWithReusableScratch() throws {
        for space in [CGColorSpaceCreateDeviceRGB(), try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))] {
            for alpha in [CGImageAlphaInfo.premultipliedLast, .premultipliedFirst, .noneSkipLast] {
                let source = try XCTUnwrap(CGContext(data: nil, width: 71, height: 41, bitsPerComponent: 8, bytesPerRow: 320, space: space, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
                for x in 0 ..< 71 {
                    source.setFillColor(CGColor(red: CGFloat(x) / 71, green: 0.37, blue: 0.91, alpha: CGFloat(x) / 71))
                    source.fill(CGRect(x: x, y: 0, width: 1, height: 31))
                }
                let image = try XCTUnwrap(source.makeImage())
                let original = try context(), staged = try context()
                for bitmap in [original, staged] { bitmap.clear(CGRect(x: 0, y: 0, width: image.width, height: image.height)) }
                original.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                staged.setBlendMode(.copy)
                staged.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                XCTAssertEqual(try digest(prefix: "pixels", context: staged), try digest(prefix: "pixels", context: original))
            }
        }
        let tallSrc = try context(height: 197)
        for y in 0 ..< tallSrc.height {
            tallSrc.setFillColor(CGColor(red: CGFloat(y % 251) / 251, green: 0.37, blue: 0.91, alpha: CGFloat(y % 127) / 127))
            tallSrc.fill(CGRect(x: 0, y: y, width: tallSrc.width, height: 1))
        }
        let tall = try XCTUnwrap(tallSrc.makeImage())
        let canonical = try context(height: 197)
        canonical.clear(CGRect(x: 0, y: 0, width: tall.width, height: tall.height))
        canonical.draw(tall, in: CGRect(x: 0, y: 0, width: tall.width, height: tall.height))
        let expectedTall = try digest(prefix: "vision:71:197", context: canonical)
        XCTAssertEqual(DocumentDigest.pixels(tall, prefix: "vision:71:197"), expectedTall)
        XCTAssertEqual(DocumentPixelLayout(tall)?.scratchBytes, NSRoundUpToMultipleOfPageSize(canonical.bytesPerRow * 64))

        let sixK = try XCTUnwrap(context(width: 6000, height: 3375).makeImage())
        let sixKCanonical = try context(width: 6000, height: 3375)
        sixKCanonical.clear(CGRect(x: 0, y: 0, width: sixK.width, height: sixK.height))
        sixKCanonical.draw(sixK, in: CGRect(x: 0, y: 0, width: sixK.width, height: sixK.height))
        XCTAssertEqual(DocumentDigest.pixels(sixK, prefix: "vision:6000:3375"), try digest(prefix: "vision:6000:3375", context: sixKCanonical))
    }

    func testPixelInitializationChannelOrderAndStaging() throws {
        let cases: [(CGImageAlphaInfo, CGBitmapInfo, Bool)] = [
            (.premultipliedFirst, .byteOrder32Little, true), (.noneSkipFirst, .byteOrder32Little, true),
            (.premultipliedLast, .byteOrder32Big, false), (.premultipliedFirst, .byteOrder32Big, false)
        ]
        for (alpha, order, bgra) in cases {
            let info = alpha.rawValue | order.rawValue
            let c = try XCTUnwrap(CGContext(data: nil, width: 71, height: 15, bitsPerComponent: 8, bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info))
            XCTAssertEqual(try recognitionSurface(XCTUnwrap(c.makeImage())).pixelFormat, bgra ? 0x42475241 : 0x52474241)
        }
        for width in [1, 127, 300] {
            let height = 15
            let image = try makeTestImage(width: width, height: height) { c in
                c.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.1, alpha: 0.25))
                c.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            }
            let surface = try recognitionSurface(image)
            let row = surface.bytesPerRow, allocation = surface.allocationSize
            let rendered = try XCTUnwrap(image.bytes(in: CGColorSpaceCreateDeviceRGB(), bytesPerRow: row, limit: allocation))
            XCTAssertEqual(SurfaceBytes.copy(surface, offset: 0, count: allocation), rendered + Data(count: allocation - rendered.count))
        }
        let large = Data((0 ..< 200_001).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        XCTAssertEqual(DocumentDigest.bytes(Data(), prefix: "pdf").base64EncodedString(), "AK4pWmqGtR2dtE8raJPcCHB38P6mxvSjkFbEs1L1ehg=")
        XCTAssertEqual(DocumentDigest.bytes(large, prefix: "pdf").base64EncodedString(), "n5GKmJJ9JQkWz+LVKoQa5uHr0c7axd1UB9FYHDMCpp8=")
        XCTAssertEqual(DocumentDigest.bytes(large.dropFirst(7), prefix: "pdf").base64EncodedString(), "C5nmKPpNEfqLheqHgstogAwsI6bDQcFEXV5Cf5kMo3E=")
    }

    #if DEBUG
    func testADisplayProfileIsNamedByTheDigestOfItsBytes() throws {
        for name in [CGColorSpace.adobeRGB1998, CGColorSpace.rommrgb, CGColorSpace.itur_2020] {
            let space = try XCTUnwrap(CGColorSpace(name: name))
            let profile = try [UInt8](XCTUnwrap(space.copyICCData()) as Data)
            var expected = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
            CC_SHA256(profile, CC_LONG(profile.count), &expected)
            DocumentReceivedPDFWire.testDisplayColorSpace = { space }
            defer { DocumentReceivedPDFWire.testDisplayColorSpace = nil }
            let image = try makeTestImage(width: 16, height: 12, space: space)
            let page = try XCTUnwrap(DocumentReceivedPDFWire.encodeSurface(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 16, height: 12)), image: image))
            XCTAssertEqual(page.metadata[24 ..< 28], Data(repeating: 255, count: 4))
            XCTAssertEqual(page.metadata[28 ..< 60], Data(expected))
            var forged = page.metadata
            forged[28] ^= 1
            XCTAssertNotNil(DocumentReceivedPDFWire.decode(metadata: page.metadata, surface: page.surface))
            XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: forged, surface: page.surface))
        }
    }
    #endif
}
