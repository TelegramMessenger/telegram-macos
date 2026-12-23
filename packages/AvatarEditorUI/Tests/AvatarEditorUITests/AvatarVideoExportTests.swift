import AVFoundation
import XCTest
@testable import AvatarEditorUI

final class AvatarVideoExportTests: XCTestCase {
    func testPreparedVideoEndsWithThePictureWhenAudioIsLonger() throws {
        let url = try writeVideo()
        let sound = url.appendingPathExtension("caf")
        let movie = url.appendingPathExtension("mov")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: sound)
            try? FileManager.default.removeItem(at: movie)
        }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000))
        buffer.frameLength = buffer.frameCapacity
        try AVAudioFile(forWriting: sound, settings: format.settings).write(from: buffer)
        let source = AVMutableComposition()
        for file in [url, sound] {
            let asset = AVURLAsset(url: file)
            let input = try XCTUnwrap(asset.tracks.first)
            let track = try XCTUnwrap(source.addMutableTrack(withMediaType: input.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid))
            try track.insertTimeRange(input.timeRange, of: input, at: .zero)
        }
        let export = try XCTUnwrap(AVAssetExportSession(asset: source, presetName: AVAssetExportPresetPassthrough))
        export.outputURL = movie
        export.outputFileType = .mov
        let done = expectation(description: "muxed")
        export.exportAsynchronously { done.fulfill() }
        wait(for: [done], timeout: 20)
        XCTAssertEqual(export.status, .completed)

        let asset = AVURLAsset(url: movie)
        XCTAssertEqual(asset.duration.seconds, 1, accuracy: 0.001)
        let prepared = try XCTUnwrap(prepareEditedAvatarVideo(asset))
        XCTAssertEqual(prepared.composition.duration.seconds, 0.2, accuracy: 0.001)
        XCTAssertTrue(prepared.composition.tracks(withMediaType: .audio).isEmpty)
    }

    func testWriterCompletesOnceWithSequenceDuration() throws {
        let url = try writeVideo()
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(AVURLAsset(url: url).duration.seconds, 0.2, accuracy: 0.001)
    }

    private func writeVideo() throws -> URL {
        var sequence = try XCTUnwrap(AvatarVideoFrameSequence(startFrame: 3, endFrame: 15, fps: 60))
        let export = try AvatarVideoExport(codec: AVVideoCodecType.h264.rawValue)
        let completed = expectation(description: "completed")
        completed.assertForOverFulfill = true
        var path: String?
        export.start(queue: DispatchQueue(label: "avatar-export-test"), isCancelled: { false }, next: {
            guard let sample = sequence.next() else { return .finished(sequence.duration) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 640, 640, kCVPixelFormatType_32BGRA, nil, &buffer)
            return buffer.map { .frame($0, sample.time) } ?? .failed
        }, completed: {
            path = $0
            completed.fulfill()
        })
        wait(for: [completed], timeout: 20)
        export.cancel()
        return URL(fileURLWithPath: try XCTUnwrap(path))
    }
}
