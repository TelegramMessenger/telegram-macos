import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer
import BoundedMemory

final class DocumentReceivedPDFSharedSurfaceTests: XCTestCase {
    private final class LeaseSurface {
        var inUse = false
        var onDeinit: (() -> Void)?
        deinit { onDeinit?() }
    }

    private func requireSurface() throws {
        try XCTSkipIf(DocumentLimits.makeSurface(width: 8, height: 8) == nil, "IOSurface allocation unavailable")
    }

    private func specimen(width: Int = 401, height: Int = 603, half: Bool = true) throws -> CGImage {
        let space = half ? CGColorSpace(name: CGColorSpace.extendedLinearSRGB)! : CGColorSpaceCreateDeviceRGB()
        return try makeTestImage(width: width, height: height, space: space, bgra: !half, half: half) { context in
            context.setFillColor(CGColor(srgbRed: 0.17, green: 0.43, blue: 0.79, alpha: 0.61))
            context.fillEllipse(in: CGRect(x: 2, y: 1, width: width - 4, height: height - 2))
        }
    }

    private func nativeImage(width: Int = 17, height: Int = 11, half: Bool = false, value: UInt8) throws -> CGImage {
        let bits = half ? 16 : 8, pixelBits = half ? 64 : 32
        let row = width * pixelBits / 8 + 16
        let provider = try XCTUnwrap(CGDataProvider(data: Data(repeating: value, count: row * height) as CFData))
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | (half ? CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : 0)
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: bits, bitsPerPixel: pixelBits, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
    }

