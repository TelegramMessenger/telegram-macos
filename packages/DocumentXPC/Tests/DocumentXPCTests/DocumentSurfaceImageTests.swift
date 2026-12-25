import MacPixels
import PlatformDocumentMac
import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer
import DocumentNative

final class DocumentSurfaceImageTests: XCTestCase {
    @available(macOS 10.15, *)
    private func pixelBuffer(_ surface: DocumentSurface) -> CVPixelBuffer? {
        guard DocumentLimits.validSurface(surface), case let .buffer(buffer)? = MacDocumentReader.Picture(surface: surface) else { return nil }
        return buffer
    }

    func testIOSurfaceServicePixelsMatchUnchangedAppSnapshot() throws {
        guard let surface = DocumentLimits.makeSurface(width: 7, height: 3) else { throw XCTSkip("IOSurface allocation unavailable") }
        XCTAssertTrue(surface.writeBytes(Data(repeating: 97, count: surface.bytesPerRow * surface.height), range: 0 ..< surface.bytesPerRow * surface.height, at: 0))
        let snapshot = try XCTUnwrap(DocumentLimits.image(surface, colorSpace: .deviceRGB)?.cgImage)
        let borrowed = try XCTUnwrap(DocumentSurfaceImage.make(surface)?.cgImage)
        XCTAssertEqual(snapshot.dataProvider?.data as Data?, borrowed.dataProvider?.data as Data?)
        XCTAssertTrue(surface.writeBytes(Data([1]), range: 0 ..< 1, at: 0))
        XCTAssertEqual((snapshot.dataProvider?.data as Data?)?.first, 97)
        XCTAssertEqual((borrowed.dataProvider?.data as Data?)?.first, 1)
    }

    @available(macOS 10.15, *)
    func testPixelBufferPreservesLayoutsOwnershipAndRejectsInvalidSurfaces() throws {
        var probe: CVPixelBuffer?
        let supportsRGBA = CVPixelBufferCreate(kCFAllocatorDefault, 4, 4, kCVPixelFormatType_32RGBA, nil, &probe) == kCVReturnSuccess
        for bgra in [false, true] {
            guard let surface = DocumentLimits.makeSurface(width: 71, height: 197, clear: false, bgra: bgra) else { throw XCTSkip("IOSurface is unavailable") }
            let context = try bitmap(surface)
            context.setFillColor(CGColor(srgbRed: 0.8, green: 0.3, blue: 0.1, alpha: 0.5))
            context.fill(CGRect(x: 0, y: 0, width: surface.width, height: surface.height))
            if !bgra && !supportsRGBA {
                XCTAssertNil(pixelBuffer(surface))
                XCTAssertNotNil(DocumentSurfaceImage.make(surface))
                continue
            }
            let buffer = try XCTUnwrap(pixelBuffer(surface))
            XCTAssertEqual(CVPixelBufferGetWidth(buffer), surface.width)
            XCTAssertEqual(CVPixelBufferGetHeight(buffer), surface.height)
            XCTAssertEqual(CVPixelBufferGetBytesPerRow(buffer), surface.bytesPerRow)
            XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), bgra ? kCVPixelFormatType_32BGRA : kCVPixelFormatType_32RGBA)
            for value: UInt8 in [0x3c, 0xc3] {
                XCTAssertTrue(surface.writeBytes(Data([value]), range: 0 ..< 1, at: surface.bytesPerRow + 5))
                XCTAssertEqual(document_pixel_buffer_byte(buffer, 1, 5), Int32(value))
            }
            XCTAssertEqual(document_pixel_buffer_byte(buffer, surface.height, 0), -1)
            XCTAssertEqual(document_pixel_buffer_byte(buffer, 0, surface.bytesPerRow), -1)
            XCTAssertEqual(document_pixel_buffer_byte(buffer, Int.max, Int.max), -1)
        }
        guard let unsupported = IOSurface(properties: [.width: 71, .height: 197, .bytesPerElement: 4, .bytesPerRow: 320, .pixelFormat: 0x41524742]),
              let invalid = IOSurface(properties: [.width: 71, .height: 197, .bytesPerElement: 1, .bytesPerRow: 320, .pixelFormat: 0x52474241]) else { throw XCTSkip("IOSurface is unavailable") }
        XCTAssertTrue(DocumentLimits.validSurface(unsupported))
        XCTAssertNil(pixelBuffer(unsupported))
        XCTAssertNotNil(DocumentSurfaceImage.make(unsupported))
        XCTAssertFalse(DocumentLimits.validSurface(invalid))
        XCTAssertNil(pixelBuffer(invalid))
        XCTAssertNil(DocumentSurfaceImage.make(invalid))
    }
}
