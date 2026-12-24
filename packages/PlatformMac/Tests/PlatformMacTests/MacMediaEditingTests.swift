import AVFoundation
import PlatformMac
import XCTest

final class MacMediaEditingTests: XCTestCase {
    private func movie(frames: Int, timescale: Int32) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("media-editing-\(UUID().uuidString).mp4")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.movieTimeScale = timescale
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 128])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 128, kCVPixelBufferHeightKey as String: 128,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
        let frame = try XCTUnwrap(buffer)
        for index in 0 ..< frames {
            let deadline = Date().addingTimeInterval(5)
            while !input.isReadyForMoreMediaData, Date() < deadline { Thread.sleep(forTimeInterval: 0.001) }
            XCTAssertTrue(adaptor.append(frame, withPresentationTime: CMTime(value: Int64(index) * 1001, timescale: 30000)))
        }
        input.markAsFinished()
        let done = expectation(description: "movie")
        writer.finishWriting { done.fulfill() }
        wait(for: [done], timeout: 10)
        return url
    }

    private func exports(_ composition: PlatformVideoComposition, with editing: PlatformMediaEditing) -> Bool {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("media-editing-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: output) }
        let done = expectation(description: "export")
        var succeeded = false
        let export = editing.export(.composition(composition), to: output, fileType: .mp4, timeRange: nil, optimizeForNetwork: false) {
            succeeded = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        export.cancel()
        return succeeded
    }

    func testInstructionsCoverMoviesWithAnyTimescale() throws {
        let editing = try XCTUnwrap(MacPlatform().mediaEditing)
        let url = try movie(frames: 47, timescale: 1000)
        for step in 0 ..< 4 {
            let first = 0.301 + Double(step) * 0.01337, second = first + 0.4 + Double(step) * 0.0071
            let builder = editing.makeCompositionBuilder()
            let track = try XCTUnwrap(builder.insertVideo(from: url, range: nil, at: 0, intoTrack: nil))
            let bounds = [0, first, second, track.timeRange.duration]
            builder.applyCustomCompositor(renderSize: CGSize(width: 128, height: 128), frameDuration: (1, 30), instructions: zip(bounds, bounds.dropFirst()).map { start, end in
                (PlatformMediaRange(start: start, end: end), [track.trackID], { _, frames in frames(track.trackID) })
            })
            XCTAssertTrue(exports(builder.build(), with: editing), "\(step)")
        }
    }

    func testJoinedClipsLeaveNoGap() throws {
        let editing = try XCTUnwrap(MacPlatform().mediaEditing)
        let url = try movie(frames: 47, timescale: 1000)
        let clip = AVURLAsset(url: url).duration
        let builder = editing.makeCompositionBuilder()
        var cursor = 0.0
        var trackID: Int32?
        for _ in 0 ..< 3 {
            let inserted = try XCTUnwrap(builder.insertVideo(from: url, range: nil, at: cursor, intoTrack: trackID))
            trackID = inserted.trackID
            cursor += inserted.timeRange.duration
        }
        XCTAssertEqual(builder.build().duration, clip.seconds * 3, accuracy: 0.000_001)
    }

    func testPlayerIsLoadedOnlyWhileItHasMedia() throws {
        let player = try XCTUnwrap(MacPlatform().makeMediaPlayer())
        XCTAssertFalse(player.isLoaded)
        player.load(.url(try movie(frames: 5, timescale: 600)))
        XCTAssertTrue(player.isLoaded)
        player.clear()
        XCTAssertFalse(player.isLoaded)
    }
}
