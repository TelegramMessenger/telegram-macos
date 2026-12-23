import Foundation
import LoomAppKit
import PlatformServices
import XCTest
@testable import ImageCanvasUI

final class EditVideoMediaTests: XCTestCase {
    private func makeTestImage(top: PlatformColor, bottom: PlatformColor, size: CGSize) throws -> PlatformImage {
        let gradient = Platform.current.pictures.linearGradient((top, bottom), from: CGPoint(x: 0, y: size.height), to: CGPoint(x: size.width, y: 0))
        return try XCTUnwrap(Platform.current.pictures.renderer(managesColor: true).image(gradient, in: CGRect(origin: .zero, size: size)))
    }

    func testH264EncoderRejectsInvalidDimensionsAndCreatesForValidConfiguration() {
        let invalid = PlatformH264EncoderConfiguration(width: 0, height: 128, expectedFrameRate: 30, maxKeyFrameInterval: 30)
        XCTAssertNil(Platform.current.makeH264Encoder(invalid))

        let valid = PlatformH264EncoderConfiguration(width: 128, height: 96, expectedFrameRate: 30, maxKeyFrameInterval: 30, averageBitRate: 400_000)
        let encoder = Platform.current.makeH264Encoder(valid)
        XCTAssertNotNil(encoder)
        encoder?.completeFrames()
        encoder?.invalidate()
    }

    func testVideoMediaWritePreviewAndFrameReaderRoundTripIncludingExtensionlessPath() throws {
        let videoMedia = try XCTUnwrap(Platform.current.videoMedia)
        let size = CGSize(width: 128, height: 128)
        let image = try makeTestImage(
            top: PlatformColor(red: 0.2, green: 0.6, blue: 0.95, alpha: 1),
            bottom: PlatformColor(red: 0.1, green: 0.2, blue: 0.4, alpha: 1),
            size: size
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("canvas-video-test-\(UUID().uuidString).mp4")
        let extensionless = FileManager.default.temporaryDirectory.appendingPathComponent("canvas-video-noext-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: extensionless)
        }

        let writer = try XCTUnwrap(videoMedia.makeFrameWriter(url: url, size: size, fps: 30))
        for frame in 0 ..< 6 {
            XCTAssertTrue(writer.append(image, atFrame: frame))
        }
        XCTAssertTrue(writer.finish(frameCount: 6))

        try FileManager.default.copyItem(at: url, to: extensionless)

        for path in [url.path, extensionless.path] {
            let preview = try XCTUnwrap(videoMedia.previewImage(path: path, pathExtension: "mp4", maximumSize: size))
            XCTAssertEqual(preview.width, 128)
            XCTAssertEqual(preview.height, 128)

            let reader = try XCTUnwrap(videoMedia.makeFrameReader(path: path, pathExtension: "mp4", targetFps: 30))
            XCTAssertGreaterThan(reader.frameCount, 0)
            let frame0 = try XCTUnwrap(reader.image(at: 0))
            XCTAssertEqual(frame0.width, 128)
            XCTAssertEqual(frame0.height, 128)
        }
    }

    func testStickerAnimationWriteAndCancellation() throws {
        let size = CGSize(width: 128, height: 128)
        let platformImage = try makeTestImage(
            top: PlatformColor(red: 0.95, green: 0.95, blue: 1, alpha: 1),
            bottom: PlatformColor(red: 0.3, green: 0.5, blue: 0.9, alpha: 1),
            size: size
        )
        let cgImage = try XCTUnwrap(Platform.current.nativeImage(platformImage, as: LoomPixelImage.self))

        let cancelled = editImageCanvasWriteVideo(size: size, frameCount: 4, isCancelled: { true }, prepare: { Array($0) }, render: { _ in cgImage })
        XCTAssertNil(cancelled)

        let url = try XCTUnwrap(editImageCanvasWriteVideo(size: size, frameCount: 6, isCancelled: { false }, prepare: { Array($0) }, render: { _ in cgImage }))
        defer { try? FileManager.default.removeItem(at: url) }

        let preview = try XCTUnwrap(editImageCanvasVideoPreview(path: url.path))
        XCTAssertEqual(preview.width, 128)
        XCTAssertEqual(preview.height, 128)

        let animation = EditImageCanvasStickerAnimation(kind: .video, path: url.path)
        let source = try XCTUnwrap(EditImageCanvasStickerFrameSource(animation: animation, size: size))
        XCTAssertGreaterThan(source.frameCount, 0)
        XCTAssertNotNil(source.image(at: 0))
    }
}
