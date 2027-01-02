import AVFoundation
import LoomAppKit
import SwiftSignalKit
import TelegramMedia
import XCTest
@testable import ImageCanvasUI

final class EditVideoExportTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures").standardizedFileURL

    private func exportedAsset(_ spec: EditVideoRenderSpec, _ name: String, growth: ((String, Int64, Int64) -> Void)? = nil) throws -> AVURLAsset {
        let done = expectation(description: name), url = temporaryFolder().appendingPathComponent("movie.mp4")
        let disposable = EditVideoExport.export(spec, to: url, growth: growth).start(next: { saved in
            XCTAssertTrue(saved, name)
            done.fulfill()
        })
        wait(for: [done], timeout: 60)
        disposable.dispose()
        return AVURLAsset(url: url)
    }

    private func writeFilm(to url: URL, side: Int, frames: Int, rate: Int32 = 30, settings: [String: Any], end: CMTime? = nil, draw: (CVPixelBuffer, Int) -> Void = { _, _ in }) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings.merging([AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: side, AVVideoHeightKey: side]) { $1 })
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: side, kCVPixelBufferHeightKey as String: side])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0 ..< frames {
            var pixels: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &pixels)
            let buffer = try XCTUnwrap(pixels)
            draw(buffer, index)
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.001) }
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: rate)))
        }
        input.markAsFinished()
        if let end { writer.endSession(atSourceTime: end) }
        let written = expectation(description: "written")
        writer.finishWriting { written.fulfill() }
        wait(for: [written], timeout: 60)
    }

    private func writePicture(to url: URL, pixelAspect: Int = 1) throws {
        try writeFilm(to: url, side: 64, frames: 1, settings: [AVVideoPixelAspectRatioKey: [AVVideoPixelAspectRatioHorizontalSpacingKey: pixelAspect, AVVideoPixelAspectRatioVerticalSpacingKey: 1]], end: CMTime(value: 2, timescale: 1))
    }

    private func writeNoise(seconds: Int, side: Int, rate: Int32 = 30) throws -> URL {
        let url = temporaryFolder().appendingPathComponent("noise.mov")
        let noise = try XCTUnwrap(CIFilter(name: "CIRandomGenerator")?.outputImage), context = CIContext()
        try writeFilm(to: url, side: side, frames: seconds * Int(rate), rate: rate, settings: [AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000]]) { buffer, index in
            context.render(noise.transformed(by: CGAffineTransform(translationX: CGFloat(index * 613), y: CGFloat(index * 271))), to: buffer)
        }
        return url
    }

    private func frameTimes(of asset: AVAsset) throws -> [Double] {
        let reader = try AVAssetReader(asset: asset)
        let samples = AVAssetReaderTrackOutput(track: try XCTUnwrap(asset.tracks(withMediaType: .video).first), outputSettings: nil)
        reader.add(samples)
        XCTAssertTrue(reader.startReading())
        var times: [Double] = []
        while let sample = samples.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
        }
        return times.sorted()
    }

    func testAFastFilmIsWrittenAtThirtyFramesForAnAvatarAndAtItsOwnRateByTheEditor() throws {
        let source = try writeNoise(seconds: 1, side: 64, rate: 60)
        for (limit, frames) in [(avatarVideoMaximumBytes, 30), (nil, 60)] as [(Int64?, Int)] {
            var spec = EditVideoRenderSpec(url: source, trimStart: 0, trimEnd: 1, isMuted: true, tools: [.contrast: 20])
            spec.maximumBytes = limit
            XCTAssertEqual(try frameTimes(of: try exportedAsset(spec, "\(frames) frames")).count, frames)
        }
    }

    private func bytes(_ url: URL) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
    }

    func testAFilmThatWouldBeLargerIsWrittenWithinTheLimit() throws {
        let source = try writeNoise(seconds: 20, side: 256), limit: Int64 = 2 * 1024 * 1024
        var spec = EditVideoRenderSpec(url: source, trimStart: 0, trimEnd: 20, isMuted: true, quality: .high)
        XCTAssertGreaterThan(try bytes(try exportedAsset(spec, "without the limit").url), Int(limit))
        spec.maximumBytes = limit
        let asset = try exportedAsset(spec, "within the limit")
        XCTAssertLessThanOrEqual(try bytes(asset.url), Int(limit))
        XCTAssertEqual(asset.duration.seconds, 20, accuracy: 0.05)
        XCTAssertTrue(asset.tracks(withMediaType: .audio).isEmpty)
        XCTAssertEqual(try XCTUnwrap(asset.tracks(withMediaType: .video).first).nominalFrameRate, 30, accuracy: 0.5)
    }

    func testAFilmThatNeverFitsIsGivenUpAfterThreeTriesAndLeavesNoFile() throws {
        var spec = EditVideoRenderSpec(url: fixtures.appendingPathComponent("h264.mp4"), trimStart: 0.5, trimEnd: 2.5, isMuted: true)
        spec.maximumBytes = 100
        let url = temporaryFolder().appendingPathComponent("movie.mp4"), done = expectation(description: "given up")
        let tries = Atomic<(count: Int, last: Float)>(value: (0, 1))
        let export = EditVideoExport.export(spec, to: url, progress: { value in
            _ = tries.modify { ($0.count + (value < $0.last ? 1 : 0), value) }
        }).start(next: { saved in
            XCTAssertFalse(saved)
            done.fulfill()
        })
        wait(for: [done], timeout: 60)
        export.dispose()
        XCTAssertEqual(tries.with { $0.count }, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAFileThatGrowsCannotBeKeptWithinALimit() throws {
        var spec = EditVideoRenderSpec(url: fixtures.appendingPathComponent("h264.mp4"), trimStart: 0.5, trimEnd: 2.5, isMuted: true)
        spec.maximumBytes = 2 * 1024 * 1024
        let url = temporaryFolder().appendingPathComponent("movie.mp4"), done = expectation(description: "refused")
        let export = EditVideoExport.export(spec, to: url, growth: { _, _, _ in XCTFail("a refused export wrote a file") }).start(next: { saved in
            XCTAssertFalse(saved)
            done.fulfill()
        })
        wait(for: [done], timeout: 10)
        export.dispose()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testATrimKeepsItsMilliseconds() throws {
        let spec = EditVideoRenderSpec(url: try writeNoise(seconds: 2, side: 64), trimStart: 0.069, trimEnd: 0.955, isMuted: true)
        let player = try XCTUnwrap(Platform.current.makeMediaPlayer())
        player.load(.composition(try XCTUnwrap(EditVideoExport.trimmedComposition(spec))))
        let asset = try XCTUnwrap((player.underlyingPlayer as? AVPlayer)?.currentItem?.asset)
        XCTAssertEqual(asset.duration.seconds, 0.886, accuracy: 0.0001)
    }

    func testMovingTheStartRebuildsTheEnhancePreview() throws {
        let movie = temporaryFolder().appendingPathComponent("movie.mov")
        try writePicture(to: movie)
        let edited = EditedVideoData(originalUrl: movie, trimStart: 0, trimEnd: 2, tools: [.enhance: 50])
        let session = EditVideoEditorSession(context: nil, url: movie, edited: edited, info: Platform.current.mediaEditing?.inspect(url: movie), onCancelled: nil, completion: { _, _ in })
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            session.detach()
            window.close()
        }
        let surface = session.makeSurface()
        surface.onWindowChange?(window)
        session.timeline.setWidth(400)
        let item = try XCTUnwrap((surface.playerLayer as? AVPlayerLayer)?.player?.currentItem)
        let first = try XCTUnwrap(item.videoComposition)

        session.timeline.press(x: 394)
        session.timeline.move(dx: -50)
        session.timeline.release(x: 344)
        XCTAssertLessThan(session.data.trimEnd, 2)
        XCTAssertTrue(item.videoComposition === first)

        session.timeline.press(x: 6)
        session.timeline.move(dx: 50)
        session.timeline.release(x: 56)
        XCTAssertGreaterThan(session.data.trimStart, 0)
        XCTAssertNotNil(item.videoComposition)
        XCTAssertFalse(item.videoComposition === first)
    }

    func testTrimAfterTheAudioEndsKeepsTheVideo() throws {
        let folder = temporaryFolder()
        let picture = folder.appendingPathComponent("picture.mov"), sound = folder.appendingPathComponent("sound.caf"), movie = folder.appendingPathComponent("movie.mov")
        try writePicture(to: picture)

        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000))
        buffer.frameLength = buffer.frameCapacity
        try AVAudioFile(forWriting: sound, settings: format.settings).write(from: buffer)

        let source = AVMutableComposition()
        for file in [picture, sound] {
            let asset = AVURLAsset(url: file)
            let track = try XCTUnwrap(asset.tracks.first)
            try source.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid)?.insertTimeRange(track.timeRange, of: track, at: .zero)
        }
        let export = try XCTUnwrap(AVAssetExportSession(asset: source, presetName: AVAssetExportPresetPassthrough))
        export.outputURL = movie
        export.outputFileType = .mov
        let merged = expectation(description: "merged")
        export.exportAsynchronously { merged.fulfill() }
        wait(for: [merged], timeout: 20)

        for (start, end, audio) in [(0.5, 1.5, 0.5), (1, 2, nil), (1.5, 2, nil)] as [(Double, Double, Double?)] {
            let composition = try XCTUnwrap(EditVideoExport.trimmedComposition(EditVideoRenderSpec(url: movie, trimStart: start, trimEnd: end, isMuted: false)))
            let player = try XCTUnwrap(Platform.current.makeMediaPlayer())
            player.load(.composition(composition))
            let result = try XCTUnwrap((player.underlyingPlayer as? AVPlayer)?.currentItem?.asset)
            XCTAssertEqual(try XCTUnwrap(result.tracks(withMediaType: .video).first).timeRange.duration.seconds, end - start, accuracy: 0.01)
            XCTAssertEqual(result.tracks(withMediaType: .audio).first?.timeRange.duration.seconds, audio)
        }
    }

    func testCompleteFileExportsKeepTrimAndMute() throws {
        for render in [false, true] {
            for muted in [false, true] {
                let spec = EditVideoRenderSpec(url: fixtures.appendingPathComponent("h264.mp4"), trimStart: 0.5, trimEnd: 2.5,
                                               isMuted: muted, tools: render ? [.contrast: 20] : [:])
                let asset = try exportedAsset(spec, "complete file")
                XCTAssertEqual(asset.duration.seconds, 2, accuracy: 0.1)
                XCTAssertEqual(asset.tracks(withMediaType: .audio).count, muted ? 0 : 1)
                let video = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
                XCTAssertEqual(video.naturalSize, CGSize(width: 128, height: 96))
                XCTAssertEqual(CMFormatDescriptionGetMediaSubType(video.formatDescriptions.first as! CMFormatDescription), kCMVideoCodecType_H264)
            }
        }
    }

    func testWidePixelsKeepTheShownSize() throws {
        let movie = temporaryFolder().appendingPathComponent("movie.mov")
        try writePicture(to: movie, pixelAspect: 2)
        let spec = EditVideoRenderSpec(url: movie, trimStart: 0, trimEnd: 2, isMuted: false, tools: [.contrast: 20])
        for growth in [nil, { _, _, _ in }] as [((String, Int64, Int64) -> Void)?] {
            let asset = try exportedAsset(spec, "exported", growth: growth)
            XCTAssertEqual(try XCTUnwrap(asset.tracks(withMediaType: .video).first).naturalSize, CGSize(width: 128, height: 64))
        }
    }

    func testStreamingReencodeWritesTheTrimmedRangeAsH264() throws {
        for (name, muted) in [("h264.mp4", false), ("hevc.mp4", false), ("h264.mp4", true)] {
            let spec = EditVideoRenderSpec(url: fixtures.appendingPathComponent(name), trimStart: 0.5, trimEnd: 2.5, isMuted: muted, tools: [.contrast: 20])
            let growth = Atomic<[(size: Int64, header: Int64)]>(value: [])
            let asset = try exportedAsset(spec, name) { _, size, header in
                _ = growth.modify { $0 + [(size, header)] }
            }
            let video = try XCTUnwrap(asset.tracks(withMediaType: .video).first, name)
            let times = try frameTimes(of: asset)
            XCTAssertEqual(CMFormatDescriptionGetMediaSubType(video.formatDescriptions.first as! CMFormatDescription), kCMVideoCodecType_H264, name)
            XCTAssertEqual(video.naturalSize, CGSize(width: 128, height: 96), name)
            XCTAssertEqual(times.count, 20, name)
            XCTAssertEqual(times.first ?? -1, 0.2, accuracy: 0.0001, name)
            XCTAssertEqual(times.last ?? -1, 2.1, accuracy: 0.0001, name)
            XCTAssertEqual(asset.duration.seconds, 2.0, accuracy: 0.1, name)
            XCTAssertEqual(asset.tracks(withMediaType: .audio).count, muted ? 0 : 1, name)
            let events = growth.with { $0 }
            let first = try XCTUnwrap(events.first)
            XCTAssertGreaterThan(first.header, 0, name)
            XCTAssertEqual(first.size, first.header, name)
            XCTAssertTrue(events.allSatisfy { $0.header == first.header && $0.size >= first.header }, name)
        }
    }

    func testAnExportCancelledWhileItStartsLeavesNoFile() throws {
        let spec = EditVideoRenderSpec(url: fixtures.appendingPathComponent("h264.mp4"), trimStart: 0.5, trimEnd: 2.5, isMuted: false, tools: [.contrast: 20])
        for round in 0 ..< 100 {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
            let export = EditVideoExport.export(spec, to: url, growth: { _, _, _ in }).start(next: { _ in })
            Thread.sleep(forTimeInterval: Double(round) * 0.0002)
            export.dispose()
            Thread.sleep(forTimeInterval: 0.02)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testAFilmThatEndsEarlyIsFinishedWithTheFramesItHas() throws {
        let image = try canvasBitmap(64, 64, opaque: true)
        var shown = 0
        let url = try XCTUnwrap(editImageCanvasWriteVideo(size: CGSize(width: 64, height: 64), frameCount: 60, isCancelled: { false }, prepare: { range in
            let frames = Array(range.prefix(max(0, 15 - shown)))
            shown += frames.count
            return frames
        }, render: { _ in image }))
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(AVURLAsset(url: url).duration.seconds, 0.5, accuracy: 0.001)
    }
}
