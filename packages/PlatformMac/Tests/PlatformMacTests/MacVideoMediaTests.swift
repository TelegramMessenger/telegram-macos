import AVFoundation
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacVideoMediaTests: XCTestCase {
    func testAFilmTellsItsSizeAndLength() throws {
        let media = MacVideoMedia(), size = CGSize(width: 128, height: 96)
        let context = try XCTUnwrap(CGContext(data: nil, width: 128, height: 96, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let picture = try XCTUnwrap(MacPlatform.makePlatformServices().image(try XCTUnwrap(context.makeImage())))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("film-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try XCTUnwrap(media.makeFrameWriter(url: url, size: size, fps: 30))
        for frame in 0 ..< 6 { XCTAssertTrue(writer.append(picture, atFrame: frame)) }
        XCTAssertTrue(writer.finish(frameCount: 6))

        let film = try XCTUnwrap(media.sizeAndDuration(path: url.path))
        XCTAssertEqual(film.size, size)
        XCTAssertEqual(film.duration, CMTimeGetSeconds(AVURLAsset(url: url).duration))
        let preview = try XCTUnwrap(media.previewImage(path: url.path, pathExtension: "", maximumSize: size, seconds: 0.1, openByteSource: nil))
        XCTAssertEqual([preview.width, preview.height], [128, 96])
    }

    func testAMissingFilmTellsNothing() {
        XCTAssertNil(MacVideoMedia().sizeAndDuration(path: "/missing-\(UUID().uuidString).mp4"))
    }
}