    private func encoded(_ image: CGImage, reusing: IOSurface? = nil) throws -> (metadata: Data, surface: IOSurface) {
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: image.width, height: image.height))
        guard let result = DocumentReceivedPDFWire.encodeSurface(metadata: metadata, image: image, reusing: reusing) else { throw XCTSkip("IOSurface allocation unavailable") }
        return result
    }

    func testSurfaceLayoutValidatesGeometryPrecisionAndRejectsOverflowOrPlanar() {
        for pixelBytes in [4, 8] {
            let format: UInt32 = pixelBytes == 8 ? 0x52476841 : 0x42475241
            XCTAssertTrue(DocumentReceivedPDFWire.SurfaceLayout(width: 401, height: 603, pixelBytes: pixelBytes, bytesPerRow: 4096, allocationSize: 4096 * 603 + 4096, planeCount: 0, pixelFormat: format).isValid(width: 401, height: 603, pixelBytes: pixelBytes, format: format))
        }
        for layout in [
            DocumentReceivedPDFWire.SurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 63, allocationSize: 512, planeCount: 0, pixelFormat: 0x52476841),
            DocumentReceivedPDFWire.SurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: 511, planeCount: 0, pixelFormat: 0x52476841),
            DocumentReceivedPDFWire.SurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: Int.max, allocationSize: Int.max, planeCount: 0, pixelFormat: 0x52476841),
            DocumentReceivedPDFWire.SurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: DocumentLimits.maximumPixelBytes + 1, planeCount: 0, pixelFormat: 0x52476841),
            DocumentReceivedPDFWire.SurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: 512, planeCount: 1, pixelFormat: 0x52476841)
        ] {
            XCTAssertFalse(layout.isValid(width: 8, height: 8, pixelBytes: 8, format: 0x52476841))
        }
        let valid = DocumentReceivedPDFWire.SurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: 512, planeCount: 0, pixelFormat: 0x52476841)
        XCTAssertFalse(valid.isValid(width: 9, height: 8, pixelBytes: 8, format: 0x52476841))
        XCTAssertFalse(valid.isValid(width: 8, height: 9, pixelBytes: 8, format: 0x52476841))
        XCTAssertFalse(valid.isValid(width: 8, height: 8, pixelBytes: 4, format: 0x52476841))
        XCTAssertFalse(valid.isValid(width: 8, height: 8, pixelBytes: 8, format: 0x42475241))
        for width in [0, 8193, Int.max] {
            XCTAssertFalse(DocumentReceivedPDFWire.SurfaceLayout(width: width, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: 512, planeCount: 0, pixelFormat: 0x52476841).isValid(width: width, height: 8, pixelBytes: 8, format: 0x52476841))
        }
    }

    func testNativeHalfFloatBGRAPixelsOwnershipAndValidation() throws {
        try requireSurface()
        for half in [true, false] {
            let source = try specimen(half: half)
            let parts = try encoded(source)
            XCTAssertLessThan(parts.metadata.count, 1024)
            let actual = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, surface: parts.surface))
            XCTAssertEqual(actual.image.bitsPerComponent, source.bitsPerComponent)
            XCTAssertEqual(actual.image.bitsPerPixel, source.bitsPerPixel)
            XCTAssertEqual(actual.image.bitmapInfo, source.bitmapInfo)
            XCTAssertEqual(actual.image.colorSpace, source.colorSpace)
            XCTAssertEqual(try activePixels(actual.image), try activePixels(source))
        }
        let source = try specimen(width: 8, height: 8)
        weak var retainedSurface: IOSurface?
        var page: DocumentPDFPage?
        let parts = try autoreleasepool { () -> (metadata: Data, surface: IOSurface) in
            let p = try encoded(source)
            XCTAssertFalse(p.surface.isInUse)
            retainedSurface = p.surface
            page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: p.metadata, surface: p.surface))
            XCTAssertTrue(p.surface.isInUse)
            return p
        }
        XCTAssertNotNil(retainedSurface)
        XCTAssertEqual(try activePixels(try XCTUnwrap(page?.image)), try activePixels(source))
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: parts.metadata, surface: try XCTUnwrap(DocumentLimits.makeSurface(width: 8, height: 8))))
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: Data(parts.metadata.dropLast()), surface: parts.surface))
        var changed = parts.metadata
        changed.replaceSubrange(16 ..< 20, with: [128, 0, 0, 0])
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: changed, surface: parts.surface))
        autoreleasepool { page = nil }
        XCTAssertFalse(parts.surface.isInUse)
    }

    func testSurfaceReuseClearsPaddingProtectsRetainedImagesAndRejectsMismatches() throws {
        for half in [false, true] {
            let first = try encoded(nativeImage(half: half, value: 0x22))
            XCTAssertTrue(SurfaceBytes.write(Data(repeating: 0xff, count: first.surface.allocationSize), to: first.surface, at: 0))
            let image = try nativeImage(half: half, value: 0x44)
            let second = try encoded(image, reusing: first.surface)
            XCTAssertTrue(second.surface === first.surface)
            let activeRow = image.width * image.bitsPerPixel / 8
            for y in 0 ..< image.height {
                let address = y * second.surface.bytesPerRow
                XCTAssertEqual(SurfaceBytes.copy(second.surface, offset: address, count: activeRow), Data(repeating: 0x44, count: activeRow))
                XCTAssertEqual(SurfaceBytes.copy(second.surface, offset: address + activeRow, count: second.surface.bytesPerRow - activeRow), Data(count: second.surface.bytesPerRow - activeRow))
            }
            let end = second.surface.bytesPerRow * second.surface.height
            XCTAssertEqual(SurfaceBytes.copy(second.surface, offset: end, count: second.surface.allocationSize - end), Data(count: second.surface.allocationSize - end))
        }
        let first = try encoded(nativeImage(value: 0x22))
        var page: DocumentPDFPage?
        try autoreleasepool { page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: first.metadata, surface: first.surface)) }
        XCTAssertFalse(try encoded(nativeImage(value: 0x44), reusing: first.surface).surface === first.surface)
        let original = try XCTUnwrap(page?.image.dataProvider?.data) as Data
        for y in 0 ..< first.surface.height {
            XCTAssertEqual(original[y * first.surface.bytesPerRow ..< y * first.surface.bytesPerRow + first.surface.width * 4], Data(repeating: 0x22, count: first.surface.width * 4))
        }
        autoreleasepool { page = nil }
        XCTAssertTrue(try encoded(nativeImage(value: 0x66), reusing: first.surface).surface === first.surface)
        for image in [try nativeImage(width: 18, value: 0x33), try nativeImage(height: 12, value: 0x33), try nativeImage(half: true, value: 0x33)] {
            let result = try encoded(image, reusing: first.surface)
            XCTAssertFalse(result.surface === first.surface)
            XCTAssertEqual(result.surface.width, image.width)
            XCTAssertEqual(result.surface.bytesPerElement, image.bitsPerPixel / 8)
        }
        let bgra = try XCTUnwrap(DocumentLimits.makeSurface(width: 17, height: 11, bgra: true))
        XCTAssertFalse(try encoded(nativeImage(value: 0x44), reusing: bgra).surface === bgra)
    }

    func testSurfaceLeaseRequiresMatchingAcknowledgementUnusedStateAndExpirySafety() {
        let lease = DocumentReceivedPDFSurfaceLease<LeaseSurface>()
        let surface = LeaseSurface()
        surface.inUse = true
        lease.store(surface, request: 2)
        XCTAssertNil(lease.take { _ in true })
        lease.acknowledge(request: 1)
        XCTAssertNil(lease.take { _ in true })
        lease.acknowledge(request: 2)
        XCTAssertNil(lease.take { !$0.inUse })
        surface.inUse = false
        XCTAssertTrue(lease.take { !$0.inUse } === surface)
        XCTAssertNil(lease.take { !$0.inUse })

        weak var old: LeaseSurface?
        autoreleasepool {
            let s = LeaseSurface()
            old = s
            lease.store(s, request: 1)
            lease.acknowledge(request: 1)
        }
        XCTAssertNotNil(old)
        let replacement = LeaseSurface()
        lease.store(replacement, request: 2)
        XCTAssertNil(old)
        lease.acknowledge(request: 1)
        XCTAssertNil(lease.take { _ in true })
        lease.acknowledge(request: 2)
        XCTAssertTrue(lease.take { _ in true } === replacement)

        let expired = expectation(description: "idle surface released")
        let expiring = DocumentReceivedPDFSurfaceLease<LeaseSurface>(lifetime: 0.02)
        autoreleasepool {
            let s = LeaseSurface()
            s.onDeinit = { expired.fulfill() }
            expiring.store(s, request: 1)
        }
        wait(for: [expired], timeout: 1)
        weak var retained: LeaseSurface?
        autoreleasepool {
            let s = LeaseSurface()
            retained = s
            expiring.store(s, request: 2)
        }
        expiring.clear()
        XCTAssertNil(retained)

        let stale = DocumentReceivedPDFSurfaceLease<LeaseSurface>(lifetime: 0.1)
        stale.store(LeaseSurface(), request: 1)
        let fresh = LeaseSurface()
        awaitCallback("replacement stored", timeout: 1) { done in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.07) { stale.store(fresh, request: 2); stale.acknowledge(request: 2); done() }
        }
        awaitCallback("stale expiry passed", timeout: 1) { done in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.06) { XCTAssertTrue(stale.take { _ in true } === fresh); done() }
        }
    }
}
