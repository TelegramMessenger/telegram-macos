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
        XCTAssertEqual(player.videoGravity, .resizeAspectFill)
        player.videoGravity = .resizeAspect
        XCTAssertEqual(player.videoGravity, .resizeAspect)
        let url = try movie(frames: 5, timescale: 600)
        player.load(.url(url))
        XCTAssertTrue(player.isLoaded)
        let editing = try XCTUnwrap(MacPlatform().mediaEditing)
        let filtered = editing.makePictureComposition(of: .url(url), renderSize: CGSize(width: 64, height: 64), frameDuration: (1, 30), renderer: nil) { image, _ in image }
        player.setVideoComposition(filtered)
        XCTAssertNotNil((player.underlyingPlayer as? AVPlayer)?.currentItem?.videoComposition)
        player.setVideoComposition(nil)
        XCTAssertNil((player.underlyingPlayer as? AVPlayer)?.currentItem?.videoComposition)
        player.clear()
        XCTAssertFalse(player.isLoaded)
    }

    func testPassthroughReencodeAndSampleReader() throws {
        let editing = try XCTUnwrap(MacPlatform().mediaEditing)
        let url = try movie(frames: 10, timescale: 600)
        let builder = editing.makeCompositionBuilder()
        XCTAssertNotNil(builder.insertVideo(from: url, range: nil, at: 0, intoTrack: nil, preserveTransform: true))
        let composition = builder.build()
        XCTAssertGreaterThan(composition.videoDuration, 0)
        XCTAssertNil(composition.audioDuration)
        XCTAssertGreaterThan(composition.nominalFrameRate, 0)

        let passthroughDone = expectation(description: "passthrough")
        var passthroughURL: URL?
        let passthroughOp = editing.exportPassthrough(.composition(composition), toDirectory: FileManager.default.temporaryDirectory, filenamePrefix: "media-editing-pass-\(UUID().uuidString)", optimizeForNetwork: true) {
            passthroughURL = $0
            passthroughDone.fulfill()
        }
        wait(for: [passthroughDone], timeout: 20)
        passthroughOp.cancel()
        let passed = try XCTUnwrap(passthroughURL)
        addTeardownBlock { try? FileManager.default.removeItem(at: passed) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: passed.path))

        let reencodeURL = FileManager.default.temporaryDirectory.appendingPathComponent("media-editing-reencode-\(UUID().uuidString).mp4")
        addTeardownBlock { try? FileManager.default.removeItem(at: reencodeURL) }
        let reencodeDone = expectation(description: "reencode")
        var reencodeSucceeded = false
        let config = PlatformVideoReencodeConfiguration(outputSize: CGSize(width: 128, height: 128), videoBitrate: 400_000, audioChannels: 1, audioBitrate: 32_000, includeAudio: false, optimizeForNetwork: true)
        let reencodeOp = editing.reencode(.composition(composition), to: reencodeURL, configuration: config) {
            reencodeSucceeded = $0
            reencodeDone.fulfill()
        }
        wait(for: [reencodeDone], timeout: 20)
        reencodeOp.cancel()
        XCTAssertTrue(reencodeSucceeded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: reencodeURL.path))

        let reader = try XCTUnwrap(editing.makeSampleReader(for: .composition(composition), audioChannels: nil))
        XCTAssertFalse(reader.hasAudio)
        XCTAssertGreaterThan(reader.nominalFrameRate, 0)
        XCTAssertTrue(reader.startReading())
        var count = 0
        while reader.nextVideoSample() != nil { count += 1 }
        XCTAssertGreaterThan(count, 0)
        XCTAssertFalse(reader.didFailOrCancel)
    }
}
