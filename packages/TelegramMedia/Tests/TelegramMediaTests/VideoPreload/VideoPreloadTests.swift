import Postbox
import TelegramCore
import XCTest
@testable import TelegramMedia

final class VideoPreloadTests: XCTestCase {
    private func video(_ id: Int64, _ w: Int32, _ h: Int32, codec: String?) -> TelegramMediaFile {
        makeTestFile(id: id, mimeType: "video/mp4", attributes: [.Video(duration: 10, size: PixelDimensions(width: w, height: h), flags: [], preloadSize: nil, coverTime: nil, videoCodec: codec)])
    }
    private func playlist(_ id: Int64, for fileId: Int64) -> TelegramMediaFile {
        makeTestFile(id: id, mimeType: "application/x-mpegurl", attributes: [.FileName(fileName: "mtproto:\(fileId)")])
    }
    private func storyboard(_ id: Int64, _ mime: String, _ w: Int32, _ h: Int32, _ name: String) -> TelegramMediaFile {
        makeTestFile(id: id, mimeType: mime, attributes: [.ImageSize(size: PixelDimensions(width: w, height: h)), .FileName(fileName: name), .Video(duration: 10, size: PixelDimensions(width: w, height: h), flags: [], preloadSize: nil, coverTime: nil, videoCodec: "h264")])
    }
    private func qualitySet(_ alts: [TelegramMediaFile]) -> HLSQualitySet? {
        HLSQualitySet(baseFile: .standalone(media: makeTestFile(id: 1, mimeType: "video/mp4", alternatives: alts)))
    }

    func testHLSQualitySetSelectionAndValidation() throws {
        let set = try XCTUnwrap(qualitySet([
            video(10, 1280, 720, codec: "h264"), video(11, 854, 480, codec: "hevc"), video(12, 1920, 1080, codec: "av1"), video(13, 640, 360, codec: nil),
            playlist(20, for: 10), playlist(21, for: 11), playlist(22, for: 12),
            storyboard(30, "application/x-tgstoryboard", 320, 180, "storyboard"), storyboard(31, "application/x-tgstoryboardmap", 320, 180, "mtproto:30"),
        ]))
        XCTAssertEqual(set.qualityFiles.mapValues(\.media.fileId.id), [720: 10, 480: 11])
        XCTAssertEqual(set.playlistFiles.mapValues(\.media.fileId.id), [720: 20, 480: 21])

        let override = try XCTUnwrap(qualitySet([video(10, 1280, 720, codec: "h264"), video(11, 720, 1280, codec: "h265"), playlist(20, for: 11)]))
        XCTAssertEqual(override.qualityFiles.mapValues(\.media.fileId.id), [720: 11])
        XCTAssertEqual(override.playlistFiles.mapValues(\.media.fileId.id), [720: 20])

        let invalid: [[TelegramMediaFile]] = [
            [storyboard(30, "application/x-tgstoryboard", 1280, 720, "mtproto:30"), storyboard(31, "application/x-tgstoryboardmap", 1280, 720, "mtproto:30"), playlist(20, for: 30), playlist(21, for: 31)],
            [video(10, 1280, 720, codec: "h264")],
            [video(10, 1280, 720, codec: "h264"), video(11, 854, 480, codec: "h264"), playlist(20, for: 10)],
            [video(10, 1280, 720, codec: "h264"), makeTestFile(id: 20, mimeType: "application/x-mpegurl", attributes: [.FileName(fileName: "playlist.m3u8")])],
            [],
        ]
        for alts in invalid { XCTAssertNil(qualitySet(alts)) }
    }

    func testHLSVideoContentQualityKeyAndPrefixPreload() {
        let qualityCases: [([Int], UniversalVideoContentVideoQuality?, Int?)] = [
            ([], .quality(480), nil), ([720, 360, 480], .quality(480), 480), ([360, 720, 480], .quality(620), 720),
            ([720, 480], .quality(600), 480), ([480, 720], .quality(600), 480), ([.max, .min], .quality(0), Int.max),
            ([-1, 720], .quality(.max), 720), ([.max, 480], .quality(.min), 480), ([720, 480], nil, 720), ([480, 360], .auto, 360),
        ]
        for (keys, initial, expected) in qualityCases { XCTAssertEqual(HLSVideoContent.qualityKey(keys: keys, initialQuality: initial), expected) }

        let max = VideoPrefixPreload.maximumBytes
        let preloadCases: [(Int64?, Double, Double, Int64)] = [
            (.max, 4, 3, max), (Int64.max - VideoPrefixPreload.headerBytes / 2, 3, 2, max),
            (12_345, 12, 1, 12_345), (4_194_304, 12, 1, 655_360), (4_194_304, 120, 1, VideoPrefixPreload.minimumBytes), (nil, 12, 1, max),
        ]
        for (size, md, pd, exp) in preloadCases { XCTAssertEqual(VideoPrefixPreload.length(size: size, mediaDuration: md, preloadDuration: pd), exp) }
    }
}
