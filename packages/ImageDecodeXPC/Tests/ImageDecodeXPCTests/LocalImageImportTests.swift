import PlatformMac
import PlatformServices
import XCTest
import AppKit
import ImageIO
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

private final class TestImagePasteboard: PlatformPasteboardReading {
    var values: [PlatformPasteboardType: Any] = [:]
    var dataReads = 0
    func availableType(from types: [PlatformPasteboardType]) -> PlatformPasteboardType? { types.first { values[$0] != nil } }
    func data(forType type: PlatformPasteboardType) -> Data? { dataReads += 1; return values[type] as? Data }
    func string(forType type: PlatformPasteboardType) -> String? { values[type] as? String }
    var filePaths: [String]? { values[.fileNames] as? [String] }
}

private extension CGImage { var pixelSize: CGSize { CGSize(width: width, height: height) } }

final class LocalImageImportTests: ImageDecodeLiveTestCase {
    private func p3Image(_ type: String = "public.png", width: Int = 31, height: Int = 17, space: CFString = CGColorSpace.displayP3, frames: Int = 1) throws -> Data {
        try makeEncodedImage(type, width: width, height: height, space: try XCTUnwrap(CGColorSpace(name: space)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue, red: 0.8, green: 0.2, blue: 0.1, frames: frames)
    }

    private func importFile(_ data: Data, compress: Bool, fallback: String? = nil) -> ImageImportFile? {
        let client = self.client!
        return onBackground(timeout: 15) { isolatedImportFile(data: data, compress: compress, fallbackTypeIdentifier: fallback, client: client) }
    }

    func testPDFImportsGeometryLimitsAndFailClosedBehavior() throws {
        let client = self.client!
        let data = try makeSimplePDF()
        try withTempFile(extension: "pdf", data: data) { url in
            let pasteboard = TestImagePasteboard(); pasteboard.values[.pdf] = data
            let done = expectation(description: "pdf imports"); done.expectedFulfillmentCount = 3
            let check: (CGImage?) -> Void = { image in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(image?.pixelSize, NSSize(width: 80, height: 48))
                XCTAssertEqual(image?.colorSpace?.name, CGColorSpace.extendedLinearSRGB)
                if let pixels = image {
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

        let large = try makeSimplePDF(width: 8000, height: 4000), oversized = try makeSimplePDF(width: 20000, height: 20000), raster = try p3Image()
        try withTempFile(extension: "pdf", data: large) { url in
            onBackground(timeout: 10) {
                let pixels = isolatedImportCGImage(data: large, maxPixelSize: 64, client: client, preservingSourceColorSpace: true)
                XCTAssertEqual(pixels?.width, 64); XCTAssertEqual(pixels?.height, 32)
                XCTAssertEqual(isolatedImportPixelSize(data: large, client: client), CGSize(width: 8000, height: 4000))
                let editor = isolatedEditorImage(contentsOf: url, client: client)
                XCTAssertNotNil(editor)
                if let editor { XCTAssertLessThanOrEqual(editor.bytesPerRow * editor.height, ImageDecodeLimits.maximumOutputBytes) }
                XCTAssertNil(isolatedImportCGImage(data: oversized, maxPixelSize: 64, client: client))
                XCTAssertNil(isolatedImportPixelSize(data: oversized, client: client))
                XCTAssertEqual(isolatedImportCGImage(data: raster, maxPixelSize: 64, client: client)?.width, 31)
            }
        }

        let unavailable = ImageDecodeClient.unavailable()
        let failed = expectation(description: "no pdf fallback"); failed.expectedFulfillmentCount = 2
        isolatedImage(data: data, client: unavailable) { XCTAssertTrue(Thread.isMainThread); XCTAssertNil($0); failed.fulfill() }
        DispatchQueue.global().async {
            XCTAssertNil(isolatedImportCGImage(data: data, client: unavailable))
            XCTAssertNil(isolatedImportPixelSize(data: data, client: unavailable))
            failed.fulfill()
        }
        wait(for: [failed], timeout: 5)

        let multi = try makeSimplePDF(width: 8000, height: 4000, pages: 2)
        var opt = ImageDecodeOptions(maxPixelSize: 64); opt.frameIndex = 1
        let output = try XCTUnwrap(ImageDecodeEngine.reply(multi, options: opt))
        let result = try XCTUnwrap(ImageDecodeResult(output))
        XCTAssertEqual(result.originalSize, CGSize(width: 8000, height: 4000))
        XCTAssertEqual(result.frameCount, 2)
        XCTAssertEqual(result.image?.width, 64); XCTAssertEqual(result.image?.height, 32)
        opt.frameIndex = 2
        XCTAssertNil(ImageDecodeEngine.reply(multi, options: opt))
        XCTAssertNil(ImageDecodeEngine.reply(oversized, options: ImageDecodeOptions(maxPixelSize: 64)))
        XCTAssertNil(ImageDecodeEngine.reply(Data("%PDF-1.7 invalid".utf8), options: ImageDecodeOptions()))
    }

    func testPastedRasterImportsConversionFallbackAndPixelSize() throws {
        let photo = try p3Image("public.jpeg", width: 4032, height: 3024)
        for compress in [false, true] {
            guard case let .original(type)? = importFile(photo, compress: compress) else { return XCTFail("JPEG must keep its bytes") }
            XCTAssertEqual(type, "public.jpeg")
        }
        let client = self.client!
        XCTAssertEqual(onBackground(timeout: 15) { isolatedImportPixelSize(data: photo, client: client) }, CGSize(width: 4032, height: 3024))
        guard case let .original(pngType)? = importFile(try p3Image("public.png", width: 5120, height: 2880), compress: false) else { return XCTFail("PNG must keep its bytes") }
        XCTAssertEqual(pngType, "public.png")
        let gif = try p3Image("com.compuserve.gif", width: 40, height: 30, frames: 2)
        guard case let .original(gifType)? = importFile(gif, compress: false) else { return XCTFail("GIF file paste must keep its bytes") }
        XCTAssertEqual(gifType, "com.compuserve.gif")
        guard case let .decoded(gifFrame, _)? = importFile(gif, compress: true) else { return XCTFail("GIF photo paste is converted") }
        XCTAssertEqual(gifFrame.width, 40)
        XCTAssertNil(importFile(Data([1, 2, 3, 4]), compress: false))

        let largeTiff = try p3Image("public.tiff", width: 4032, height: 3024)
        XCTAssertGreaterThan(largeTiff.count, 4032 * 3024 * 4)
        guard case let .original(tiffType)? = importFile(largeTiff, compress: false) else { return XCTFail("a pasted TIFF must keep its bytes") }
        XCTAssertEqual(tiffType, "public.tiff")
        guard case let .decoded(tiffPhoto, _)? = importFile(largeTiff, compress: true) else { return XCTFail("large TIFF photo must convert") }
        XCTAssertEqual(tiffPhoto.width, 4032)

        let tiff8 = try p3Image("public.tiff", width: 3500, height: 2625)
        guard case let .decoded(converted, type8)? = importFile(tiff8, compress: true) else { return XCTFail("a TIFF photo must be converted") }
        XCTAssertEqual(type8, "public.tiff"); XCTAssertEqual(converted.width, 3500); XCTAssertEqual(converted.height, 2625)
        XCTAssertEqual(converted.cgImage?.bitsPerComponent, 8); XCTAssertEqual(converted.cgImage?.bitmapInfo.contains(.floatComponents), false)

        guard case let .original(fallbackType)? = importFile(Data("II*\u{0}broken".utf8), compress: false, fallback: "public.tiff") else { return XCTFail("fallback expected") }
        XCTAssertEqual(fallbackType, "public.tiff")
    }

    func testPasteboardAvailabilityPreferenceSnapshotsAndColdFileImport() throws {
        let data = try p3Image()
        try withTempFile(extension: "png", data: data) { url in
            let done = expectation(description: "file")
            var returned = false
            isolatedImage(contentsOf: url, client: client) { image in
                XCTAssertTrue(Thread.isMainThread); XCTAssertTrue(returned)
                XCTAssertEqual(image?.pixelSize, NSSize(width: 31, height: 17))
                XCTAssertEqual(image?.colorSpace?.name, CGColorSpace.displayP3)
                done.fulfill()
            }
            returned = true
            wait(for: [done], timeout: 5)

            let pbURL = TestImagePasteboard(); pbURL.values[.fileURL] = url.absoluteString
            XCTAssertTrue(isolatedImagePasteboardHasImage(pbURL))
            let urlDone = expectation(description: "url")
            isolatedImage(pasteboard: pbURL, client: client) { XCTAssertEqual($0?.pixelSize, NSSize(width: 31, height: 17)); urlDone.fulfill() }
            wait(for: [urlDone], timeout: 5)

            let uncached = client.uncached()
            onBackground(timeout: 10) {
                let before = ImageDecodeClient.sentCount
                let image = isolatedEditorImage(contentsOf: url, client: uncached)
                XCTAssertEqual(ImageDecodeClient.sentCount - before, 1)
                XCTAssertEqual(image?.width, 31); XCTAssertEqual(image?.height, 17)
                XCTAssertEqual(image?.colorSpace?.name, CGColorSpace.displayP3)
            }
        }

        let textPB = TestImagePasteboard(); textPB.values[.fileURL] = URL(fileURLWithPath: "/tmp/notes.txt").absoluteString
        XCTAssertFalse(isolatedImagePasteboardHasImage(textPB))
        let imgPB = TestImagePasteboard(); imgPB.values[.fileURL] = URL(fileURLWithPath: "/tmp/photo.JPG").absoluteString
        XCTAssertTrue(isolatedImagePasteboardHasImage(imgPB))
        XCTAssertTrue(isImportableImageFile(URL(fileURLWithPath: "/tmp/a.heic")))
        XCTAssertTrue(isImportableImageFile(URL(fileURLWithPath: "/tmp/a.png")))
        XCTAssertFalse(isImportableImageFile(URL(fileURLWithPath: "/tmp/a.zip")))
        XCTAssertFalse(isImportableImageFile(URL(string: "https://example.com/a.png")!))

        let pref = TestImagePasteboard(); pref.values[.tiff] = Data([1]); pref.values[PlatformPasteboardType("public.jpeg")] = Data([2])
        XCTAssertEqual(try XCTUnwrap(isolatedImagePasteboardData(pref)).type.rawValue, "public.jpeg")
        pref.values[PlatformPasteboardType("public.jpeg")] = nil; pref.values[PlatformPasteboardType("public.heic")] = Data([3])
        XCTAssertEqual(try XCTUnwrap(isolatedImagePasteboardData(pref)).type.rawValue, "public.heic")
        pref.values[PlatformPasteboardType("public.heic")] = nil; pref.values[.png] = Data([4])
        XCTAssertEqual(try XCTUnwrap(isolatedImagePasteboardData(pref)).type, .png)

        let lazy = TestImagePasteboard(); lazy.values[.png] = Data([1, 2, 3])
        XCTAssertTrue(isolatedImagePasteboardHasImage(lazy)); XCTAssertEqual(lazy.dataReads, 0)

        let opaquePB = TestImagePasteboard(); let rawPDF = Data("%PDF-opaque scan bytes".utf8); opaquePB.values[.pdf] = rawPDF
        let snap = try XCTUnwrap(isolatedImagePasteboardData(opaquePB))
        opaquePB.values[.pdf] = Data([4, 5, 6])
        XCTAssertEqual(snap.type, .pdf); XCTAssertEqual(snap.data, rawPDF); XCTAssertEqual(opaquePB.dataReads, 1)

        let mixed = TestImagePasteboard(); mixed.values[.png] = data; mixed.values[.pdf] = Data("%PDF invalid".utf8)
        let mixedSnap = try XCTUnwrap(isolatedImagePasteboardData(mixed))
        XCTAssertEqual(mixedSnap.type, .png); XCTAssertEqual(mixedSnap.data, data)
        let mixedDone = expectation(description: "preferred raster")
        isolatedImage(pasteboard: mixed, client: client) { XCTAssertEqual($0?.pixelSize, NSSize(width: 31, height: 17)); mixedDone.fulfill() }
        wait(for: [mixedDone], timeout: 5)

        let replace = TestImagePasteboard(); replace.values[.png] = data
        XCTAssertTrue(isolatedImagePasteboardHasImage(replace))
        let replaceDone = expectation(description: "paste")
        isolatedImage(pasteboard: replace, client: client) { XCTAssertEqual($0?.pixelSize, NSSize(width: 31, height: 17)); replaceDone.fulfill() }
        replace.values = [.string: "replacement"]
        wait(for: [replaceDone], timeout: 5)

        let invalidDone = expectation(description: "invalid"); invalidDone.assertForOverFulfill = true
        isolatedImage(data: Data([1, 2, 3]), client: client) { XCTAssertTrue(Thread.isMainThread); XCTAssertNil($0); invalidDone.fulfill() }
        wait(for: [invalidDone], timeout: 5)
    }

    func testFileTypeQuestionsMatchTheSystem() {
        let system = Platform.current.application, headless = Platform.headless().application
        XCTAssertTrue(Platform.current is MacPlatform)
        let readable = CGImageSourceCopyTypeIdentifiers() as? [String] ?? []
        XCTAssertFalse(readable.isEmpty)
        XCTAssertEqual(Set(system.readableImageTypes), Set(readable))
        XCTAssertTrue(system.typeIdentifier("public.png", conformsTo: "public.item"))
        for name in ["jpg", "JPEG", "png", "heic", "heif", "tiff", "tif", "gif", "webp", "bmp", "ico", "svg", "pdf", "dng", "psd", "txt", "zip", "tgs", ""] {
            let type = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, name as CFString, nil)?.takeRetainedValue()
            XCTAssertEqual(system.typeIdentifier(forFileExtension: name), type as String?, name)
            let importable = type.map { type in (readable + ["com.adobe.pdf", "public.svg-image"]).contains { UTTypeConformsTo(type, $0 as CFString) } }
            XCTAssertEqual(isImportableImageFile(URL(fileURLWithPath: "/tmp/image").appendingPathExtension(name)), importable ?? false, name)
            guard let known = headless.typeIdentifier(forFileExtension: name) else { continue }
            XCTAssertEqual(known, type as String?, name)
            for parent in [known, "public.image", "public.data", "public.jpeg"] {
                let conforms = UTTypeConformsTo(known as CFString, parent as CFString)
                XCTAssertEqual(system.typeIdentifier(known, conformsTo: parent), conforms, "\(known) \(parent)")
                XCTAssertEqual(headless.typeIdentifier(known, conformsTo: parent), conforms, "\(known) \(parent)")
            }
        }
    }

    func testADropOfOneSmallImageFileIsTaken() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("drop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func file(_ name: String, bytes: Int) throws -> String {
            let url = folder.appendingPathComponent(name)
            try Data(count: bytes).write(to: url)
            return url.path
        }
        let png = try file("a.png", bytes: 100)
        XCTAssertEqual(droppedImageFile([png], limit: 100)?.path, png)
        XCTAssertNil(droppedImageFile([png], limit: 99), "a larger file is no avatar")
        XCTAssertNil(droppedImageFile([png, try file("b.png", bytes: 1)], limit: 100), "two files are no single picture")
        XCTAssertNil(droppedImageFile([try file("c.txt", bytes: 1)], limit: 100), "a text is no picture")
        XCTAssertNil(droppedImageFile([folder.appendingPathComponent("gone.png").path], limit: 100))
        XCTAssertNil(droppedImageFile([], limit: 100))
        XCTAssertEqual(localFileSize(png), 100)
        XCTAssertNil(localFileSize(folder.appendingPathComponent("gone.png").path))
    }

    func testCamera48MegapixelImportsRemainVisibleWithinOutputBudget() throws {
        for colorSpaceName in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
            let data: Data = try autoreleasepool { try p3Image("public.jpeg", width: 8064, height: 6048, space: colorSpaceName) }
            let done = expectation(description: "48 megapixel import")
            isolatedImage(data: data, client: client) { image in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertNotNil(image)
                if let pixels = image {
                    XCTAssertEqual(pixels.colorSpace?.name, colorSpaceName)
                    XCTAssertEqual(Double(pixels.width) / Double(pixels.height), 4.0 / 3.0, accuracy: 0.001)
                    XCTAssertLessThanOrEqual(pixels.bytesPerRow * pixels.height, ImageDecodeLimits.maximumOutputBytes)
                }
                done.fulfill()
            }
            wait(for: [done], timeout: 15)
        }
    }
}
