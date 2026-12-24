import AVFoundation
import PlatformServices
import LoomAppKit
import XCTest
@testable import AvatarEditorUI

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
        let platform = Platform.current
        let session = try XCTUnwrap(platform.makeVideoEditSession(url: url))
        let composition = try XCTUnwrap(session.composition(size: session.naturalSize, transform: session.transform))
        let request = try XCTUnwrap(PlatformVideoFileExportRequest(asset: session.nativeAsset, composition: composition, output: destination, start: 0, end: session.duration, maximumBytes: 2 * 1024 * 1024))
        let exporter = try XCTUnwrap(platform.makeVideoFileExport(request))
        let completed = expectation(description: "trimmed MP4")
        exporter.start { success in
            XCTAssertTrue(success)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 20)
        let output = AVURLAsset(url: destination)
        XCTAssertFalse(output.tracks(withMediaType: .video).isEmpty)
        XCTAssertTrue(output.tracks(withMediaType: .audio).isEmpty)
        XCTAssertEqual(output.duration.seconds, 0.2, accuracy: 0.034)
    }

    func testCancelledWriterDoesNotRequestFrames() throws {
        let export = try AvatarVideoExport(codec: AVVideoCodecType.h264.rawValue)
        let completed = expectation(description: "cancelled")
        completed.assertForOverFulfill = true
        export.start(queue: DispatchQueue(label: "avatar-cancel-test"), isCancelled: { true }, next: {
            XCTFail("Cancelled writer requested a frame")
            return .failed
        }, completed: { path in
            XCTAssertNil(path)
            completed.fulfill()
        })
        wait(for: [completed], timeout: 5)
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
        let export = try AvatarVideoExport(codec: AVVideoCodecType.h264.rawValue)
        let completed = expectation(description: "completed")
        completed.assertForOverFulfill = true
        var path: String?
        export.start(queue: DispatchQueue(label: "avatar-export-test"), isCancelled: { false }, next: {
            guard let sample = sequence.next() else { return .finished(sequence.duration) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 640, 640, kCVPixelFormatType_32BGRA, nil, &buffer)
            return buffer.flatMap { PlatformImage(videoFrame: $0) }.map { .frame($0, sample.time) } ?? .failed
        }, completed: {
            path = $0
            completed.fulfill()
        })
        wait(for: [completed], timeout: 20)
        export.cancel()
        return URL(fileURLWithPath: try XCTUnwrap(path))
    }
}
