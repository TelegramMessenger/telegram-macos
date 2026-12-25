import XCTest
@testable import TelegramMedia

final class MediaBoxAssetTests: XCTestCase {
    func testFirstFrameFitsTheCacheLimitAndUsesTrackRotation() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { root.deleteLastPathComponent() }
        let fixtures = root.appendingPathComponent("tools/tests/video-playback/fixtures")
        let size = CGSize(width: 64, height: 64)
        let plain = try XCTUnwrap(mediaBoxFirstFrame(path: fixtures.appendingPathComponent("h264.mp4").path, maximumSize: size))
        let rotated = try XCTUnwrap(mediaBoxFirstFrame(path: fixtures.appendingPathComponent("h264-rotated.mp4").path, maximumSize: size))
        XCTAssertEqual(plain.width, 64)
        XCTAssertEqual(plain.height, 48)
        XCTAssertEqual(rotated.width, plain.height)
        XCTAssertEqual(rotated.height, plain.width)
        XCTAssertNil(mediaBoxFirstFrame(path: fixtures.appendingPathComponent("missing.mov").path, maximumSize: size))
    }

    func testFilesWithoutAnExtensionAreReadThroughTheByteLoader() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { root.deleteLastPathComponent() }
        let cached = FileManager.default.temporaryDirectory.appendingPathComponent("media-box-" + UUID().uuidString)
        try FileManager.default.copyItem(at: root.appendingPathComponent("tools/tests/video-playback/fixtures/h264.mp4"), to: cached)
        defer { try? FileManager.default.removeItem(at: cached) }
        let asset = mediaBoxAsset(path: cached.path, pathExtension: "mp4", mimeType: "video/mp4").urlAsset
        XCTAssertEqual(asset.url.scheme, "tgmediabox")
        XCTAssertGreaterThan(asset.duration.seconds, 0)
        let frame = try XCTUnwrap(mediaBoxFirstFrame(path: cached.path, maximumSize: CGSize(width: 64, height: 64)))
        XCTAssertEqual(frame.width, 64)
        try FileManager.default.removeItem(at: cached)
        XCTAssertNil(mediaBoxFirstFrame(path: cached.path, maximumSize: CGSize(width: 64, height: 64)))
    }
}
