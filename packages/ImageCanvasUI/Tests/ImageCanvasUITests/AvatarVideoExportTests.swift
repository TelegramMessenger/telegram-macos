import AVFoundation
import FeatureNavigation
import LoomApp
import SwiftSignalKit
import PlatformServices
import LoomAppKit
import XCTest
@testable import ImageCanvasUI

final class AvatarVideoExportTests: XCTestCase {
    func testFractionalMillisecondTrimAgreesWithCoreMedia() throws {
        let duration = 97.0 * 1001 / 30000
        try assertNativeTrim(duration: duration, left: 0.0685 / duration, right: 0.9545 / duration, keyFrame: 0.1335 / duration)
    }

    func testFractionalDurationTrimAgreesWithCoreMedia() throws {
        let duration = 97.0 * 1001 / 30000
        try assertNativeTrim(duration: duration, left: 0.0685, right: 0.9545, keyFrame: 0.1335)
    }

    private func assertNativeTrim(duration: Double, left: Double, right: Double, keyFrame: Double) throws {
        let start = CMTime(seconds: left * duration, preferredTimescale: 1000)
        let end = CMTime(seconds: right * duration, preferredTimescale: 1000)
        let thumbnail = CMTime(seconds: min(max(start.seconds, keyFrame * duration), max(start.seconds, end.seconds - 0.05)), preferredTimescale: 1000)
        let range = try XCTUnwrap(EditedAvatarVideoRange(duration: duration, leftTrim: left, rightTrim: right, keyFrame: keyFrame))
        XCTAssertEqual(CMTime(value: range.startTicks, timescale: EditedAvatarVideoRange.timescale), start)
        XCTAssertEqual(CMTime(value: range.endTicks, timescale: EditedAvatarVideoRange.timescale), end)
        XCTAssertEqual(CMTime(value: range.thumbnailTicks, timescale: EditedAvatarVideoRange.timescale), thumbnail)
    }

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
        let prepared = try XCTUnwrap(Platform.current.makeVideoEditSession(url: movie))
        let composition = try XCTUnwrap(prepared.nativeAsset as? AVComposition)
        XCTAssertEqual(prepared.duration, 0.2, accuracy: 0.001)
        XCTAssertTrue(composition.tracks(withMediaType: .audio).isEmpty)
    }

    func testPlatformTrimmedExportHasAValidVideoTrack() throws {
        let url = try writeVideo()
        let destination = url.appendingPathExtension("trimmed.mp4")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: destination)
        }
        var spec = EditVideoRenderSpec(url: url, trimStart: 0, trimEnd: 0.2, isMuted: true)
        spec.maximumBytes = avatarVideoMaximumBytes
        let completed = expectation(description: "trimmed MP4")
        let export = EditVideoExport.export(spec, to: destination).start(next: { success in
            XCTAssertTrue(success)
            completed.fulfill()
        })
        wait(for: [completed], timeout: 20)
        export.dispose()
        let output = AVURLAsset(url: destination)
        XCTAssertFalse(output.tracks(withMediaType: .video).isEmpty)
        XCTAssertTrue(output.tracks(withMediaType: .audio).isEmpty)
        XCTAssertEqual(output.duration.seconds, 0.2, accuracy: 0.034)
    }

    func testTheAvatarFilmIsSilentAndCutToItsMilliseconds() throws {
        let fixture = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../../tools/tests/video-playback/fixtures/h264.mp4").standardizedFileURL
        XCTAssertFalse(AVURLAsset(url: fixture).tracks(withMediaType: .audio).isEmpty)
        let video = try XCTUnwrap(EditedAvatarVideo(path: fixture.path))
        let size = video.renderSize, side = min(size.width, size.height)
        let crop = try XCTUnwrap(VideoAvatarCrop(record(["x": 0, "y": 0, "side": side]), size: record(["width": size.width, "height": size.height])))
        let states = try XCTUnwrap(video.export(crop: crop, trim: VideoAvatarTrim(start: 0.1, end: 0.9), frame: nil))
        let completed = expectation(description: "avatar MP4")
        var written: String?
        let export = states.start(next: { state in
            if case let .complete(_, path, _) = state { written = path }
        }, completed: { completed.fulfill() })
        wait(for: [completed], timeout: 60)
        export.dispose()
        let url = URL(fileURLWithPath: try XCTUnwrap(written))
        defer { try? FileManager.default.removeItem(at: url) }
        let output = AVURLAsset(url: url)
        XCTAssertTrue(output.tracks(withMediaType: .audio).isEmpty)
        XCTAssertEqual(output.duration.seconds, 2.4, accuracy: 0.034)
        XCTAssertLessThanOrEqual(try XCTUnwrap(url.resourceValues(forKeys: [.fileSizeKey]).fileSize), Int(avatarVideoMaximumBytes))
    }

    func testAnEditedAvatarFilmIsCappedAndNeverEnlarged() {
        var spec = EditVideoRenderSpec(url: URL(fileURLWithPath: "/film.mp4"), trimStart: 0, trimEnd: 1, isMuted: true, quality: .medium)
        spec.maximumSide = editedAvatarMaximumSide
        for (side, written) in [(1080, 480), (640, 480), (480, 480), (320, 320), (200, 192)] as [(CGFloat, CGFloat)] {
            spec.crop = CGRect(x: 0, y: 0, width: side / 1920, height: side / 1080)
            XCTAssertEqual(EditVideoRenderer.outputSize(display: CGSize(width: 1920, height: 1080), spec: spec), CGSize(width: written, height: written), "\(side)")
        }
    }

    private func record(_ fields: [String: CGFloat]) -> Value { .record(fields.mapValues { .double(Double($0)) }) }

    func testCancelledWriterDoesNotRequestFrames() {
        let url = editImageCanvasWriteVideo(size: CGSize(width: 640, height: 640), frameCount: 6, isCancelled: { true }, prepare: { range -> [Int] in
            XCTFail("Cancelled writer requested a frame")
            return Array(range)
        }, render: { _ in nil })
        XCTAssertNil(url)
    }

    func testWriterCompletesOnceWithSequenceDuration() throws {
        let url = try writeVideo()
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(AVURLAsset(url: url).duration.seconds, 0.2, accuracy: 0.001)
    }

    func testEditedAvatarVideoGeometryMatchesCoreGraphicsWhenRotatedAndClipped() throws {
        let natural = CGSize(width: 1920, height: 1080)
        let cases: [(CGAffineTransform, CGRect, CGSize)] = [
            (CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0), CGRect(x: 210, y: 310, width: 160, height: 160), CGSize(width: 300, height: 400)),
            (CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 1920), CGRect(x: -35, y: -25, width: 180, height: 180), CGSize(width: 300, height: 400)),
            (CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 1920, ty: 1080), CGRect(x: -20, y: 120, width: 450, height: 220), CGSize(width: 400, height: 225)),
        ]
        for (cgTransform, selection, viewSize) in cases {
            let expectedBounds = CGRect(origin: .zero, size: natural).applying(cgTransform)
            let expectedBaseTransform = cgTransform.concatenating(CGAffineTransform(translationX: -expectedBounds.minX, y: -expectedBounds.minY))
            let base = try XCTUnwrap(EditedAvatarVideoGeometry(naturalSize: natural, transform: AffineTransform(m11: cgTransform.a, m12: cgTransform.b, m21: cgTransform.c, m22: cgTransform.d, tX: cgTransform.tx, tY: cgTransform.ty)))
            XCTAssertEqual(base.size.width, expectedBounds.size.width, accuracy: 1e-9)
            XCTAssertEqual(base.size.height, expectedBounds.size.height, accuracy: 1e-9)
            assertTransformEqual(base.transform, expectedBaseTransform)

            let scaleX = expectedBounds.size.width / viewSize.width
            let scaleY = expectedBounds.size.height / viewSize.height
            let rect = CGRect(x: selection.minX * scaleX, y: selection.minY * scaleY, width: selection.width * scaleX, height: selection.height * scaleY)
            let bounded = rect.intersection(CGRect(origin: .zero, size: expectedBounds.size))
            let side = min(bounded.width, bounded.height)
            let outputSide = max(16, floor(side / 16) * 16)
            let scale = outputSide / side
            let expectedCroppedTransform = expectedBaseTransform
                .concatenating(CGAffineTransform(translationX: -bounded.minX, y: -bounded.minY))
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            let cropped = try XCTUnwrap(base.cropped(selection: selection, viewSize: viewSize))
            XCTAssertEqual(cropped.size.width, outputSide, accuracy: 1e-9)
            XCTAssertEqual(cropped.size.height, outputSide, accuracy: 1e-9)
            assertTransformEqual(cropped.transform, expectedCroppedTransform)
        }
        let rotated = try XCTUnwrap(EditedAvatarVideoGeometry(naturalSize: natural, transform: AffineTransform(rotationByRadians: .pi / 2)))
        XCTAssertNil(rotated.cropped(selection: CGRect(x: 320, y: 10, width: 80, height: 80), viewSize: CGSize(width: 300, height: 400)))
    }

    private func assertTransformEqual(_ lhs: AffineTransform, _ rhs: CGAffineTransform) {
        XCTAssertEqual(lhs.m11, rhs.a, accuracy: 1e-9)
        XCTAssertEqual(lhs.m12, rhs.b, accuracy: 1e-9)
        XCTAssertEqual(lhs.m21, rhs.c, accuracy: 1e-9)
        XCTAssertEqual(lhs.m22, rhs.d, accuracy: 1e-9)
        XCTAssertEqual(lhs.tX, rhs.tx, accuracy: 1e-9)
        XCTAssertEqual(lhs.tY, rhs.ty, accuracy: 1e-9)
    }

    private func writeVideo() throws -> URL {
        var sequence = try XCTUnwrap(AvatarVideoFrameSequence(startFrame: 3, endFrame: 15, fps: 60))
        var drawing = LoomPictureDrawing(size: CGSize(width: 640, height: 640), space: canvasSRGB, isOpaque: true)
        drawing.fill(drawing.bounds, .black)
        let picture = try XCTUnwrap(drawing.image())
        return try XCTUnwrap(editImageCanvasWriteVideo(size: CGSize(width: 640, height: 640), frameCount: 6, fps: 30, isCancelled: { false }, prepare: { range in
            range.compactMap { _ in sequence.next() }
        }, render: { _ in picture }))
    }
}
