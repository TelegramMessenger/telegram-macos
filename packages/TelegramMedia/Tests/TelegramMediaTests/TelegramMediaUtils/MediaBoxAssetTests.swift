import PlatformServices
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
        let source = mediaBoxVideoSource(path: cached.path, pathExtension: "mp4", mimeType: "video/mp4")
        XCTAssertEqual(source.url.scheme, "tgmediabox")
        XCTAssertEqual(source.contentType, "public.mpeg-4")
        XCTAssertGreaterThan(try XCTUnwrap(Platform.current.videoMedia?.thumbnails(of: source).duration).value, 0)
        let frame = try XCTUnwrap(mediaBoxFirstFrame(path: cached.path, maximumSize: CGSize(width: 64, height: 64)))
        XCTAssertEqual(frame.width, 64)
        try FileManager.default.removeItem(at: cached)
        XCTAssertNil(mediaBoxFirstFrame(path: cached.path, maximumSize: CGSize(width: 64, height: 64)))
    }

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

    func testContentTypeResolvesPlayableMimeTypesAndExtensions() {
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: nil, mimeType: "audio/mp3"), "public.mp3")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: nil, mimeType: "audio/x-mpeg"), "public.mp3")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: nil, mimeType: "audio/x-aac"), "public.aac-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: nil, mimeType: "audio/vnd.wave"), "com.microsoft.waveform-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: nil, mimeType: "audio/amr"), "org.3gpp.adaptive-multi-rate-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: nil, mimeType: "audio/ac3"), "public.ac3-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: nil, mimeType: "audio/basic"), "public.au-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: nil, mimeType: "audio/3gpp"), "public.3gpp")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: nil, mimeType: "video/avi"), "public.avi")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: nil, mimeType: "application/vnd.apple.mpegurl"), "public.m3u-playlist")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "amr"), "org.3gpp.adaptive-multi-rate-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "ac3"), "public.ac3-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "eac3"), "public.enhanced-ac3-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "mp2"), "public.mp2")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "m4b"), "com.apple.protected-mpeg-4-audio-b")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "m4r"), "com.apple.mpeg-4-ringtone")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "aifc"), "public.aifc-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "au"), "public.au-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "snd"), "public.au-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "adts"), "public.aac-audio")
        XCTAssertEqual(mediaBoxAssetContentType(pathExtension: "audio/mp3"), "public.mpeg-4")
    }
}
