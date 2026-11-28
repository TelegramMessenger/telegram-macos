import XCTest
import CoreImage
import AVFoundation
import CoreVideo
import MediaDecodeXPC
@testable import MediaDecodeServer

final class MediaDecodeThumbnailTests: XCTestCase {
    func testStandardVideoProfilesRoundTripWithoutColorConversion() throws {
        let attachments: [CFString: CFString] = [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2]
        let color = try XCTUnwrap(CVImageBufferCreateColorSpaceFromAttachments(attachments as CFDictionary)?.takeRetainedValue())
        let identifier = try XCTUnwrap(MediaDecodeImages.thumbnailColorSpaceID(color))
        XCTAssertEqual(MediaDecodeImages.thumbnailColorSpace(identifier), color)
        XCTAssertEqual(MediaDecodeThumbnail.outputColorSpace(color), color)
    }

    func testUnnamedRGBDoesNotMasqueradeAsTheDeviceProfile() throws {
        let white: [CGFloat] = [0.95047, 1, 1.08883]
        let black: [CGFloat] = [0, 0, 0]
        let gamma: [CGFloat] = [2.2, 2.2, 2.2]
        let matrix: [CGFloat] = [0.4124, 0.2126, 0.0193, 0.3576, 0.7152, 0.1192, 0.1805, 0.0722, 0.9505]
        let space = try XCTUnwrap(CGColorSpace(calibratedRGBWhitePoint: white, blackPoint: black, gamma: gamma, matrix: matrix))
        XCTAssertNotEqual(MediaDecodeImages.thumbnailColorSpaceID(space), 0)
    }

    func testUnnamedVideoColorProfileIsConvertedToAWhitelistedOutputSpace() throws {
        let white: [CGFloat] = [0.95047, 1, 1.08883]
        let black: [CGFloat] = [0, 0, 0]
        let gamma: [CGFloat] = [2.2, 2.2, 2.2]
        let matrix: [CGFloat] = [0.4124, 0.2126, 0.0193, 0.3576, 0.7152, 0.1192, 0.1805, 0.0722, 0.9505]
        let source = try XCTUnwrap(CGColorSpace(calibratedRGBWhitePoint: white, blackPoint: black, gamma: gamma, matrix: matrix))
        XCTAssertNotNil(MediaDecodeImages.thumbnailColorSpaceID(MediaDecodeThumbnail.outputColorSpace(source)))
    }

