import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentReceivedPDFReuseTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testReceivedPDFTransportAcknowledgesOnlyAfterDecodingAndBeforeRepumping() throws {
        let source = try String(contentsOf: root.appendingPathComponent("packages/DocumentXPC/Sources/DocumentXPC/DocumentClient.swift"))
        let first = try XCTUnwrap(source.range(of: "private func finish(_ request:"))
        let finish = String(source[first.lowerBound...])
        let decode = try XCTUnwrap(finish.range(of: "request.completion(reply, request.surface, pixels)"))
        let acknowledge = try XCTUnwrap(finish.range(of: "acknowledgeReceivedPDFSurface?(request.id)"))
        let callbacks = try XCTUnwrap(finish.range(of: "callbacks.async"))
        XCTAssertLessThan(decode.upperBound, acknowledge.lowerBound)
        XCTAssertLessThan(acknowledge.upperBound, callbacks.lowerBound)
    }

    func testServerNeverReusesUnacknowledgedOrStillDisplayedPixels() throws {
        let source = try String(contentsOf: root.appendingPathComponent("packages/DocumentXPC/Sources/DocumentServer/DocumentService.swift"))
        XCTAssertTrue(source.contains("acknowledgeReceivedPDFSurface(_ request: Int64)"))
        XCTAssertTrue(source.contains("receivedPDFSurfaceLease.take { !$0.isInUse }"))
        XCTAssertTrue(source.contains("receivedPDFSurfaceLease.store(result.surface, request: request)"))
        let wire = try String(contentsOf: root.appendingPathComponent("packages/DocumentXPC/Sources/DocumentXPC/DocumentReceivedPDFWire.swift"))
        XCTAssertTrue(wire.contains("surface.incrementUseCount()"))
        XCTAssertTrue(wire.contains("surface.decrementUseCount()"))
    }

    func testDecodedProviderMarksPixelsInUseUntilItsImageIsReleased() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 8, height: 8))
        guard let encoded = DocumentReceivedPDFWire.encodeSurface(metadata: metadata, image: image) else { throw XCTSkip("IOSurface allocation unavailable") }
        XCTAssertFalse(encoded.surface.isInUse)
        var decoded: DocumentPDFPage?
        try autoreleasepool {
            decoded = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: encoded.metadata, surface: encoded.surface))
            XCTAssertTrue(encoded.surface.isInUse)
        }
        XCTAssertNotNil(decoded?.image)
        XCTAssertTrue(encoded.surface.isInUse)
        autoreleasepool { decoded = nil }
        XCTAssertFalse(encoded.surface.isInUse)
    }

    private func nativeImage(width: Int = 17, height: Int = 11, half: Bool = false, value: UInt8) throws -> CGImage {
        let bits = half ? 16 : 8
        let pixelBits = half ? 64 : 32
        let row = width * pixelBits / 8 + 16
        let bytes = Data(repeating: value, count: row * height)
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | (half ? CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : 0)
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: bits, bitsPerPixel: pixelBits, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
    }

    private func encoded(_ image: CGImage, reusing: IOSurface? = nil) throws -> (metadata: Data, surface: IOSurface) {
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: image.width, height: image.height))
        guard let result = DocumentReceivedPDFWire.encodeSurface(metadata: metadata, image: image, reusing: reusing) else { throw XCTSkip("IOSurface allocation unavailable") }
        return result
    }

    func testEncoderReusesReleasedStorageAndInitializesEveryPaddingByte() throws {
        for half in [false, true] {
            let first = try encoded(nativeImage(half: half, value: 0x22))
            memset(first.surface.baseAddress, 0xff, first.surface.allocationSize)
            let image = try nativeImage(half: half, value: 0x44)
            let second = try encoded(image, reusing: first.surface)
            XCTAssertTrue(second.surface === first.surface)
            let activeRow = image.width * image.bitsPerPixel / 8
            for y in 0 ..< image.height {
                let address = second.surface.baseAddress.advanced(by: y * second.surface.bytesPerRow)
                XCTAssertEqual(Data(bytes: address, count: activeRow), Data(repeating: 0x44, count: activeRow))
                XCTAssertEqual(Data(bytes: address.advanced(by: activeRow), count: second.surface.bytesPerRow - activeRow), Data(count: second.surface.bytesPerRow - activeRow))
            }
            let end = second.surface.bytesPerRow * second.surface.height
            XCTAssertEqual(Data(bytes: second.surface.baseAddress.advanced(by: end), count: second.surface.allocationSize - end), Data(count: second.surface.allocationSize - end))
        }
    }

    func testRetainedImageCannotBeOverwrittenAndBecomesReusableAfterRelease() throws {
        let first = try encoded(nativeImage(value: 0x22))
        var page: DocumentPDFPage?
        try autoreleasepool { page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: first.metadata, surface: first.surface)) }
        XCTAssertTrue(first.surface.isInUse)
        let changed = try encoded(nativeImage(value: 0x44), reusing: first.surface)
        XCTAssertFalse(changed.surface === first.surface)
        try autoreleasepool {
            let original = try XCTUnwrap(page?.image.dataProvider?.data)
            let address = try XCTUnwrap(CFDataGetBytePtr(original))
            for y in 0 ..< first.surface.height {
                XCTAssertEqual(Data(bytes: address.advanced(by: y * first.surface.bytesPerRow), count: first.surface.width * 4), Data(repeating: 0x22, count: first.surface.width * 4))
            }
        }
        autoreleasepool { page = nil }
        XCTAssertFalse(first.surface.isInUse)
        let reused = try encoded(nativeImage(value: 0x66), reusing: first.surface)
        XCTAssertTrue(reused.surface === first.surface)
    }

    func testWrongGeometryPrecisionAndChannelOrderAllocateCompatibleStorage() throws {
        let first = try encoded(nativeImage(value: 0x22))
        for image in [try nativeImage(width: 18, value: 0x33), try nativeImage(height: 12, value: 0x33), try nativeImage(half: true, value: 0x33)] {
            let result = try encoded(image, reusing: first.surface)
            XCTAssertFalse(result.surface === first.surface)
            XCTAssertEqual(result.surface.width, image.width)
            XCTAssertEqual(result.surface.height, image.height)
            XCTAssertEqual(result.surface.bytesPerElement, image.bitsPerPixel / 8)
        }
        let bgra = try XCTUnwrap(DocumentLimits.makeSurface(width: 17, height: 11, bgra: true))
        let result = try encoded(nativeImage(value: 0x44), reusing: bgra)
        XCTAssertFalse(result.surface === bgra)
    }
}
