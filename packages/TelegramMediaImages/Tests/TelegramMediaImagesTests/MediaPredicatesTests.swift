import Postbox
import TelegramCore
import XCTest
@testable import TelegramMediaImages

final class MediaPredicatesTests: XCTestCase {
    private func file(_ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: 10, attributes: attributes, alternativeRepresentations: [])
    }

    func testMusicFileIsFoundAfterOtherAttributes() {
        XCTAssertTrue(file([.FileName(fileName: "a.mp3"), .Audio(isVoice: false, duration: 5, title: nil, performer: nil, waveform: nil)]).isMusicFile)
        XCTAssertFalse(file([.FileName(fileName: "a.ogg"), .Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: nil)]).isMusicFile)
        XCTAssertFalse(file([.FileName(fileName: "a.bin")]).isMusicFile)
    }

    func testSilentVideoIsFoundAfterOtherAttributes() {
        XCTAssertTrue(file([.FileName(fileName: "a.mp4"), .Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [.isSilent], preloadSize: nil, coverTime: nil, videoCodec: nil)]).hasNoSound)
        XCTAssertFalse(file([.FileName(fileName: "a.mp4"), .Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]).hasNoSound)
    }
}
