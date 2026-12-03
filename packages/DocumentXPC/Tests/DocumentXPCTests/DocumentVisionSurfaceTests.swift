import XCTest
import AppKit
import CoreVideo
import CoreImage
import Vision
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentVisionSurfaceTests: XCTestCase {
    func testBGRAStagingPreservesCanonicalPixelsAndPoisonIdentity() throws {
        let width = 71, height = 197, row = 320
        let source = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        for y in 0 ..< height {
            source.setFillColor(CGColor(red: 0.8, green: CGFloat(y) / 200, blue: 0.13, alpha: CGFloat(y % 127) / 127))
            source.fill(CGRect(x: 0, y: y, width: width / 2, height: 1))
        }
        let image = try XCTUnwrap(source.makeImage())
        let staged = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        memset(try XCTUnwrap(staged.data), 0xa5, row * height)
        DocumentClient.initializePixels(image: image, context: staged, allocationSize: row * height)
        let canonical = try XCTUnwrap(DocumentClient.pixelDigest(image: image, prefix: "vision:71:197"))
        XCTAssertEqual(DocumentClient.pixelDigest(image: try XCTUnwrap(staged.makeImage()), prefix: "vision:71:197"), canonical)
        let bytes = try XCTUnwrap(staged.data).assumingMemoryBound(to: UInt8.self)
        for y in 0 ..< height {
            for x in width * 4 ..< row { XCTAssertEqual(bytes[y * row + x], 0) }
        }
    }

    @available(macOS 10.15, *)
    func testVisionWrapsTheIOSurfaceWithoutCopyingPixels() throws {
        guard let surface = DocumentLimits.makeSurface(width: 256, height: 128, bgra: true) else { throw XCTSkip("IOSurface is unavailable") }
        let image = try XCTUnwrap(DocumentSurfaceImage.make(surface))
        XCTAssertEqual(image.width, surface.width)
        XCTAssertEqual(image.height, surface.height)
        XCTAssertEqual(image.bytesPerRow, surface.bytesPerRow)
        surface.baseAddress.storeBytes(of: UInt8(123), as: UInt8.self)
        XCTAssertEqual((image.dataProvider?.data as Data?)?.first, 123)

    }

    @available(macOS 10.15, *)
    func testMixedTextAndQRMatchesOriginalPayloadsAndEveryCorner() throws {
        let width = 1200, height = 800
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data("https://telegram.org/docs-lab".utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        let qr = try XCTUnwrap(filter.outputImage)
        guard let qrImage = CIContext().createCGImage(qr, from: qr.extent) else { throw XCTSkip("Mixed Vision fixture requires unavailable Core Image rendering") }
        context.interpolationQuality = .none
        context.draw(qrImage, in: CGRect(x: 800, y: 50, width: 300, height: 300))
        for index in 0 ..< 8 {
            context.textPosition = CGPoint(x: 40, y: 740 - index * 65)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Telegram document recognition \(index)", attributes: [.font: NSFont.systemFont(ofSize: 30)])), context)
        }
        let original = try XCTUnwrap(context.makeImage())
        let text = VNRecognizeTextRequest()
        text.preferBackgroundProcessing = true
        text.usesLanguageCorrection = true
        text.recognitionLevel = .accurate
        if #available(macOS 13.0, *) {
            text.revision = VNRecognizeTextRequestRevision3
            text.automaticallyDetectsLanguage = true
        }
        let barcode = VNDetectBarcodesRequest()
        barcode.preferBackgroundProcessing = true
        barcode.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: original)
        do { try handler.perform([barcode]); try handler.perform([text]) }
        catch { throw XCTSkip("Unchanged mixed Vision path is unavailable: \(error)") }
        let expectedText = (text.results ?? []).filter { ($0.topCandidates(1).first?.confidence ?? 0) > 0.25 }
        let expectedQR = (barcode.results ?? []).filter { !($0.payloadStringValue ?? "").isEmpty }
        XCTAssertFalse(expectedText.isEmpty)
        XCTAssertFalse(expectedQR.isEmpty)
        let staged = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        DocumentClient.initializePixels(image: original, context: staged, allocationSize: staged.bytesPerRow * height)
        let shared = try XCTUnwrap(DocumentSurfaceImage.make(owner: staged, bytes: XCTUnwrap(staged.data), width: width, height: height, bytesPerRow: staged.bytesPerRow, allocationSize: staged.bytesPerRow * height, bgra: true))
        let actual = try XCTUnwrap(DocumentParser.recognize(image: shared, mode: .textAndQR))
        XCTAssertEqual(actual.map(\.text), expectedText.map { $0.topCandidates(1).first!.string } + expectedQR.map { $0.payloadStringValue! })
        XCTAssertEqual(actual.map(\.kind), Array(repeating: .text, count: expectedText.count) + Array(repeating: .qr, count: expectedQR.count))
        let expected: [VNRectangleObservation] = expectedText + expectedQR
        XCTAssertEqual(actual.count, expected.count)
        for (value, observation) in zip(actual, expected) {
            for (a, b) in zip([value.topLeft, value.topRight, value.bottomLeft, value.bottomRight, value.boundingBox.origin, CGPoint(x: value.boundingBox.width, y: value.boundingBox.height)], [observation.topLeft, observation.topRight, observation.bottomLeft, observation.bottomRight, observation.boundingBox.origin, CGPoint(x: observation.boundingBox.width, y: observation.boundingBox.height)]) {
                XCTAssertEqual(a.x, b.x, accuracy: 0.001)
                XCTAssertEqual(a.y, b.y, accuracy: 0.001)
            }
        }
    }

    @available(macOS 10.15, *)
    func testSharedImageRecognitionMatchesOriginalWithSamePixels() throws {
        let width = 800, height = 400
        var pixelBuffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &pixelBuffer), kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        let context = try XCTUnwrap(CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Telegram document recognition 2026", attributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black]))
        context.textPosition = CGPoint(x: 20, y: 220)
        CTLineDraw(line, context)
        let image = try XCTUnwrap(context.makeImage())
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let request = VNRecognizeTextRequest()
        request.preferBackgroundProcessing = true
        request.usesLanguageCorrection = true
        request.recognitionLevel = .accurate
        if #available(macOS 13.0, *) {
            request.revision = VNRecognizeTextRequestRevision3
            request.automaticallyDetectsLanguage = true
        }
        do { try VNImageRequestHandler(cgImage: image).perform([request]) }
        catch { throw XCTSkip("Unchanged Vision path is unavailable: \(error)") }
        let expected = (request.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence > 0.25 }.map(\.string)
        XCTAssertFalse(expected.isEmpty)
        XCTAssertEqual(CVPixelBufferLockBaseAddress(buffer, .readOnly), kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let actual = try XCTUnwrap(DocumentParser.recognize(image: XCTUnwrap(DocumentSurfaceImage.make(owner: buffer, bytes: XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)), width: width, height: height, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), allocationSize: CVPixelBufferGetBytesPerRow(buffer) * height, bgra: true)), mode: .text))
        XCTAssertEqual(actual.map(\.text), expected)
        XCTAssertEqual(actual.map(\.boundingBox), request.results?.filter { ($0.topCandidates(1).first?.confidence ?? 0) > 0.25 }.map(\.boundingBox))
    }
}
