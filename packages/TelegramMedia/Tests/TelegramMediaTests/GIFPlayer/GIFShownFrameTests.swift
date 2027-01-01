import Colors
import LoomApp
import LoomUI
import MediaDecodeXPC
import MediaPlayerCore
import PlatformServices
#if canImport(PlatformMac)
import PlatformMac
#endif
#if canImport(CoreMedia)
import CoreMedia
#endif
import XCTest
@testable import TelegramMedia

final class GIFShownFrameTests: XCTestCase {
    private func frame(_ level: UInt8) throws -> MediaDecodeSampleBuffer {
        #if canImport(CoreMedia)
        let sample = try makeTestVideoSampleBuffer(width: 8, height: 4)
        let buffer = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
        XCTAssertEqual(CVPixelBufferLockBaseAddress(buffer, []), kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        memset(try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)), Int32(level), CVPixelBufferGetBytesPerRow(buffer) * 4)
        return sample
        #else
        let bytes = (0 ..< 32).flatMap { _ -> [UInt8] in [level, level, level, 255] }
        return MediaDecodeSampleBuffer(.video(try XCTUnwrap(MediaPlaneBuffer(format: .bgra, width: 8, height: 4, bytes: bytes))), position: .zero, duration: .zero)
        #endif
    }

    func testThePictureIsTheLastShownFrameAsTheCellCropsIt() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        #if canImport(PlatformMac)
        Platform.install(Platform.headless(videoMedia: MacPlatform.makePlatformServices().videoMedia))
        #else
        Platform.install(Platform.headless(videoMedia: MediaDecodeVideoMedia()))
        #endif
        let display = takeSampleBufferLayer(), cell = CGSize(width: 100, height: 100)
        XCTAssertNil(display.picture(filling: cell))
        for level in [40, 200] as [UInt8] {
            display.show(try frame(level))
            let picture = try XCTUnwrap(display.picture(filling: cell))
            XCTAssertEqual([picture.width, picture.height], [4, 4])
            XCTAssertEqual(try XCTUnwrap(PlatformImage(picture).pixels).premultipliedRGBA[0], level)
        }
        let wide = try XCTUnwrap(display.picture(filling: CGSize(width: 80, height: 20)))
        XCTAssertEqual([wide.width, wide.height], [8, 2])
        display.removeImage()
        XCTAssertNil(display.picture(filling: cell))
    }
}
