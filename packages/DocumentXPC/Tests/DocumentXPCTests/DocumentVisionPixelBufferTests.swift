import XCTest
import AppKit
import CoreVideo
import Vision
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentVisionPixelBufferTests: XCTestCase {
    func testReceivedVisionUsesOriginalCGImageHandlerWithSurfaceAwareFallback() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/DocumentServer/DocumentParser.swift")
        let text = try String(contentsOf: source)
        let start = try XCTUnwrap(text.range(of: "public static func recognize(surface:"))
        let end = try XCTUnwrap(text.range(of: "static func recognize(image:", range: start.upperBound ..< text.endIndex))
        let route = String(text[start.lowerBound ..< end.lowerBound])
        XCTAssertTrue(route.contains("DocumentSurfaceImage.makePixelBuffer(surface)"))
        XCTAssertTrue(route.contains("VNImageRequestHandler(cvPixelBuffer:"))
        XCTAssertTrue(route.contains("DocumentSurfaceImage.make(surface)"))
        XCTAssertTrue(route.contains("recognize(image: image"))
    }

    func testReceivedVisionPrefersTheUnchangedCGImageHandlerBeforePixelBufferPreprocessing() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/DocumentServer/DocumentParser.swift")
        let text = try String(contentsOf: source)
        let start = try XCTUnwrap(text.range(of: "public static func recognize(surface:"))
        let end = try XCTUnwrap(text.range(of: "static func recognize(image:", range: start.upperBound ..< text.endIndex))
        let route = String(text[start.lowerBound ..< end.lowerBound])
        let original = try XCTUnwrap(route.range(of: "recognize(image: image"))
        let converted = try XCTUnwrap(route.range(of: "VNImageRequestHandler(cvPixelBuffer:"))
        XCTAssertLessThan(original.lowerBound, converted.lowerBound)
    }

    func testRejectedSurfaceHandlerFallsBackAndRegistersCancellationAgain() {
        var cancelled = false
        var registered: [Int] = []
        var cancelledRequests = 0
        func register(_ requests: Int) {
            registered.append(requests)
            if cancelled { cancelledRequests += requests }
        }
        let actual = DocumentParser.recognizeSurface(preferred: {
            register(2)
            cancelled = true
            register(0)
            return nil
        }, fallback: {
            register(2)
            defer { register(0) }
            return []
        })
        XCTAssertNotNil(actual)
        XCTAssertEqual(registered, [2, 0, 2, 0])
        XCTAssertEqual(cancelledRequests, 2)
    }

    func testSuccessfulEmptySurfaceRecognitionDoesNotRepeatWork() {
        var fallbacks = 0
        let actual = DocumentParser.recognizeSurface(preferred: { [] }, fallback: {
            fallbacks += 1
            return nil
        })
        XCTAssertNotNil(actual)
        XCTAssertEqual(actual?.count, 0)
        XCTAssertEqual(fallbacks, 0)
    }

    @available(macOS 10.15, *)
    func testPixelBufferPreservesBothTransportLayoutsAlignmentAndSurfaceOwnership() throws {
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
            XCTAssertTrue(CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() === surface)
            XCTAssertEqual(CVPixelBufferLockBaseAddress(buffer, .readOnly), kCVReturnSuccess)
            XCTAssertEqual(CVPixelBufferGetBaseAddress(buffer), surface.baseAddress)
            XCTAssertEqual(Data(bytes: try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)), count: surface.bytesPerRow * surface.height), Data(bytes: surface.baseAddress, count: surface.bytesPerRow * surface.height))
            XCTAssertEqual(CVPixelBufferUnlockBaseAddress(buffer, .readOnly), kCVReturnSuccess)
        }
    }

    @available(macOS 10.15, *)
    func testUnsupportedSurfaceFormatKeepsCGImageFallbackAndInvalidLayoutIsRejected() throws {
        guard let unsupported = IOSurface(properties: [.width: 71, .height: 197, .bytesPerElement: 4, .bytesPerRow: 320, .pixelFormat: 0x41524742]),
              let invalid = IOSurface(properties: [.width: 71, .height: 197, .bytesPerElement: 1, .bytesPerRow: 320, .pixelFormat: 0x52474241]) else { throw XCTSkip("IOSurface is unavailable") }
        XCTAssertTrue(DocumentLimits.validSurface(unsupported))
        XCTAssertNil(DocumentSurfaceImage.makePixelBuffer(unsupported))
        XCTAssertNotNil(DocumentSurfaceImage.make(unsupported))
        XCTAssertFalse(DocumentLimits.validSurface(invalid))
        XCTAssertNil(DocumentSurfaceImage.makePixelBuffer(invalid))
        XCTAssertNil(DocumentSurfaceImage.make(invalid))
    }

    @available(macOS 10.15, *)
    func testSurfaceAwareVisionPreservesOriginalPayloadsCornersAndProgress() throws {
        let width = 800, height = 400
        let originalContext = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        originalContext.setFillColor(NSColor.white.cgColor)
        originalContext.fill(CGRect(x: 0, y: 0, width: width, height: height))
        originalContext.textPosition = CGPoint(x: 20, y: 220)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Telegram document recognition 2026", attributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black])), originalContext)
        let original = try XCTUnwrap(originalContext.makeImage())
        guard let expected = DocumentParser.recognize(image: original, mode: .textAndQR), !expected.isEmpty else { throw XCTSkip("Unchanged Vision path is unavailable") }
        for bgra in [false, true] {
            guard let surface = DocumentLimits.makeSurface(width: width, height: height, bgra: bgra) else { throw XCTSkip("IOSurface is unavailable") }
            let staged = try XCTUnwrap(DocumentLimits.context(surface))
            DocumentClient.initializePixels(image: original, context: staged, allocationSize: surface.allocationSize)
            var fractions: [Double] = []
            var registered: [Int] = []
            let actual = try XCTUnwrap(DocumentParser.recognize(surface: surface, mode: .textAndQR, progress: { fractions.append($0) }, register: { registered.append($0.count) }))
            XCTAssertEqual(actual.map(\.text), expected.map(\.text))
            XCTAssertEqual(actual.map(\.kind), expected.map(\.kind))
            for (value, original) in zip(actual, expected) {
                for (a, b) in zip([value.topLeft, value.topRight, value.bottomLeft, value.bottomRight, value.boundingBox.origin, CGPoint(x: value.boundingBox.width, y: value.boundingBox.height)], [original.topLeft, original.topRight, original.bottomLeft, original.bottomRight, original.boundingBox.origin, CGPoint(x: original.boundingBox.width, y: original.boundingBox.height)]) {
                    XCTAssertEqual(a.x, b.x, accuracy: 0.001)
                    XCTAssertEqual(a.y, b.y, accuracy: 0.001)
                }
            }
            XCTAssertEqual(registered, [2, 0])
            XCTAssertFalse(fractions.isEmpty)
            XCTAssertTrue(fractions.allSatisfy { $0.isFinite && (0 ... 1).contains($0) })
        }
    }
}