    func testAVFoundationProfileCanCrossTheThumbnailBoundary() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.itur_709))
        let profile = try XCTUnwrap(space.copyICCData())
        let decoded = try XCTUnwrap(CGColorSpace(iccData: profile))
        XCTAssertNotNil(MediaDecodeImages.thumbnailColorSpaceID(decoded))
    }

    func testThumbnailColorSpaceTagsAreBounded() throws {
        for name in [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.itur_709, CGColorSpace.itur_2020] {
            let space = try XCTUnwrap(CGColorSpace(name: name))
            let identifier = try XCTUnwrap(MediaDecodeImages.thumbnailColorSpaceID(space))
            XCTAssertEqual(MediaDecodeImages.thumbnailColorSpace(identifier)?.name, name)
        }
        for identifier in [Int64.min, -1, 10, Int64.max] { XCTAssertNil(MediaDecodeImages.thumbnailColorSpace(identifier)) }
    }

    func testThumbnailPixelImagePreservesItsValidatedColorSpace() throws {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        let pixel = try XCTUnwrap(buffer)
        let color = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        CVBufferSetAttachment(pixel, kCVImageBufferCGColorSpaceKey, color, .shouldPropagate)
        let image = try XCTUnwrap(MediaDecodeImages.thumbnailImage(pixel))
        XCTAssertEqual(image.colorSpace?.name, color.name)
    }

    func testThumbnailImageRetainsSharedPixelsUntilItsLastConsumer() throws {
        let released = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
        released.initialize(to: false)
        defer { released.deinitialize(count: 1); released.deallocate() }
        let bytes = UnsafeMutableRawPointer.allocate(byteCount: 32, alignment: 16)
        bytes.initializeMemory(as: UInt8.self, repeating: 255, count: 32)
        var pixel: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreateWithBytes(nil, 2, 2, kCVPixelFormatType_32BGRA, bytes, 16, { context, bytes in
            context!.assumingMemoryBound(to: Bool.self).pointee = true
            UnsafeMutableRawPointer(mutating: bytes!).deallocate()
        }, released, nil, &pixel), kCVReturnSuccess)
        var image: CGImage? = try XCTUnwrap(MediaDecodeImages.thumbnailImage(try XCTUnwrap(pixel)))
        pixel = nil
        XCTAssertFalse(released.pointee, "Thumbnail materialization copied and released shared pixels")
        XCTAssertEqual(image?.width, 2)
        XCTAssertEqual(image?.height, 2)
        image = nil
        XCTAssertTrue(released.pointee)
    }

    func testDescriptorURLAvoidsCloningAndKeepsTheOpenFileAlive() throws {
        let original = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try Data([1, 2, 3, 4]).write(to: original)
        defer { try? FileManager.default.removeItem(at: original) }
        var input: MediaDecodeThumbnailInput? = try XCTUnwrap(MediaDecodeThumbnailInput(file: FileHandle(forReadingFrom: original), descriptorURL: true))
        let asset = try XCTUnwrap(input).asset(fileExtension: "mp4")
        XCTAssertTrue(asset.url.isFileURL)
        XCTAssertEqual(asset.url.pathExtension, "mp4")
        let destination = try FileManager.default.destinationOfSymbolicLink(atPath: asset.url.path)
        XCTAssertTrue(destination.hasPrefix("/dev/fd/"))
        try FileManager.default.removeItem(at: original)
        XCTAssertEqual(try Data(contentsOf: asset.url), Data([1, 2, 3, 4]))
        input = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: asset.url.path))
    }

    func testDescriptorURLKeepsBetaTrackGeometryWithoutResourceLoaderDelay() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["h264", "hevc", "h264-rotated"] {
            let url = root.appendingPathComponent("tools/tests/video-playback/fixtures/\(name).mp4")
            let input = try XCTUnwrap(MediaDecodeThumbnailInput(file: FileHandle(forReadingFrom: url), descriptorURL: true))
            let asset = input.asset(fileExtension: "mp4")
            let baseline = AVURLAsset(url: url)
            withExtendedLifetime(input) {
                XCTAssertEqual(asset.duration, baseline.duration)
                XCTAssertEqual(asset.tracks(withMediaType: .video).first?.naturalSize, baseline.tracks(withMediaType: .video).first?.naturalSize)
                XCTAssertEqual(asset.tracks(withMediaType: .video).first?.preferredTransform, baseline.tracks(withMediaType: .video).first?.preferredTransform)
            }
        }
    }

    func testDescriptorSnapshotIsOwnedAndRemovedAfterThumbnailInputRelease() throws {
        let original = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try Data([1, 2, 3, 4]).write(to: original)
        defer { try? FileManager.default.removeItem(at: original) }
        var input: MediaDecodeThumbnailInput? = try XCTUnwrap(MediaDecodeThumbnailInput(file: FileHandle(forReadingFrom: original)))
        let asset = try XCTUnwrap(input).asset(fileExtension: "mp4")
        guard asset.url.isFileURL else { throw XCTSkip("Filesystem cannot clone descriptors") }
        XCTAssertNotEqual(asset.url, original)
        XCTAssertEqual(asset.url.pathExtension, "mp4")
        try FileManager.default.removeItem(at: original)
        XCTAssertEqual(try Data(contentsOf: asset.url), Data([1, 2, 3, 4]))
        input = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: asset.url.path))
    }

    func testThumbnailDescriptorLoaderKeepsTrackGeometryAndDuration() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["h264", "hevc", "h264-rotated"] {
            let url = root.appendingPathComponent("tools/tests/video-playback/fixtures/\(name).mp4")
            let input = try XCTUnwrap(MediaDecodeThumbnailInput(file: try FileHandle(forReadingFrom: url), snapshot: false))
            let asset = input.asset(fileExtension: "mp4")
            XCTAssertFalse(asset.url.isFileURL)
            try withExtendedLifetime(input) {
                let baseline = AVURLAsset(url: url)
                XCTAssertEqual(asset.duration, baseline.duration)
                let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
                let reference = try XCTUnwrap(baseline.tracks(withMediaType: .video).first)
                XCTAssertEqual(track.naturalSize, reference.naturalSize)
                XCTAssertEqual(track.preferredTransform, reference.preferredTransform)
            }
        }
    }

    func testThumbnailImagePixelsMatchThePreviousMaterializationWithPaddingAndAlpha() throws {
        var pixel: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 17, 13, kCVPixelFormatType_32BGRA, nil, &pixel), kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixel)
        CVPixelBufferLockBaseAddress(buffer, [])
        let count = CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer)
        let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        for index in 0 ..< count { bytes[index] = index % 4 == 3 ? 192 : UInt8(index % 191) }
        let color = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, color, .shouldPropagate)
        let context = try XCTUnwrap(CGContext(data: bytes, width: 17, height: 13, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: color, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue))
        let baseline = try XCTUnwrap(context.makeImage())
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let actual = try XCTUnwrap(MediaDecodeImages.thumbnailImage(buffer))
        func raster(_ image: CGImage) -> Data {
            var output = Data(count: 17 * 13 * 4)
            output.withUnsafeMutableBytes { destination in
                let context = CGContext(data: destination.baseAddress, width: 17, height: 13, bitsPerComponent: 8, bytesPerRow: 17 * 4, space: color, bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: 17, height: 13))
            }
            return output
        }
        XCTAssertEqual(raster(actual), raster(baseline))
    }

    func testThumbnailMatchesUnchangedAVFoundationPixels() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface unavailable") }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for name in ["h264", "hevc", "h264-rotated"] {
            let path = root.appendingPathComponent("tools/tests/video-playback/fixtures/\(name).mp4")
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: path))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 800, height: 800)
            let image = try generator.copyCGImage(at: .zero, actualTime: nil)
            let file = try FileHandle(forReadingFrom: path)
            let surface = try XCTUnwrap(MediaDecodeThumbnail.render(file: file, maximumSide: 800))
            XCTAssertEqual(surface.width, image.width)
            XCTAssertEqual(surface.height, image.height)
            var reference = Data(count: image.width * image.height * 4)
            reference.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)!
                context.interpolationQuality = .none
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            let actual = (0 ..< surface.height).reduce(into: Data()) { bytes, row in
                bytes.append(Data(bytes: surface.baseAddress.advanced(by: row * surface.bytesPerRow), count: surface.width * 4))
            }
            XCTAssertEqual(actual, reference, name)
        }
    }

    func testAnamorphicPixelsAreExpandedBeforeTrackRotation() {
        let input = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let output = MediaDecodeThumbnail.transformed(input, aspect: 2, rotation: .pi / 2)
        XCTAssertEqual(output.extent.width, 1080, accuracy: 0.01)
        XCTAssertEqual(output.extent.height, 3840, accuracy: 0.01)
    }
}
