import XCTest
import AppKit
import ImageIO
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

private final class TestImagePasteboard: ImageImportPasteboard {
    var values: [NSPasteboard.PasteboardType: Any] = [:]
    var dataReads = 0
    func availableType(from types: [NSPasteboard.PasteboardType]) -> NSPasteboard.PasteboardType? { types.first { values[$0] != nil } }
    func data(forType type: NSPasteboard.PasteboardType) -> Data? { dataReads += 1; return values[type] as? Data }
    func string(forType type: NSPasteboard.PasteboardType) -> String? { values[type] as? String }
    func propertyList(forType type: NSPasteboard.PasteboardType) -> Any? { values[type] }
}

final class LocalImageImportTests: XCTestCase {
    private var service: ImageDecodeService!
    private var listener: NSXPCListener!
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
    }

    private func png() -> Data {
        let context = CGContext(data: nil, width: 31, height: 17, bitsPerComponent: 8, bytesPerRow: 31 * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 31, height: 17))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func pdf(width: CGFloat = 80, height: CGFloat = 48, pages: Int = 1, color: CGColor? = nil) throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var box = CGRect(x: 0, y: 0, width: width, height: height)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        for _ in 0 ..< pages {
            context.beginPDFPage(nil)
            context.setFillColor(color ?? CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    func testPDFImportsDeliverOnlyServicePixelsOnMain() throws {
        let data = try pdf()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let pasteboard = TestImagePasteboard()
        pasteboard.values[.pdf] = data
        let done = expectation(description: "pdf imports")
        done.expectedFulfillmentCount = 3
        let check: (NSImage?) -> Void = { image in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(image?.size, NSSize(width: 80, height: 48))
            XCTAssertFalse(image?.representations.contains { $0 is NSPDFImageRep } ?? true)
            let pixels = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            XCTAssertEqual(pixels?.colorSpace?.name, CGColorSpace.extendedLinearSRGB)
            if let pixels {
                let bitmap = NSBitmapImageRep(cgImage: pixels)
                XCTAssertEqual(bitmap.colorAt(x: 20, y: 24)?.alphaComponent ?? 0, 1, accuracy: 0.01)
                XCTAssertEqual(bitmap.colorAt(x: 60, y: 24)?.alphaComponent ?? 1, 0, accuracy: 0.01)
            }
            done.fulfill()
        }
        isolatedImage(pasteboard: pasteboard, client: client, completion: check)
        isolatedImage(data: data, client: client, completion: check)
        isolatedImage(contentsOf: url, client: client, completion: check)
        wait(for: [done], timeout: 5)
    }

    func testPDFImportHelpersHonorServiceGeometryAndPixelLimits() throws {
        let data = try pdf(width: 8000, height: 4000)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let oversized = try pdf(width: 20000, height: 20000)
        let raster = png()
        let client = self.client!
        let done = expectation(description: "bounded pdf helpers")
        DispatchQueue.global().async {
            let pixels = isolatedImportCGImage(data: data, maxPixelSize: 64, client: client, preservingSourceColorSpace: true)
            XCTAssertEqual(pixels?.width, 64)
            XCTAssertEqual(pixels?.height, 32)
            XCTAssertEqual(isolatedImportPixelSize(data: data, client: client), CGSize(width: 8000, height: 4000))
            let editor = isolatedEditorImage(contentsOf: url, client: client)
            XCTAssertNotNil(editor)
            if let editor {
                XCTAssertLessThanOrEqual(editor.bytesPerRow * editor.height, ImageDecodeLimits.maximumOutputBytes)
            }
            XCTAssertNil(isolatedImportCGImage(data: oversized, maxPixelSize: 64, client: client))
            XCTAssertNil(isolatedImportPixelSize(data: oversized, client: client))
            XCTAssertEqual(isolatedImportCGImage(data: raster, maxPixelSize: 64, client: client)?.width, 31)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    func testPDFImportsFailClosedWhenServiceIsUnavailable() throws {
        let data = try pdf()
        let client = ImageDecodeClient { nil }
        let done = expectation(description: "no pdf fallback")
        done.expectedFulfillmentCount = 2
        isolatedImage(data: data, client: client) { image in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertNil(image)
            done.fulfill()
        }
        DispatchQueue.global().async {
            XCTAssertNil(isolatedImportCGImage(data: data, client: client))
            XCTAssertNil(isolatedImportPixelSize(data: data, client: client))
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    private func encoded(_ type: String, width: Int, height: Int, space: CGColorSpace = CGColorSpace(name: CGColorSpace.displayP3)!, frames: Int = 1) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type as CFString, frames, nil)!
        for _ in 0 ..< frames { CGImageDestinationAddImage(destination, context.makeImage()!, nil) }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func importFile(_ data: Data, compress: Bool) -> ImageImportFile? {
        let done = expectation(description: "import file")
        var file: ImageImportFile?
        let client = self.client!
        DispatchQueue.global().async {
            file = isolatedImportFile(data: data, compress: compress, client: client)
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
        return file
    }

    func testPastedRasterImportsKeepOriginalBytesAtFullResolution() {
        let photo = encoded("public.jpeg", width: 4032, height: 3024)
        for compress in [false, true] {
            guard case let .original(type)? = importFile(photo, compress: compress) else { return XCTFail("JPEG must keep its bytes") }
            XCTAssertEqual(type, "public.jpeg")
        }
        guard case let .original(type)? = importFile(encoded("public.png", width: 5120, height: 2880), compress: false) else { return XCTFail("PNG must keep its bytes") }
        XCTAssertEqual(type, "public.png")
        guard case let .original(gif)? = importFile(encoded("com.compuserve.gif", width: 40, height: 30, frames: 2), compress: false) else { return XCTFail("GIF file paste must keep its bytes") }
        XCTAssertEqual(gif, "com.compuserve.gif")
        XCTAssertNil(importFile(Data([1, 2, 3, 4]), compress: false))
    }

    func testLargeUncompressedTIFFPasteConvertsAtFullResolution() throws {
        let tiff = encoded("public.tiff", width: 4032, height: 3024)
        XCTAssertGreaterThan(tiff.count, 4032 * 3024 * 4)
        guard case let .decoded(image, type)? = importFile(tiff, compress: false) else { return XCTFail("large TIFF paste must convert") }
        XCTAssertEqual(type, "public.tiff")
        XCTAssertEqual(image.width, 4032)
        XCTAssertEqual(image.height, 3024)
        guard case let .decoded(photo, _)? = importFile(tiff, compress: true) else { return XCTFail("large TIFF photo paste must convert") }
        XCTAssertEqual(photo.width, 4032)
    }

    func testUndecodableImportFallsBackToOriginalBytes() {
        let done = expectation(description: "fallback")
        let client = self.client!
        DispatchQueue.global().async {
            guard case let .original(type)? = isolatedImportFile(data: Data("II*\u{0}broken".utf8), compress: false, fallbackTypeIdentifier: "public.tiff", client: client) else {
                XCTFail("an undecodable paste is sent as its original bytes")
                done.fulfill()
                return
            }
            XCTAssertEqual(type, "public.tiff")
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
    }

    func testImportPixelSizeIsTheOriginalNotThePreservedColorDecode() {
        let photo = encoded("public.jpeg", width: 4032, height: 3024)
        let done = expectation(description: "pixel size")
        let client = self.client!
        DispatchQueue.global().async {
            XCTAssertEqual(isolatedImportPixelSize(data: photo, client: client), CGSize(width: 4032, height: 3024))
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
    }

    func testConvertedImportsDecodeAsFullResolutionEightBitSRGB() throws {
        let tiff = encoded("public.tiff", width: 3500, height: 2625)
        guard case let .decoded(image, type)? = importFile(tiff, compress: false) else { return XCTFail("TIFF must be converted") }
        XCTAssertEqual(type, "public.tiff")
        XCTAssertEqual(image.width, 3500)
        XCTAssertEqual(image.height, 2625)
        XCTAssertEqual(image.bitsPerComponent, 8)
        XCTAssertFalse(image.bitmapInfo.contains(.floatComponents))
        guard case let .decoded(frame, _)? = importFile(encoded("com.compuserve.gif", width: 40, height: 30, frames: 2), compress: true) else { return XCTFail("GIF photo paste is converted") }
        XCTAssertEqual(frame.width, 40)
    }

    func testPDFGeometryAndPageSelectionStayBounded() throws {
        let data = try pdf(width: 8000, height: 4000, pages: 2)
        var options = ImageDecodeOptions(maxPixelSize: 64)
        options.frameIndex = 1
        let output = try XCTUnwrap(ImageDecodeEngine.decode(data, options: options))
        let result = try XCTUnwrap(ImageDecodeResult(surface: output.0, pixels: output.1, metadata: output.2))
        XCTAssertEqual(result.originalSize, CGSize(width: 8000, height: 4000))
        XCTAssertEqual(result.frameCount, 2)
        XCTAssertEqual(result.image?.width, 64)
        XCTAssertEqual(result.image?.height, 32)
        options.frameIndex = 2
        XCTAssertNil(ImageDecodeEngine.decode(data, options: options))
        XCTAssertNil(ImageDecodeEngine.decode(try pdf(width: 20000, height: 20000), options: ImageDecodeOptions(maxPixelSize: 64)))
        XCTAssertNil(ImageDecodeEngine.decode(Data("%PDF-1.7 invalid".utf8), options: ImageDecodeOptions()))
    }

    func testColdFileImportDeliversPixelsOnMain() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try png().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let done = expectation(description: "file")
        var returned = false
        isolatedImage(contentsOf: url, client: client) { image in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertTrue(returned)
            XCTAssertEqual(image?.size, NSSize(width: 31, height: 17))
            XCTAssertEqual(image?.cgImage(forProposedRect: nil, context: nil, hints: nil)?.colorSpace?.name, CGColorSpace.displayP3)
            done.fulfill()
        }
        returned = true
        wait(for: [done], timeout: 5)
    }

    func testImageAvailabilityIgnoresNonImageFileURLs() {
        let text = TestImagePasteboard()
        text.values[.fileURL] = URL(fileURLWithPath: "/tmp/notes.txt").absoluteString
        XCTAssertFalse(isolatedImagePasteboardHasImage(text))
        let image = TestImagePasteboard()
        image.values[.fileURL] = URL(fileURLWithPath: "/tmp/photo.JPG").absoluteString
        XCTAssertTrue(isolatedImagePasteboardHasImage(image))
    }

    func testPasteboardPrefersCompressedRepresentationsOverTIFF() throws {
        let pasteboard = TestImagePasteboard()
        pasteboard.values[.tiff] = Data([1])
        pasteboard.values[NSPasteboard.PasteboardType("public.jpeg")] = Data([2])
        XCTAssertEqual(try XCTUnwrap(isolatedImagePasteboardData(pasteboard)).type.rawValue, "public.jpeg")
        pasteboard.values[NSPasteboard.PasteboardType("public.jpeg")] = nil
        pasteboard.values[NSPasteboard.PasteboardType("public.heic")] = Data([3])
        XCTAssertEqual(try XCTUnwrap(isolatedImagePasteboardData(pasteboard)).type.rawValue, "public.heic")
        pasteboard.values[NSPasteboard.PasteboardType("public.heic")] = nil
        pasteboard.values[.png] = Data([4])
        XCTAssertEqual(try XCTUnwrap(isolatedImagePasteboardData(pasteboard)).type, .png)
    }

    func testImportableImageFileChecksTheFileType() {
        XCTAssertTrue(isImportableImageFile(URL(fileURLWithPath: "/tmp/a.heic")))
        XCTAssertTrue(isImportableImageFile(URL(fileURLWithPath: "/tmp/a.png")))
        XCTAssertFalse(isImportableImageFile(URL(fileURLWithPath: "/tmp/a.zip")))
        XCTAssertFalse(isImportableImageFile(URL(string: "https://example.com/a.png")!))
    }

    func testImageAvailabilityReadsTypesWithoutReadingPayload() {
        let pasteboard = TestImagePasteboard()
        pasteboard.values[.png] = Data([1, 2, 3])
        XCTAssertTrue(isolatedImagePasteboardHasImage(pasteboard))
        XCTAssertEqual(pasteboard.dataReads, 0)
    }

    func testOpaquePasteboardSnapshotPreservesMalformedDataAndType() throws {
        let pasteboard = TestImagePasteboard()
        let original = Data("%PDF-opaque scan bytes".utf8)
        pasteboard.values[.pdf] = original
        let snapshot = try XCTUnwrap(isolatedImagePasteboardData(pasteboard))
        pasteboard.values[.pdf] = Data([4, 5, 6])
        XCTAssertEqual(snapshot.type, .pdf)
        XCTAssertEqual(snapshot.data, original)
        XCTAssertEqual(pasteboard.dataReads, 1)
    }

    func testPasteboardSnapshotAndImportChooseSameRasterRepresentation() throws {
        let pasteboard = TestImagePasteboard()
        let data = png()
        pasteboard.values[.png] = data
        pasteboard.values[.pdf] = Data("%PDF invalid alternate".utf8)
        let snapshot = try XCTUnwrap(isolatedImagePasteboardData(pasteboard))
        XCTAssertEqual(snapshot.type, .png)
        XCTAssertEqual(snapshot.data, data)
        let done = expectation(description: "preferred raster")
        isolatedImage(pasteboard: pasteboard, client: client) { image in
            XCTAssertEqual(image?.size, NSSize(width: 31, height: 17))
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testPasteboardSnapshotSurvivesReplacement() {
        let pasteboard = TestImagePasteboard()
        pasteboard.values[.png] = png()
        XCTAssertTrue(isolatedImagePasteboardHasImage(pasteboard))
        let done = expectation(description: "paste")
        isolatedImage(pasteboard: pasteboard, client: client) { image in
            XCTAssertEqual(image?.size, NSSize(width: 31, height: 17))
            done.fulfill()
        }
        pasteboard.values = [.string: "replacement"]
        wait(for: [done], timeout: 5)
    }

    func testPasteboardFileURLUsesService() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try png().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let pasteboard = TestImagePasteboard()
        pasteboard.values[.fileURL] = url.absoluteString
        XCTAssertTrue(isolatedImagePasteboardHasImage(pasteboard))
        let done = expectation(description: "url")
        isolatedImage(pasteboard: pasteboard, client: client) { image in
            XCTAssertEqual(image?.size, NSSize(width: 31, height: 17))
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testCamera48MegapixelImportsRemainVisibleWithinOutputBudget() {
        for colorSpaceName in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
            let data: Data = autoreleasepool {
                let context = CGContext(data: nil, width: 8064, height: 6048, bitsPerComponent: 8, bytesPerRow: 8064 * 4, space: CGColorSpace(name: colorSpaceName)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 8064, height: 6048))
                let data = NSMutableData()
                let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
                CGImageDestinationAddImage(destination, context.makeImage()!, nil)
                XCTAssertTrue(CGImageDestinationFinalize(destination))
                return data as Data
            }
            let done = expectation(description: "48 megapixel import")
            isolatedImage(data: data, client: client) { image in
                XCTAssertTrue(Thread.isMainThread)
                let pixels = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                XCTAssertNotNil(pixels)
                if let pixels {
                    XCTAssertEqual(pixels.colorSpace?.name, colorSpaceName)
                    XCTAssertEqual(Double(pixels.width) / Double(pixels.height), 4.0 / 3.0, accuracy: 0.001)
                    XCTAssertLessThanOrEqual(pixels.bytesPerRow * pixels.height, ImageDecodeLimits.maximumOutputBytes)
                    print("LOCAL_IMAGE_IMPORT camera=8064x6048 color=\(colorSpaceName) pixels=\(pixels.width)x\(pixels.height) bits=\(pixels.bitsPerComponent)")
                }
                done.fulfill()
            }
            wait(for: [done], timeout: 15)
        }
    }

    func testInvalidImportCompletesOnceOnMain() {
        let done = expectation(description: "invalid")
        done.assertForOverFulfill = true
        isolatedImage(data: Data([1, 2, 3]), client: client) { image in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertNil(image)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }
}
