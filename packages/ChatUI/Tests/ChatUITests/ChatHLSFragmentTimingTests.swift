import XCTest
import Foundation
import HLSPlayback
import TelegramMediaPlayer
import MediaDecodeXPC
import MediaDecodeServer

final class ChatHLSFragmentTimingTests: XCTestCase {
    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardizedFileURL
    }

    private func fixture(_ name: String) -> URL {
        repositoryRoot.appendingPathComponent("submodules/telegram-ios/submodules/MediaPlayer/Tests/Fixtures/\(name).mp4")
    }

    private func assertTrack(_ actual: MediaDecodeTiming.Track?, _ expected: FFMpegMediaInfo.Info?, _ label: String) {
        XCTAssertEqual(actual == nil, expected == nil, label)
        if let actual, let expected {
            XCTAssertEqual(actual.start, expected.startTime.seconds, accuracy: 0.000001, label)
            XCTAssertEqual(actual.duration, expected.duration.seconds, accuracy: 0.000001, label)
        }
    }

    private func timing(_ url: URL) throws -> MediaDecodeTiming {
        let file = try FileHandle(forReadingFrom: url)
        defer { file.closeFile() }
        let values = try XCTUnwrap(MediaDecodeTimingProbe.read(file: file, fragment: true))
        return try XCTUnwrap(MediaDecodeTiming(values: values))
    }

    func testNativePartTimingMatchesRealFFmpegProbeIncludingAACPriming() throws {
        for name in ["fragment", "fragment720", "fragment-videoedit", "fragment-edit"] {
            let url = fixture(name)
            let data = try Data(contentsOf: url)
            XCTAssertNotNil(HLSFragmentTiming.parse(data), name)
            let expected = try XCTUnwrap(extractFFMpegMediaInfo(path: url.path), name)
            let actual = try timing(url)
            assertTrack(actual.audio, expected.audio, name + " audio")
            assertTrack(actual.video, expected.video, name + " video")
            XCTAssertEqual(actual.videoCodecName, expected.video?.codecName, name)
        }
    }

    func testNativePartTimingFallsBackForAnOrdinaryMP4() throws {
        let url = repositoryRoot.appendingPathComponent("tools/tests/video-playback/fixtures/h264.mp4")
        let data = try Data(contentsOf: url)
        XCTAssertNil(HLSFragmentTiming.parse(data))
        let expected = try XCTUnwrap(extractFFMpegMediaInfo(path: url.path))
        XCTAssertNotNil(expected.audio)
        XCTAssertNotNil(expected.video)
        let actual = try timing(url)
        assertTrack(actual.audio, expected.audio, "fallback audio")
        assertTrack(actual.video, expected.video, "fallback video")
        XCTAssertEqual(actual.videoCodecName, expected.video?.codecName)
    }
}
