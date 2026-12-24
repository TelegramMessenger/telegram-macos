import AVFoundation
import LoomAppKit
import SwiftSignalKit
import TelegramMedia
import XCTest
@testable import ImageCanvasUI

final class EditVideoStreamingWriterTests: XCTestCase {
    private func writePicture(to url: URL, pixelAspect: Int = 1) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
            AVVideoPixelAspectRatioKey: [AVVideoPixelAspectRatioHorizontalSpacingKey: pixelAspect, AVVideoPixelAspectRatioVerticalSpacingKey: 1]
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixels)
        XCTAssertTrue(adaptor.append(try XCTUnwrap(pixels), withPresentationTime: .zero))
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
        let written = expectation(description: "written")
        writer.finishWriting { written.fulfill() }
        wait(for: [written], timeout: 20)
    }

    func testMovingTheStartRebuildsTheEnhancePreview() throws {
        let movie = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        try writePicture(to: movie)
        defer { try? FileManager.default.removeItem(at: movie) }
        let edited = EditedVideoData(originalUrl: movie, trimStart: 0, trimEnd: 2, tools: [.enhance: 50])
        let session = EditVideoEditorSession(context: nil, url: movie, edited: edited, onCancelled: nil, completion: { _, _ in })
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
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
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
        let fixtures = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures").standardizedFileURL
        for render in [false, true] {
            for muted in [false, true] {
                let spec = EditVideoRenderSpec(url: fixtures.appendingPathComponent("h264.mp4"), trimStart: 0.5, trimEnd: 2.5,
                                               isMuted: muted, tools: render ? [.contrast: 20] : [:])
                let done = expectation(description: "complete file")
                var output: URL?
                let export = render ? EditVideoExport.reencode(spec) : EditVideoExport.passthrough(spec)
                let disposable = export.start(next: { output = $0; done.fulfill() })
                wait(for: [done], timeout: 60)
                disposable.dispose()
                let url = try XCTUnwrap(output)
                defer { try? FileManager.default.removeItem(at: url) }
                let asset = AVURLAsset(url: url)
                XCTAssertEqual(asset.duration.seconds, 2, accuracy: 0.1)
                XCTAssertEqual(asset.tracks(withMediaType: .audio).count, muted ? 0 : 1)
                let video = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
                XCTAssertEqual(video.naturalSize, CGSize(width: 128, height: 96))
                XCTAssertEqual(CMFormatDescriptionGetMediaSubType(video.formatDescriptions.first as! CMFormatDescription), kCMVideoCodecType_H264)
            }
        }
    }

    func testWidePixelsKeepTheShownSize() throws {
        let movie = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        try writePicture(to: movie, pixelAspect: 2)
        defer { try? FileManager.default.removeItem(at: movie) }
        let spec = EditVideoRenderSpec(url: movie, trimStart: 0, trimEnd: 2, isMuted: false, tools: [.contrast: 20])
        for export in [EditVideoExport.reencode(spec), EditVideoExport.streamingReencode(spec, fileGrowth: { _, _, _ in })] {
            let done = expectation(description: "exported")
            var output: URL?
            let disposable = export.start(next: { output = $0; done.fulfill() })
            wait(for: [done], timeout: 60)
            disposable.dispose()
            let url = try XCTUnwrap(output)
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertEqual(try XCTUnwrap(AVURLAsset(url: url).tracks(withMediaType: .video).first).naturalSize, CGSize(width: 128, height: 64))
        }
    }

    func testStreamingReencodeWritesTheTrimmedRangeAsH264() throws {
        let fixtures = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures").standardizedFileURL
        for (name, muted) in [("h264.mp4", false), ("hevc.mp4", false), ("h264.mp4", true)] {
            let spec = EditVideoRenderSpec(url: fixtures.appendingPathComponent(name), trimStart: 0.5, trimEnd: 2.5, isMuted: muted, tools: [.contrast: 20])
            let growth = Atomic<[(size: Int64, header: Int64)]>(value: [])
            var output: URL?
            let done = expectation(description: name)
            let disposable = EditVideoExport.streamingReencode(spec, fileGrowth: { _, size, header in
                _ = growth.modify { $0 + [(size, header)] }
            }).start(next: {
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
            let events = growth.with { $0 }
            let first = try XCTUnwrap(events.first)
            XCTAssertGreaterThan(first.header, 0, name)
            XCTAssertEqual(first.size, first.header, name)
            XCTAssertTrue(events.allSatisfy { $0.header == first.header && $0.size >= first.header }, name)
        }
    }
}
