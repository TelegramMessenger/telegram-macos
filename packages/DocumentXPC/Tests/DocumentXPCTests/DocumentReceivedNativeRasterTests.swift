import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentReceivedNativeRasterTests: XCTestCase {
    private let magic = Data([68, 79, 67, 82, 65, 83, 84, 1])

    private func envelope(_ image: CGImage, space: UInt32 = 0) throws -> Data {
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: image.width, height: image.height))
        let header = try XCTUnwrap(DocumentPDFWire.encode(metadata))
        var result = magic
        for value in [UInt32(header.count), UInt32(image.bitsPerComponent), UInt32(image.bitsPerPixel), image.bitmapInfo.rawValue, space] {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { result.append(contentsOf: $0) }
        }
        result.append(header)
        let data = try XCTUnwrap(image.dataProvider?.data)
        let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
        let row = image.width * image.bitsPerPixel / 8
        for y in 0 ..< image.height { result.append(bytes.advanced(by: y * image.bytesPerRow), count: row) }
        return result
    }

    func testNativeHalfFloatReplyPreservesPixelsAndFormatWithoutAnEightBitConversion() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 17, height: 11, bitsPerComponent: 16, bytesPerRow: 192, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
        context.setFillColor(CGColor(red: 0.714, green: 0.123, blue: 0.819, alpha: 0.718))
        context.fill(CGRect(x: 0, y: 0, width: 17, height: 11))
        let expected = try XCTUnwrap(context.makeImage())
        let actual = try XCTUnwrap(DocumentNaturalWire.decode(envelope(expected)))
        XCTAssertEqual(actual.image.bitsPerComponent, expected.bitsPerComponent)
        XCTAssertEqual(actual.image.bitsPerPixel, expected.bitsPerPixel)
        XCTAssertEqual(actual.image.bitmapInfo, expected.bitmapInfo)
        XCTAssertEqual(actual.image.colorSpace, expected.colorSpace)
        let raw = try XCTUnwrap(actual.image.dataProvider?.data) as Data
        let original = try XCTUnwrap(expected.dataProvider?.data) as Data
        for y in 0 ..< 11 {
            XCTAssertEqual(raw.subdata(in: y * 136 ..< (y + 1) * 136), original.subdata(in: y * 192 ..< y * 192 + 136))
        }
    }

    func testReceivedPDFReplyUsesTheNativeRasterEnvelope() throws {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var rect = CGRect(x: 0, y: 0, width: 403, height: 601)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &rect, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(srgbRed: 0.4, green: 0.7, blue: 0.2, alpha: 0.6))
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        context.endPDFPage()
        context.closePDF()
        let reply = try XCTUnwrap(DocumentParser.renderReceivedPDFPreviewReply(data: data as Data))
        XCTAssertTrue(reply.starts(with: magic))
        let expected = try XCTUnwrap(NSImage(data: data as Data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let actual = try XCTUnwrap(DocumentNaturalWire.decode(reply))
        XCTAssertEqual(actual.image.bitsPerComponent, expected.bitsPerComponent)
        XCTAssertEqual(actual.image.bitmapInfo, expected.bitmapInfo)
        XCTAssertEqual(actual.image.colorSpace, expected.colorSpace)
    }

    func testRawEnvelopeRejectsInvalidFormatsColorSpacesAndFraming() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let valid = try envelope(image)
        XCTAssertNotNil(DocumentNaturalWire.decode(valid))
        for (offset, value) in [(8, UInt32.max), (12, 32), (16, 128), (20, UInt32.max), (24, UInt32.max)] {
            var invalid = valid
            invalid.withUnsafeMutableBytes { $0.storeBytes(of: value.littleEndian, toByteOffset: offset, as: UInt32.self) }
            XCTAssertNil(DocumentNaturalWire.decode(invalid))
        }
        for size in [0, 7, 27, valid.count - 1] { XCTAssertNil(DocumentNaturalWire.decode(valid.prefix(size))) }
        XCTAssertNil(DocumentNaturalWire.decode(valid + Data([0])))
    }

    func testRawEnvelopeDecodesANonzeroDataSliceAndRetainsImmutablePixels() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.8, alpha: 0.7))
        context.fill(CGRect(x: 0, y: 0, width: 3, height: 2))
        let image = try XCTUnwrap(context.makeImage())
        let valid = try envelope(image)
        var storage = Data(repeating: 0xff, count: 5) + valid
        let actual = try XCTUnwrap(DocumentNaturalWire.decode(storage.dropFirst(5)))
        let pixels = try XCTUnwrap(actual.image.dataProvider?.data) as Data
        storage.resetBytes(in: storage.startIndex ..< storage.endIndex)
        XCTAssertEqual(actual.image.dataProvider?.data as Data?, pixels)
        XCTAssertNotEqual(pixels, Data(count: pixels.count))
    }

    func testNativeWireDeclinesDecodeArraysInsteadOfLosingTheirPixelTransform() throws {
        let bytes = Data(repeating: 97, count: 24)
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let image = try XCTUnwrap([CGFloat(1), 0, 0, 1, 0, 1, 0, 1].withUnsafeBufferPointer { decode in
            CGImage(width: 3, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 12, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: decode.baseAddress, shouldInterpolate: true, intent: .defaultIntent)
        })
        XCTAssertNotNil(image.decode)
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 3, height: 2))
        XCTAssertNil(DocumentReceivedPDFWire.encode(metadata: metadata, image: image))
    }

    func testNativeReplyRetainsStorageAndPreservesSupportedColorSpacesAndRows() throws {
        let spaces = [CGColorSpaceCreateDeviceRGB(), try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)), try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))]
        for space in spaces {
            let context = try XCTUnwrap(CGContext(data: nil, width: 3, height: 2, bitsPerComponent: 16, bytesPerRow: 64, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
            context.setFillColor(CGColor(red: 0.62, green: 0.28, blue: 0.74, alpha: 0.71))
            context.fill(CGRect(x: 0, y: 0, width: 3, height: 2))
            let image = try XCTUnwrap(context.makeImage())
            let actual: DocumentPDFPage = try autoreleasepool {
                let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 3, height: 2))
                let reply = try XCTUnwrap(DocumentReceivedPDFWire.encode(metadata: metadata, image: image))
                return try XCTUnwrap(DocumentNaturalWire.decode(reply))
            }
            XCTAssertEqual(actual.image.colorSpace, image.colorSpace)
            XCTAssertEqual(actual.image.bytesPerRow, 24)
            let target = try XCTUnwrap(CGContext(data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 12, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            var rasters: [Data] = []
            for value in [image, actual.image] {
                target.setBlendMode(.copy)
                target.draw(value, in: CGRect(x: 0, y: 0, width: 3, height: 2))
                rasters.append(Data(bytes: try XCTUnwrap(target.data), count: 24))
            }
            XCTAssertEqual(rasters[0], rasters[1])
        }
    }

    func testStageIdentifiesUnnamedDeviceRGBForTheNativeTransport() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let stage = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLabStages/main.swift"))
        XCTAssertTrue(stage.contains("\"received_native_render_decode\""))
        let start = try XCTUnwrap(stage.range(of: "func rasterFormat("))
        let end = try XCTUnwrap(stage.range(of: "func measure("))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("main.swift")
        let program = "import AppKit\n" + stage[start.lowerBound ..< end.lowerBound] + """
        let rgb = CGColorSpaceCreateDeviceRGB()
        let record = rasterFormat(width: 3, height: 2, bytesPerRow: 24, bitmapInfo: 4353, bitsPerComponent: 16, bitsPerPixel: 64, space: rgb)
        precondition(record["color_space_device_rgb"] as? Bool == true)
        precondition(record["color_space_description"] as? String == String(describing: rgb))
        """
        try program.write(to: source, atomically: true, encoding: .utf8)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", source.path, "-o", directory.appendingPathComponent("probe").path, "-module-cache-path", directory.appendingPathComponent("cache").path]
        let errors = Pipe()
        compiler.standardError = errors
        try compiler.run()
        let compilerErrors = errors.fileHandleForReading.readDataToEndOfFile()
        compiler.waitUntilExit()
        guard compiler.terminationStatus == 0 else { XCTFail(String(decoding: compilerErrors, as: UTF8.self)); return }
        let probe = Process()
        probe.executableURL = directory.appendingPathComponent("probe")
        probe.standardError = Pipe()
        try probe.run()
        probe.waitUntilExit()
        XCTAssertEqual(probe.terminationStatus, 0)
    }
}
