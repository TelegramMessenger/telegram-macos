import AppKit
import XCTest
import TGUIKit
@testable import TelegramMediaImages
@testable import TelegramMediaUtils

final class FileExtensionThumbnailTests: XCTestCase {
    func testFileExtensionUsesBetaUTF16Limit() {
        XCTAssertEqual(LoomMediaImages.fileExtension("project.PDF"), "pdf")
        XCTAssertEqual(LoomMediaImages.fileExtension("project.tar.gz"), "gz")
        XCTAssertEqual(LoomMediaImages.fileExtension("document."), "")
        XCTAssertEqual(LoomMediaImages.fileExtension("document"), "file")
        XCTAssertEqual(LoomMediaImages.fileExtension("file.e\u{301}😀中"), "e\u{301}😀中")
        XCTAssertEqual(LoomMediaImages.fileExtension("file.👩🏽‍🚀abc"), "file")
    }

    func testThumbnailCacheRegeneratesWhenBackingScaleChanges() throws {
        let originalScale = System.backingScale
        defer { System.updateScaleFactor(originalScale) }

        System.updateScaleFactor(1)
        let standard = try XCTUnwrap(extensionImage(fileExtension: "pdf"))
        XCTAssertEqual(standard.width, 42)
        XCTAssertEqual(standard.height, 42)
        XCTAssertTrue(standard === extensionImage(fileExtension: "pdf"))

        System.updateScaleFactor(2)
        let retina = try XCTUnwrap(extensionImage(fileExtension: "pdf"))
        XCTAssertEqual(retina.width, 84)
        XCTAssertEqual(retina.height, 84)
        XCTAssertTrue(retina === extensionImage(fileExtension: "pdf"))
    }
}
