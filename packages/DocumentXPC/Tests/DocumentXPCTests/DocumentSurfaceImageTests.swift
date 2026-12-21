import XCTest
import AppKit
import CoreGraphics
import CoreVideo
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer
import BoundedMemory
import DocumentNative

private final class OwnedDocumentPixels {
    let storage: NSMutableData
    init(size: Int) { storage = NSMutableData(data: Data((0 ..< size).map { [47, 91, 12, 127][$0 % 4] })) }
    var pixels: NSData { NSData(bytesNoCopy: storage.mutableBytes, length: storage.length) { _, _ in withExtendedLifetime(self) {} } }
}

final class DocumentSurfaceImageTests: XCTestCase {
    private func descriptorContext(width: Int = 71, height: Int = 41, bgra: Bool) throws -> CGContext {
        let row = (width * 4 + 63) & ~63
        let info = bgra ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        let result = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info))
        result.setFillColor(CGColor(srgbRed: 0.7, green: 0.2, blue: 0.9, alpha: 0.4))
        result.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return result
    }

    private func wrapped(_ context: CGContext, bgra: Bool) throws -> CGImage {
        try XCTUnwrap(DocumentSurfaceImage.make(pixels: NSData(bytesNoCopy: XCTUnwrap(context.data), length: context.bytesPerRow * context.height) { _, _ in withExtendedLifetime(context) {} }, width: context.width, height: context.height, bytesPerRow: context.bytesPerRow, bgra: bgra))
    }

    func testServiceProviderRetainsPixelsUntilImageIsReleased() throws {
        weak var owner: OwnedDocumentPixels?
        var image: CGImage? = autoreleasepool {
            let pixels = OwnedDocumentPixels(size: 128)
            owner = pixels
            return DocumentSurfaceImage.make(pixels: pixels.pixels, width: 3, height: 2, bytesPerRow: 64)
        }
        XCTAssertNotNil(image)
        XCTAssertNotNil(owner)
        XCTAssertEqual((image?.dataProvider?.data as Data?)?.count, 128)
        image = nil
        XCTAssertNil(owner)
    }

    func testServiceImageSharesPixelsInBothChannelOrdersWithoutCopying() throws {
        for bgra in [false, true] {
            let pixels = OwnedDocumentPixels(size: 128)
            let image = try XCTUnwrap(DocumentSurfaceImage.make(pixels: pixels.pixels, width: 3, height: 2, bytesPerRow: 64, bgra: bgra))
            XCTAssertEqual(image.width, 3)
            XCTAssertEqual(image.height, 2)
            XCTAssertEqual(image.bytesPerRow, 64)
            XCTAssertEqual(image.alphaInfo, bgra ? .premultipliedFirst : .premultipliedLast)
            XCTAssertEqual(image.bitmapInfo.intersection(.byteOrderMask), bgra ? .byteOrder32Little : .byteOrderDefault)
            XCTAssertEqual(image.dataProvider?.data as Data?, pixels.storage as Data)
            memset(pixels.storage.mutableBytes, 13, 1)
            XCTAssertEqual((image.dataProvider?.data as Data?)?.first, 13)
        }
    }

    func testServiceImageRejectsInvalidDimensionsAndTruncatedStorage() {
        let pixels = OwnedDocumentPixels(size: 128)
        for offset in [-1, 1, Int.max] { XCTAssertNil(DocumentSurfaceImage.make(pixels: pixels.pixels, offset: offset, width: 3, height: 2, bytesPerRow: 64)) }
        for (width, height, row, size) in [(0, 2, 64, 128), (17, 2, 64, 128), (3, 2, 64, 127), (8193, 1, 32772, 32772), (3, Int.max, 64, 128)] {
            XCTAssertNil(DocumentSurfaceImage.make(pixels: Data(count: size) as NSData, width: width, height: height, bytesPerRow: row))
        }
    }

    func testIOSurfaceServicePixelsMatchUnchangedAppSnapshot() throws {
        guard let surface = DocumentLimits.makeSurface(width: 7, height: 3) else { throw XCTSkip("IOSurface allocation unavailable") }
        XCTAssertTrue(SurfaceBytes.write(Data(repeating: 97, count: surface.bytesPerRow * surface.height), to: surface, at: 0))
        let snapshot = try XCTUnwrap(DocumentLimits.image(surface, colorSpace: CGColorSpaceCreateDeviceRGB()))
        let borrowed = try XCTUnwrap(DocumentSurfaceImage.make(surface))
        XCTAssertEqual(snapshot.dataProvider?.data as Data?, borrowed.dataProvider?.data as Data?)
        XCTAssertTrue(SurfaceBytes.write(Data([1]), to: surface, at: 0))
        XCTAssertEqual((snapshot.dataProvider?.data as Data?)?.first, 97)
        XCTAssertEqual((borrowed.dataProvider?.data as Data?)?.first, 1)
    }

    func testServiceValuesOnAReplySurfaceAreNeverRead() throws {
        final class SurfaceValuesService: FakeDocumentService {
            var surface: IOSurface?
            var metadata: Data?
            override func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(metadata, surface) }
        }
        guard DocumentLimits.makeBoard() != nil else { throw XCTSkip("IOSurface is unavailable") }
        let surface = try XCTUnwrap(DocumentLimits.makeSurface(width: 32, height: 16))
        let hostile = Data(repeating: 0x41, count: 4096) as CFData
        IOSurfaceSetValue(surface, kIOSurfaceICCProfile, hostile)
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, hostile)
        IOSurfaceSetValue(surface, "IOSurfaceGammaLevel" as CFString, 4.0 as CFNumber)
        let service = SurfaceValuesService()
        service.surface = surface
        service.metadata = DocumentWire.encode(DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 32, height: 16)))
        let client = try makeTestClient(service: service, requiresBoard: true)
        let page = try XCTUnwrap(awaitCallback("natural page", timeout: 5) { client.renderPDFNatural(data: Data([1]), includeText: false, completion: $0) })
        for key in [kIOSurfaceICCProfile, kIOSurfaceColorSpace, "IOSurfaceGammaLevel" as CFString] { XCTAssertNil(IOSurfaceCopyValue(surface, key)) }
        XCTAssertEqual(page.image.colorSpace?.name, CGColorSpace.sRGB)
        XCTAssertEqual(page.image.width, 32)
        XCTAssertEqual(page.image.height, 16)
        withExtendedLifetime(client) {}
    }

    func testNativeDescriptorPreservesDescriptorTranslucentPixelsAndSixKStorage() throws {
        for bgra in [false, true] {
            let source = try descriptorContext(bgra: bgra)
            let native = try XCTUnwrap(source.makeImage())
            let received = try wrapped(source, bgra: bgra)
            XCTAssertEqual(received.bitmapInfo, native.bitmapInfo)
            XCTAssertEqual(received.alphaInfo, native.alphaInfo)
            XCTAssertEqual(received.colorSpace, native.colorSpace)
            XCTAssertEqual(received.shouldInterpolate, native.shouldInterpolate)
            XCTAssertEqual(received.renderingIntent, native.renderingIntent)
            XCTAssertEqual(received.bytesPerRow, source.bytesPerRow)
            XCTAssertEqual(received.bitsPerComponent, native.bitsPerComponent)
            XCTAssertEqual(received.bitsPerPixel, native.bitsPerPixel)
            XCTAssertEqual(try normalizeRGBA(received), try normalizeRGBA(native))
        }
        let large = try descriptorContext(width: 6000, height: 3375, bgra: false)
        let nativeLarge = try XCTUnwrap(large.makeImage())
        let receivedLarge = try wrapped(large, bgra: false)
        XCTAssertEqual(receivedLarge.width, nativeLarge.width)
        XCTAssertEqual(receivedLarge.height, nativeLarge.height)
        if let bytes = large.data { memset(bytes, 123, 1) }
        XCTAssertEqual((receivedLarge.dataProvider?.data as Data?)?.first, 123)
    }

    @available(macOS 10.15, *)
    func testPixelBufferPreservesLayoutsOwnershipAndRejectsInvalidSurfaces() throws {
        var probe: CVPixelBuffer?
        let supportsRGBA = CVPixelBufferCreate(kCFAllocatorDefault, 4, 4, kCVPixelFormatType_32RGBA, nil, &probe) == kCVReturnSuccess
        for bgra in [false, true] {
            guard let surface = DocumentLimits.makeSurface(width: 71, height: 197, clear: false, bgra: bgra) else { throw XCTSkip("IOSurface is unavailable") }
            let context = try XCTUnwrap(DocumentLimits.context(surface))
            context.setFillColor(CGColor(srgbRed: 0.8, green: 0.3, blue: 0.1, alpha: 0.5))
            context.fill(CGRect(x: 0, y: 0, width: surface.width, height: surface.height))
            if !bgra && !supportsRGBA {
                XCTAssertNil(DocumentSurfaceImage.makePixelBuffer(surface))
                XCTAssertNotNil(DocumentSurfaceImage.make(surface))
                continue
            }
            let buffer = try XCTUnwrap(DocumentSurfaceImage.makePixelBuffer(surface))
            XCTAssertEqual(CVPixelBufferGetWidth(buffer), surface.width)
            XCTAssertEqual(CVPixelBufferGetHeight(buffer), surface.height)
            XCTAssertEqual(CVPixelBufferGetBytesPerRow(buffer), surface.bytesPerRow)
            XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), bgra ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_32RGBA)
            for value: UInt8 in [0x3c, 0xc3] {
                XCTAssertTrue(SurfaceBytes.write(Data([value]), to: surface, at: surface.bytesPerRow + 5))
                XCTAssertEqual(document_pixel_buffer_byte(buffer, 1, 5), Int32(value))
            }
            XCTAssertEqual(document_pixel_buffer_byte(buffer, surface.height, 0), -1)
            XCTAssertEqual(document_pixel_buffer_byte(buffer, 0, surface.bytesPerRow), -1)
            XCTAssertEqual(document_pixel_buffer_byte(buffer, Int.max, Int.max), -1)
        }
        guard let unsupported = IOSurface(properties: [.width: 71, .height: 197, .bytesPerElement: 4, .bytesPerRow: 320, .pixelFormat: 0x41524742]),
              let invalid = IOSurface(properties: [.width: 71, .height: 197, .bytesPerElement: 1, .bytesPerRow: 320, .pixelFormat: 0x52474241]) else { throw XCTSkip("IOSurface is unavailable") }
        XCTAssertTrue(DocumentLimits.validSurface(unsupported))
        XCTAssertNil(DocumentSurfaceImage.makePixelBuffer(unsupported))
        XCTAssertNotNil(DocumentSurfaceImage.make(unsupported))
        XCTAssertFalse(DocumentLimits.validSurface(invalid))
        XCTAssertNil(DocumentSurfaceImage.makePixelBuffer(invalid))
        XCTAssertNil(DocumentSurfaceImage.make(invalid))
    }
}
