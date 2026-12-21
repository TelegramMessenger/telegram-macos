import AVFoundation
import SwiftSignalKit
import XCTest
@testable import ImageCanvasUI

final class EditVideoStreamingWriterTests: XCTestCase {
    func testStreamingReencodeWritesTheTrimmedRangeAsH264() throws {
        let fixtures = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures").standardizedFileURL
        for (name, muted) in [("h264.mp4", false), ("hevc.mp4", false), ("h264.mp4", true)] {
            let spec = EditVideoRenderSpec(url: fixtures.appendingPathComponent(name), trimStart: 0.5, trimEnd: 2.5, isMuted: muted, tools: [.contrast: 20])
            let growth = Atomic<Int>(value: 0)
            var output: URL?
            let done = expectation(description: name)
            let disposable = EditVideoExport.streamingReencode(spec, fileGrowth: { _, _, _ in _ = growth.modify { $0 + 1 } }).start(next: {
                output = $0
                done.fulfill()
            })
            wait(for: [done], timeout: 60)
            disposable.dispose()
            let url = try XCTUnwrap(output, name)
            defer { try? FileManager.default.removeItem(at: url) }
            let asset = AVURLAsset(url: url)
            let video = try XCTUnwrap(asset.tracks(withMediaType: .video).first, name)
            let reader = try AVAssetReader(asset: asset)
            let samples = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
            reader.add(samples)
            XCTAssertTrue(reader.startReading(), name)
            var times: [Double] = []
            while let sample = samples.copyNextSampleBuffer() {
                if CMSampleBufferGetNumSamples(sample) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
            }
            times.sort()
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(video.formatDescriptions.first as! CMFormatDescription), kCMVideoCodecType_H264, name)
            XCTAssertEqual(video.naturalSize, CGSize(width: 128, height: 96), name)
            XCTAssertEqual(times.count, 20, name)
            XCTAssertEqual(times.first ?? -1, 0.2, accuracy: 0.0001, name)
            XCTAssertEqual(times.last ?? -1, 2.1, accuracy: 0.0001, name)
            XCTAssertEqual(asset.duration.seconds, 2.0, accuracy: 0.1, name)
            XCTAssertEqual(asset.tracks(withMediaType: .audio).count, muted ? 0 : 1, name)
            XCTAssertGreaterThan(growth.with { $0 }, 0, name)
        }
    }
}
