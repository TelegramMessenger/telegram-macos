import XCTest
@testable import TelegramMedia

final class MediaBoxAssetTests: XCTestCase {
    func testContentTypeUsesMimeThenExtensionThenMP4() {
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "mov"), "com.apple.quicktime-movie")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "mp4"), "public.mpeg-4")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "mp4", mimeType: "video/quicktime"), "com.apple.quicktime-movie")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "mov", mimeType: "video/mp4"), "public.mpeg-4")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "MOV", mimeType: "video/x-unknown"), "com.apple.quicktime-movie")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "m4a"), "com.apple.m4a-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "m4a", mimeType: "audio/mp4"), "public.mpeg-4-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: nil), "public.mpeg-4")
    }
}
