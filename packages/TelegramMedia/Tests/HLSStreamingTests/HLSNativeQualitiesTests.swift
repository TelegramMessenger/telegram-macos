import HLSPlayback
import Postbox
import TelegramCore
import XCTest
@testable import HLSStreaming

final class HLSNativeQualitiesTests: XCTestCase {
    private func video(_ id: Int64, _ width: Int32, _ height: Int32, size: Int64?) -> TelegramMediaFile {
        makeTestFile(id: id, mimeType: "video/mp4", size: size, attributes: [.Video(duration: 10, size: PixelDimensions(width: width, height: height), flags: [], preloadSize: nil, coverTime: nil, videoCodec: "h264")])
    }

    private func playlist(_ id: Int64, for file: Int64) -> TelegramMediaFile {
        makeTestFile(id: id, mimeType: "application/x-mpegurl", attributes: [.FileName(fileName: "mtproto:\(file)")])
    }

    private func qualities(_ alternatives: [TelegramMediaFile]) -> (levels: [HLSLevel], files: [HLSNativeQualityFile])? {
        hlsNativeQualities(file: .standalone(media: makeTestFile(alternatives: alternatives)))
    }

    func testQualitiesAreSortedAndNumberedAsLevels() throws {
        let found = try XCTUnwrap(qualities([
            video(10, 1280, 720, size: 10000), video(11, 854, 480, size: 5000), video(12, 1920, 1080, size: 0),
            playlist(20, for: 10), playlist(21, for: 11), playlist(22, for: 12),
        ]))
        XCTAssertEqual(found.levels.map(\.key), [480, 720])
        XCTAssertEqual(found.levels.map(\.bandwidth), [4000, 8000])
        XCTAssertEqual(found.files.map(\.level), [0, 1])
        XCTAssertEqual(found.files.map(\.file.media.fileId.id), [11, 10])
        XCTAssertEqual(found.files.map(\.playlistFile.media.fileId.id), [21, 20])
        XCTAssertEqual(found.files.map(\.size), [5000, 10000])
        XCTAssertNil(qualities([video(10, 1280, 720, size: nil), playlist(20, for: 10)]))
        XCTAssertNil(qualities([]))
    }
}
