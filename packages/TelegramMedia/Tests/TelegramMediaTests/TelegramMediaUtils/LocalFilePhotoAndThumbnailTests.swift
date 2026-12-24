import Foundation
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
