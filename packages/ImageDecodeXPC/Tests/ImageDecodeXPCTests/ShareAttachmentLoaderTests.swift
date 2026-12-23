import XCTest
import AppKit
@testable import ImageDecodeXPC

final class ShareAttachmentLoaderTests: ImageDecodeLiveTestCase {
    private func screenshotImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 120, height: 80))
        image.lockFocus()
        NSColor.systemBlue.setFill(); NSRect(x: 0, y: 0, width: 120, height: 80).fill()
        NSColor.systemRed.setFill(); NSRect(x: 10, y: 10, width: 50, height: 30).fill()
        image.unlockFocus()
        return image
    }

    private func pngData(_ image: NSImage) throws -> Data {
        try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
    }

    private func preparedJPEG(_ data: Data) -> Data? {
        let client = self.client!
        return onBackground(timeout: 10) { ShareImagePreparation.photoJPEG(from: data, client: client) }
    }

    private func load(_ provider: NSItemProvider) -> ShareLoadedAttachment? {
        var result: ShareLoadedAttachment?
        let done = expectation(description: "loaded")
        ShareAttachmentLoader.load(provider) { XCTAssertTrue(Thread.isMainThread); result = $0; done.fulfill() }
        wait(for: [done], timeout: 10)
        return result
    }

    private func register(_ data: Data, as type: String, in provider: NSItemProvider) {
        provider.registerDataRepresentation(forTypeIdentifier: type, visibility: .all) { $0(data, nil); return nil }
    }

    private func archivedImageData() throws -> Data {
        let archive = try NSKeyedArchiver.archivedData(withRootObject: screenshotImage(), requiringSecureCoding: false)
        XCTAssertTrue(archive.starts(with: Data("bplist00".utf8)))
        return archive
    }

    func testScreenshotObjectAndConcreteBytesProvidersRejectArchives() throws {
        guard case let .image(data)? = load(NSItemProvider(object: screenshotImage())) else { return XCTFail("expected image attachment") }
        XCTAssertNotNil(NSImage(data: try XCTUnwrap(preparedJPEG(data))))

        let image = screenshotImage(), png = try pngData(image), tiff = try XCTUnwrap(image.tiffRepresentation), archive = try archivedImageData()
        let mixed = NSItemProvider()
        register(archive, as: "public.image", in: mixed)
        register(tiff, as: "public.tiff", in: mixed)
        register(png, as: "public.png", in: mixed)
        XCTAssertEqual(load(mixed), .image(png))
        XCTAssertNotNil(preparedJPEG(png))

        let archiveOnly = NSItemProvider()
        register(archive, as: "public.image", in: archiveOnly)
        XCTAssertNil(load(archiveOnly))
        XCTAssertNil(preparedJPEG(archive))
        XCTAssertNil(preparedJPEG(Data("not an image".utf8)))
    }

    func testAPreparedPhotoFitsTheUploadSizeAndStandsUpright() throws {
        func size(_ data: Data) throws -> NSSize {
            let jpeg = try XCTUnwrap(preparedJPEG(data))
            XCTAssertTrue(jpeg.starts(with: [0xFF, 0xD8, 0xFF]))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: jpeg))
            return NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        }
        XCTAssertEqual(try size(makeEncodedImage(width: 2560, height: 1440)), NSSize(width: 1280, height: 720))
        XCTAssertEqual(try size(makeEncodedImage(width: 90, height: 60)), NSSize(width: 90, height: 60))
        XCTAssertEqual(try size(makeEncodedImage("public.jpeg", width: 90, height: 60, frameProperties: ["Orientation": 6] as CFDictionary)), NSSize(width: 60, height: 90))
        XCTAssertEqual(try size(makeEncodedImage(width: 90, height: 60, alpha: 0.5)), NSSize(width: 90, height: 60))
    }

    func testFileURLWebLinkAndUnsupportedProviders() throws {
        let png = try pngData(screenshotImage())
        try withTempFile(extension: "png", data: png) { url in
            let fileProvider = NSItemProvider()
            fileProvider.registerItem(forTypeIdentifier: "public.file-url", loadHandler: { completion, _, _ in completion?(url as NSURL, nil) })
            register(png, as: "public.png", in: fileProvider)
            XCTAssertEqual(load(fileProvider), .fileURL(url))
            XCTAssertNotNil(preparedJPEG(try Data(contentsOf: url)))
        }

        let link = URL(string: "https://telegram.org/")!
        XCTAssertEqual(load(NSItemProvider(object: link as NSURL)), .webURL(link))

        let text = NSItemProvider()
        register(Data("hello".utf8), as: "public.plain-text", in: text)
        XCTAssertNil(load(text))
    }
}
