import Foundation
import XCTest
@testable import PlatformServices

final class PlatformVideoMediaTests: XCTestCase {
    private final class Media: PlatformVideoMedia {
        var seconds: [Double] = []

        func sizeAndDuration(path: String) -> (size: CGSize, duration: Double)? { nil }
        func previewImage(path: String, pathExtension: String, maximumSize: CGSize, seconds: Double, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformImage? {
            self.seconds.append(seconds)
            return openByteSource == nil ? .empty : nil
        }
        func makeFrameReader(path: String, pathExtension: String, targetFps: Int, openByteSource: (() -> PlatformVideoByteSource?)?) -> PlatformVideoFrameReader? { nil }
        func makeFrameWriter(url: URL, size: CGSize, fps: Int) -> PlatformVideoFrameWriter? { nil }
        func image(fromSampleBuffer sampleBuffer: AnyObject) -> PlatformImage? { nil }
    }

    func testAPreviewWithoutATimeIsTheFirstFrame() {
        let media = Media(), size = CGSize(width: 8, height: 8)
        XCTAssertNotNil(media.previewImage(path: "film", pathExtension: "", maximumSize: size))
        XCTAssertNil(media.previewImage(path: "film", pathExtension: "mp4", maximumSize: size, openByteSource: { nil }))
        XCTAssertNotNil(media.previewImage(path: "film", pathExtension: "", maximumSize: size, seconds: 0.5, openByteSource: nil))
        XCTAssertEqual(media.seconds, [0, 0, 0.5])
    }

    func testAPlatformOffersOnlyTheVideoMediaItWasGiven() {
        let media = Media()
        XCTAssertNil(Platform.headless().videoMedia)
        XCTAssertTrue(Platform.headless(videoMedia: media).videoMedia === media)
    }
}
