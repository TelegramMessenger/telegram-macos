import XCTest
import Foundation
import MediaDecodeXPC
import MediaDecodeServer

final class ChatHLSFragmentTimingTests: XCTestCase {
    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardizedFileURL
    }

    private func fixture(_ name: String) -> URL {
        repositoryRoot.appendingPathComponent("submodules/telegram-ios/submodules/MediaPlayer/Tests/Fixtures/\(name).mp4")
    }

    private func assertTrack(_ actual: MediaDecodeTiming.Track?, _ probed: MediaDecodeTiming.Track?, _ label: String) {
        XCTAssertEqual(actual == nil, probed == nil, label)
        if let actual, let probed {
            XCTAssertEqual(actual.start, probed.start, accuracy: 0.000001, label)
            XCTAssertEqual(actual.duration, probed.duration - probed.start, accuracy: 0.000001, label)
        }
    }

    private func timing(_ url: URL, fragment: Bool = true) throws -> MediaDecodeTiming {
        let file = try FileHandle(forReadingFrom: url)
        defer { file.closeFile() }
        let values = try XCTUnwrap(MediaDecodeTimingProbe.read(file: file, fragment: fragment))
        return try XCTUnwrap(MediaDecodeTiming(values: values))
    }

    func testNativePartTimingMatchesRealFFmpegProbeIncludingAACPriming() throws {
        for name in ["fragment", "fragment720", "fragment-videoedit", "fragment-edit"] {
            let url = fixture(name)
            let data = try Data(contentsOf: url)
            XCTAssertNotNil(MediaDecodeTimingProbe.values(ofFragment: data, size: Int64(data.count)), name)
            let expected = try timing(url, fragment: false)
            let actual = try timing(url)
            assertTrack(actual.audio, expected.audio, name + " audio")
            assertTrack(actual.video, expected.video, name + " video")
            XCTAssertEqual(actual.videoCodecName, expected.videoCodecName, name)
        }
    }

    func testNativePartTimingFallsBackForAnOrdinaryMP4() throws {
        let url = repositoryRoot.appendingPathComponent("tools/tests/video-playback/fixtures/h264.mp4")
        let data = try Data(contentsOf: url)
        XCTAssertNil(MediaDecodeTimingProbe.values(ofFragment: data, size: Int64(data.count)))
        let expected = try timing(url, fragment: false)
        XCTAssertNotNil(expected.audio)
        XCTAssertNotNil(expected.video)
        let actual = try timing(url)
        assertTrack(actual.audio, expected.audio, "fallback audio")
        assertTrack(actual.video, expected.video, "fallback video")
        XCTAssertEqual(actual.videoCodecName, expected.videoCodecName)
    }
}
