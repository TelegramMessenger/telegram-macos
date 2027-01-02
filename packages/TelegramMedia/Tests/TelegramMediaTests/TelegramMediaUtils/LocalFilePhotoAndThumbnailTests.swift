import Foundation
#if os(macOS)
import ImageIO
#endif
import LoomApp
import LoomUI
import XCTest
@testable import TelegramMediaImages
@testable import TelegramMedia

final class LocalFilePhotoAndThumbnailTests: XCTestCase {
    func testPhotoWithoutPixelsAndLocalFilePhotoData() throws {
        let size = CGSize(width: 30, height: 30)
        let args = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size)
        for data in [ImageRenderData(nil, nil, false), ImageRenderData(nil, nil, true), ImageRenderData(Data(), Data(), true)] {
            XCTAssertNil(drawChatMessagePhoto(arguments: args, data: data, scale: 1))
            XCTAssertNil(drawChatMessagePhotoThumbnail(arguments: args, data: data, scale: 1))
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("photo").path, expected = Data(repeating: 0x59, count: 1_048_576)
        try expected.write(to: URL(fileURLWithPath: path))

        let both = localFilePhotoData(path: path, justThumbail: true)
        var thumb = try XCTUnwrap(both.thumbnail); let full = try XCTUnwrap(both.fullSize)
        XCTAssertEqual(thumb, expected); XCTAssertEqual(full, expected)
        #if os(macOS)
        XCTAssertEqual((thumb as NSData).bytes, (full as NSData).bytes)
        #endif
        thumb[0] = 0x17; XCTAssertEqual(both.fullSize, expected); XCTAssertEqual(thumb[0], 0x17)

        let fullOnly = localFilePhotoData(path: path, justThumbail: false)
        XCTAssertNil(fullOnly.thumbnail); XCTAssertEqual(fullOnly.fullSize, expected)
        let missing = localFilePhotoData(path: "/private/tmp/\(UUID().uuidString)/missing", justThumbail: true)
        XCTAssertNil(missing.thumbnail); XCTAssertNil(missing.fullSize)
    }

    func testFileExtensionUTF16Limit() {
        for (input, exp) in [("project.PDF", "pdf"), ("project.tar.gz", "gz"), ("document.", ""), ("document", "file"), ("file.e\u{301}😀中", "e\u{301}😀中"), ("file.👩🏽‍🚀abc", "file")] {
            XCTAssertEqual(LoomMediaImages.fileExtension(input), exp)
        }
    }

    #if os(macOS)
    func testAPictureThatIsStillAnOriginalLooksLikeThePhotoItBecomes() throws {
        let decoder = TestImageDecodeXPC(installShared: true); defer { decoder.invalidate() }
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        var source = try XCTUnwrap(context.makeImage())
        func shown(_ orientation: Int, _ size: CGSize, secret: Bool = false) throws -> (LoomPixelImage, (CGFloat, CGFloat) -> [Int]) {
            let file = NSMutableData(), writer = try XCTUnwrap(CGImageDestinationCreateWithData(file, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(writer, source, [kCGImagePropertyOrientation: orientation] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(writer))
            let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: size, boundingSize: size), data = ImageRenderData(nil, file as Data, true)
            var drawn: LoomPicture?; let done = expectation(description: "drawn")
            DispatchQueue.global().async { drawn = secret ? drawChatSecretPhoto(arguments: arguments, data: data, scale: 1, onlyThumbnail: true, isOriginal: true) : drawChatMessagePhoto(arguments: arguments, data: data, scale: 1, isOriginal: true); done.fulfill() }
            wait(for: [done], timeout: 20); let picture = try XCTUnwrap(drawn)
            return (try XCTUnwrap(picture.makeImage()), { x, y in (picture.colorAt(CGPoint(x: x, y: y)).components ?? []).prefix(4).map { Int(($0 * 255).rounded()) } })
        }
        let (flat, color) = try shown(1, CGSize(width: 80, height: 40))
        XCTAssertEqual([flat.width, flat.height], [80, 40])
        XCTAssertGreaterThan(color(20, 20)[0], 200); XCTAssertLessThan(color(20, 20)[1], 60)
        for x in [44, 60] { XCTAssertEqual(color(CGFloat(x), 20), [255, 255, 255, 255]) }
        let stripes = try XCTUnwrap(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for x in 0 ..< 400 { stripes.setFillColor(CGColor(red: CGFloat(x % 2), green: 0, blue: 0, alpha: 1)); stripes.fill(CGRect(x: x, y: 0, width: 1, height: 200)) }
        source = try XCTUnwrap(stripes.makeImage())
        let hidden = try shown(1, CGSize(width: 80, height: 40), secret: true).1
        for x in 10 ..< 30 { XCTAssertLessThan(abs(hidden(CGFloat(x), 20)[0] - hidden(CGFloat(x + 1), 20)[0]), 24) }
        for secret in [false, true] {
            let turned = try shown(6, CGSize(width: 40, height: 80), secret: secret).1
            XCTAssertLessThan(turned(20, 10)[1], 100, "\(secret)")
            XCTAssertGreaterThan(turned(20, 70)[1], 200, "\(secret)")
        }
    }

    func testExtensionImagesAreKeptForEachBackingScale() throws {
        let orig = System.backingScale; defer { System.updateScaleFactor(orig) }
        for (scale, exp) in [(CGFloat(1), 42), (CGFloat(2), 84)] {
            System.updateScaleFactor(scale)
            let img = try XCTUnwrap(extensionImage(fileExtension: "pdf"))
            XCTAssertEqual([img.width, img.height], [exp, exp])
            XCTAssertTrue(img === extensionImage(fileExtension: "pdf"))
        }
    }
    #endif
}
