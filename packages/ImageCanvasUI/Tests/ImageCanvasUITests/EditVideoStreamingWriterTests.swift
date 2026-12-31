import AVFoundation
import LoomAppKit
import PlatformTestSupport
import SwiftSignalKit
import TelegramMedia
import XCTest
@testable import ImageCanvasUI

final class EditVideoStreamingWriterTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures").standardizedFileURL

    private func exportedAsset(_ export: Signal<PlatformMovieFile?, NoError>, _ name: String) throws -> AVURLAsset {
        let done = expectation(description: name)
        var output: URL?
        let disposable = export.start(next: { output = $0?.url; done.fulfill() })
        wait(for: [done], timeout: 60)
        disposable.dispose()
        let url = try XCTUnwrap(output, name)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return AVURLAsset(url: url)
    }

    private func stillMovie(pixelAspect: Int = 1) throws -> URL {
        let url = temporaryFolder().appendingPathComponent("picture.mov")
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
        return url
    }

    func testMovingTheStartRebuildsTheEnhancePreview() throws {
        let movie = try stillMovie()
        let edited = EditedVideoData(originalUrl: movie, trimStart: 0, trimEnd: 2, tools: [.enhance: 50])
        let session = EditVideoEditorSession(context: nil, url: movie, edited: edited, info: Platform.current.mediaEditing?.inspect(url: movie, forTrimming: true), onCancelled: nil, completion: { _, _ in })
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
        let picture = try stillMovie(), sound = folder.appendingPathComponent("sound.caf"), movie = folder.appendingPathComponent("movie.mov")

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

        let media = try XCTUnwrap(Platform.current.mediaEditing)
        let info = try XCTUnwrap(media.inspect(url: movie, forTrimming: true))
        for (start, end, audio) in [(0.5, 1.5, 0.5), (1, 2, nil), (1.5, 2, nil)] as [(Double, Double, Double?)] {
            let composition = try XCTUnwrap(media.trimmedVideo(url: movie, start: start, end: end, includeAudio: true, isCancelled: { false }))
            XCTAssertEqual(info.hasAudio(from: start, to: end), audio != nil)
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
                let asset = try exportedAsset(EditVideoExport.export(spec, render: render), "complete file")
                XCTAssertEqual(asset.duration.seconds, 2, accuracy: 0.1)
                XCTAssertEqual(asset.tracks(withMediaType: .audio).count, muted ? 0 : 1)
                let video = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
                XCTAssertEqual(video.naturalSize, CGSize(width: 128, height: 96))
                XCTAssertEqual(CMFormatDescriptionGetMediaSubType(video.formatDescriptions.first as! CMFormatDescription), kCMVideoCodecType_H264)
            }
        }
    }

    func testWidePixelsKeepTheShownSize() throws {
        let movie = try stillMovie(pixelAspect: 2)
        let spec = EditVideoRenderSpec(url: movie, trimStart: 0, trimEnd: 2, isMuted: false, tools: [.contrast: 20])
        for export in [EditVideoExport.export(spec, render: true), EditVideoExport.export(spec, render: true, growth: { _, _, _ in })] {
            let asset = try exportedAsset(export, "exported")
            XCTAssertEqual(try XCTUnwrap(asset.tracks(withMediaType: .video).first).naturalSize, CGSize(width: 128, height: 64))
        }
    }

    func testAnExportLeavesAnOccupiedDestinationAlone() throws {
        let movie = try stillMovie()
        let output = movie.deletingPathExtension().appendingPathExtension("mp4"), other = Data([1, 2, 3])
        let spec = EditVideoRenderSpec(url: movie, trimStart: 0, trimEnd: 2, isMuted: true, tools: [.contrast: 20])
        for occupied in [false, true] {
            if occupied { try other.write(to: output) }
            let done = expectation(description: "refused")
            var temporary: String?
            let export = EditVideoExport.exportProgressively(spec, to: output).start(next: { event in
                switch event {
                case let .progress(path, _, _):
                    if temporary == nil, !occupied { XCTAssertNotNil(try? other.write(to: output, options: .withoutOverwriting)) }
                    temporary = path
                case let .completed(saved): XCTAssertFalse(saved); done.fulfill()
                }
            })
            wait(for: [done], timeout: 20)
            export.dispose()
            if !occupied { XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(temporary))) }
            XCTAssertEqual(try Data(contentsOf: output), other)
        }
        try FileManager.default.removeItem(at: output)
        let failed = expectation(description: "refused delivery")
        var replaced: URL?
        let operation = EditVideoExport.exportProgressively(spec, to: output, deliver: { file in
            replaced = file.url
            XCTAssertNotNil(try? other.write(to: file.url, options: .atomic))
            return false
        }).start(next: { if case let .completed(ok) = $0 { XCTAssertFalse(ok); failed.fulfill() } })
        wait(for: [failed], timeout: 20)
        operation.dispose()
        let replacement = try XCTUnwrap(replaced)
        defer { try? FileManager.default.removeItem(at: replacement) }
        XCTAssertEqual(try Data(contentsOf: replacement), other)
    }

    func testStreamingReencodeWritesTheTrimmedRangeAsH264() throws {
        for (name, muted) in [("h264.mp4", false), ("hevc.mp4", false), ("h264.mp4", true)] {
            let spec = EditVideoRenderSpec(url: fixtures.appendingPathComponent(name), trimStart: 0.5, trimEnd: 2.5, isMuted: muted, tools: [.contrast: 20])
            let growth = Atomic<[(size: Int64, header: Int64)]>(value: [])
            let export = EditVideoExport.export(spec, render: true, growth: { _, size, header in
                _ = growth.modify { $0 + [(size, header)] }
            })
            let asset = try exportedAsset(export, name)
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
