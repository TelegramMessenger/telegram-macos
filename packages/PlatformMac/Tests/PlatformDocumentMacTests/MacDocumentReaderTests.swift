import CoreImage
import CoreText
import Vision
import XCTest
@testable import PlatformDocumentMac

final class MacDocumentReaderTests: XCTestCase {
    private func picture(_ width: Int, _ height: Int, _ draw: (CGContext) -> Void) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0.95, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        return try XCTUnwrap(context.makeImage())
    }

    private func document(_ words: String, code: String) throws -> CGImage {
        let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(code.utf8)])), output = try XCTUnwrap(filter.outputImage)
        guard let square = CIContext().createCGImage(output, from: output.extent) else { throw XCTSkip("Core Image rendering is unavailable") }
        return try picture(900, 500) { context in
            context.interpolationQuality = .none
            context.draw(square, in: CGRect(x: 540, y: 60, width: 300, height: 300))
            context.textPosition = CGPoint(x: 40, y: 420)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 40, nil)])), context)
        }
    }

    @available(macOS 10.15, *)
    func testAReaderReturnsPlainValuesForImagesAndBuffersAndCanBeReused() throws {
        let reader = MacDocumentReader(), first = try document("Telegram document 2026", code: "first"), second = try document("Another picture", code: "second")
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, second.width, second.height, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        let pixels = try XCTUnwrap(buffer)
        CIContext().render(CIImage(cgImage: second), to: pixels)
        for (picture, words, code) in [(.image(first), "Telegram document 2026", "first"), (.buffer(pixels), "Another picture", "second")] as [(MacDocumentReader.Picture, String, String)] {
            let session = reader.open(picture)
            try reader.read([.qr, .text], in: session)
            let text = try XCTUnwrap(reader.texts?.first { $0.text == words }), square = try XCTUnwrap(reader.codes?.first)
            XCTAssertEqual(reader.codes?.map(\.text), [code])
            XCTAssertGreaterThan(text.confidence, 0.25)
            XCTAssertGreaterThan(text.boundingBox.minY, 0.7)
            XCTAssertEqual(square.boundingBox.midX, 690.0 / 900, accuracy: 0.03)
            XCTAssertLessThan(square.bottomLeft.y, square.topLeft.y)
            XCTAssertLessThan(square.bottomLeft.x, square.bottomRight.x)
        }
        try reader.read([.text], in: reader.open(.image(picture(200, 200) { _ in })))
        XCTAssertEqual(reader.texts?.count, 0)
        XCTAssertEqual(reader.codes?.map(\.text), ["second"])
    }

    @available(macOS 10.15, *)
    func testRequestsKeepTheirSettingsAndProgressBelongsToItsSubscriber() {
        final class Owner {}
        let reader = MacDocumentReader()
        XCTAssertTrue(reader.text.usesLanguageCorrection && reader.text.preferBackgroundProcessing && reader.qr.preferBackgroundProcessing)
        XCTAssertEqual(reader.text.recognitionLevel, .accurate)
        XCTAssertEqual(reader.qr.symbologies, [.qr])
        if #available(macOS 13.0, *) {
            XCTAssertEqual(reader.text.revision, VNRecognizeTextRequestRevision3)
            XCTAssertTrue(reader.text.automaticallyDetectsLanguage)
        }
        XCTAssertNil(reader.text.value(forKey: "progressHandler"))
        var fractions: [Double] = []
        weak var weakOwner: Owner?
        autoreleasepool {
            let owner = Owner()
            weakOwner = owner
            reader.report { fraction in withExtendedLifetime(owner) { fractions.append(fraction) } }
            reader.text.progressHandler(reader.text, 0.5, nil)
            reader.report(nil)
        }
        XCTAssertEqual(fractions, [0.5])
        XCTAssertNil(weakOwner)
        XCTAssertNil(reader.text.value(forKey: "progressHandler"))
    }

    @available(macOS 10.15, *)
    func testCancellingARunningReadStopsIt() throws {
        let reader = MacDocumentReader()
        XCTAssertEqual(reader.cancellations.count, 2)
        reader.report { [weak reader] _ in reader?.cancellations.forEach { $0() } }
        XCTAssertThrowsError(try reader.read([.text], in: reader.open(.image(document("Cancelled", code: "cancelled"))))) { error in
            let code = (error as NSError).domain == VNErrorDomain ? (error as NSError).code : nil
            XCTAssertTrue(error is CancellationError || code == VNErrorCode.requestCancelled.rawValue, "\(error)")
        }
    }

    @available(macOS 14.0, *)
    func testASubjectMaskGivesItsInstancesLabelsAndPixels() throws {
        let image = try picture(900, 700) { context in
            context.textPosition = CGPoint(x: 220, y: 230)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "🐶", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Apple Color Emoji" as CFString, 360, nil)])), context)
        }
        var labels: [[Int]] = []
        let reader = MacSubjectReader(image: image) { mask, row, column in
            labels.append([CVPixelBufferGetWidth(mask), CVPixelBufferGetHeight(mask), row, column])
            return 3
        }
        guard let mask = try reader.read() else { throw XCTSkip("Vision finds no subject in the picture") }
        XCTAssertFalse(mask.instances.isEmpty)
        XCTAssertEqual(mask.label(5, 7), 3)
        XCTAssertEqual(labels, [[mask.width, mask.height, 7, 5]])
        let pixels = try XCTUnwrap(reader.pixels(of: mask.instances)), bytes = try XCTUnwrap(pixels.copy())
        XCTAssertEqual([pixels.width, pixels.height, bytes.count], [900, 700, pixels.bytesPerRow * 700])
        func pixel(_ x: Int, _ y: Int) -> [UInt8] { Array(bytes[y * pixels.bytesPerRow + x * 4 ..< y * pixels.bytesPerRow + x * 4 + 4]) }
        XCTAssertEqual(pixel(20, 20), [0, 0, 0, 0])
        let centre = pixel(425, 340)
        XCTAssertEqual(centre[3], 255)
        XCTAssertGreaterThan(centre[2], centre[0])
    }

    @available(macOS 14.0, *)
    func testAPictureWithoutASubjectHasNoMask() throws {
        let reader = MacSubjectReader(image: try picture(600, 400) { _ in }) { _, _, _ in 0 }
        XCTAssertNil(try reader.read())
        XCTAssertNil(try reader.pixels(of: IndexSet(integer: 1)))
    }
}
