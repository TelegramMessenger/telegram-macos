import LoomCore
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import TelegramMedia

final class MediaBoxAssetTests: XCTestCase {
    private let fixtures = (0 ..< 6).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }.appendingPathComponent("tools/tests/video-playback/fixtures")

    func testFirstFrameFitsTheCacheLimitAndUsesTrackRotation() throws {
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
        let cached = FileManager.default.temporaryDirectory.appendingPathComponent("media-box-" + UUID().uuidString)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("h264.mp4"), to: cached)
        defer { try? FileManager.default.removeItem(at: cached) }
        let asset = mediaBoxAsset(path: cached.path, pathExtension: "mp4", mimeType: "video/mp4").urlAsset
        XCTAssertEqual(asset.url.scheme, "tgmediabox")
        XCTAssertGreaterThan(asset.duration.seconds, 0)
        let frame = try XCTUnwrap(mediaBoxFirstFrame(path: cached.path, maximumSize: CGSize(width: 64, height: 64)))
        XCTAssertEqual(frame.width, 64)
        try FileManager.default.removeItem(at: cached)
        XCTAssertNil(mediaBoxFirstFrame(path: cached.path, maximumSize: CGSize(width: 64, height: 64)))
    }

    func testTheStripOfAFilmHasAPictureForEveryPlace() throws {
        let done = expectation(description: "strip"), path = fixtures.appendingPathComponent("h264-rotated.mp4").path
        var strips: [[LoomPixelImage]] = []
        let disposable = videoFileScrubberThumbs(path: path, size: CGSize(width: 32, height: 24), count: 5).start(next: { images, _ in strips.append(images) }, completed: { done.fulfill() })
        defer { disposable.dispose() }
        wait(for: [done], timeout: 20)
        XCTAssertEqual(strips.map(\.count), [5, 5, 5, 5, 5])
        XCTAssertGreaterThan(Set(strips.last!.map { PlatformImage($0).pixels?.premultipliedRGBA }).count, 1)
        XCTAssertTrue(strips.last!.allSatisfy { $0.width < $0.height })
    }
}
