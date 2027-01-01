import LoomApp
import LottiePlayer
import PlatformServices
import SwiftSignalKit
import XCTest
@testable import MediaDecodeServer
@testable import TelegramMedia

final class MediaBoxAssetTests: XCTestCase {
    private static let helpers: HeadlessIsolatedHelpers = {
        let helpers = HeadlessIsolatedHelpers(), core = MediaDecodeHelperCore()
        helpers.handle(IsolatedHelper.mediaDecode.name) { request, answer in
            DispatchQueue.global(qos: .userInitiated).async {
                switch core.answer(request, isCancelled: { false }) {
                case let .success(message): answer(.message(message))
                case let .failure(code): answer(.failure(code))
                }
            }
        }
        return helpers
    }()

    private let fixtures = (0 ..< 6).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }.appendingPathComponent("tools/tests/video-playback/fixtures")

    private func firstFrame(path: String, size: CGSize = CGSize(width: 64, height: 64)) -> LoomPixelImage? {
        let previous = Platform.current
        Platform.install(Platform.headless(isolatedHelpers: Self.helpers, videoSamples: previous as? PlatformVideoSamples))
        defer { Platform.install(previous) }
        return values(isolatedMediaThumbnail(path: path, maximumSize: size)).first ?? nil
    }

    func testFirstFrameFitsTheCacheLimitAndUsesTrackRotation() throws {
        let plain = try XCTUnwrap(firstFrame(path: fixtures.appendingPathComponent("h264.mp4").path))
        let rotated = try XCTUnwrap(firstFrame(path: fixtures.appendingPathComponent("h264-rotated.mp4").path))
        XCTAssertEqual(plain.width, 64)
        XCTAssertEqual(plain.height, 47)
        XCTAssertEqual(rotated.width, plain.height)
        XCTAssertEqual(rotated.height, plain.width)
        XCTAssertNil(firstFrame(path: fixtures.appendingPathComponent("missing.mov").path))
    }

    func testFilesWithoutAnExtensionAreReadThroughTheByteLoader() throws {
        let cached = FileManager.default.temporaryDirectory.appendingPathComponent("media-box-" + UUID().uuidString)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("h264.mp4"), to: cached)
        defer { try? FileManager.default.removeItem(at: cached) }
        let frame = try XCTUnwrap(firstFrame(path: cached.path))
        XCTAssertEqual(frame.width, 64)
        try FileManager.default.removeItem(at: cached)
        XCTAssertNil(firstFrame(path: cached.path))
    }

    func testTheStripOfAFilmHasAPictureForEveryPlace() throws {
        let path = fixtures.appendingPathComponent("h264-rotated.mp4").path
        let strips = values(videoFileScrubberThumbs(path: path, size: CGSize(width: 32, height: 24), count: 5)).map { images, _ in images }
        XCTAssertEqual(strips.map(\.count), [5, 5, 5, 5, 5])
        XCTAssertGreaterThan(Set(strips.last!.map { PlatformImage($0).pixels?.premultipliedRGBA }).count, 1)
        XCTAssertTrue(strips.last!.allSatisfy { $0.width < $0.height })
    }
}
