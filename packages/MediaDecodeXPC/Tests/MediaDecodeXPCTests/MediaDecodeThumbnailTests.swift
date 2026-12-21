import XCTest
import CoreImage
import AVFoundation
import CoreVideo
import IOSurface
import MediaDecodeXPC
import BoundedMemory
@testable import MediaDecodeServer

final class MediaDecodeThumbnailTests: XCTestCase {
    func testThumbnailColorSpaceValidationRoundTripsAndWhitelisting() throws {
        let attachments: [CFString: CFString] = [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2]
        let color = try XCTUnwrap(CVImageBufferCreateColorSpaceFromAttachments(attachments as CFDictionary)?.takeRetainedValue())
        let id = try XCTUnwrap(MediaDecodeImages.thumbnailColorSpaceID(color))
        XCTAssertEqual(MediaDecodeImages.thumbnailColorSpace(id), color)
        XCTAssertEqual(MediaDecodeThumbnail.outputColorSpace(color), color)

        let calibrated = try XCTUnwrap(CGColorSpace(calibratedRGBWhitePoint: [0.95047, 1, 1.08883], blackPoint: [0, 0, 0], gamma: [2.2, 2.2, 2.2], matrix: [0.4124, 0.2126, 0.0193, 0.3576, 0.7152, 0.1192, 0.1805, 0.0722, 0.9505]))
        XCTAssertNotEqual(MediaDecodeImages.thumbnailColorSpaceID(calibrated), 0)
        XCTAssertNotNil(MediaDecodeImages.thumbnailColorSpaceID(MediaDecodeThumbnail.outputColorSpace(calibrated)))

        let iccDecoded = try XCTUnwrap(CGColorSpace(iccData: try XCTUnwrap(try XCTUnwrap(CGColorSpace(name: CGColorSpace.itur_709)).copyICCData())))
        XCTAssertNotNil(MediaDecodeImages.thumbnailColorSpaceID(iccDecoded))

        for name in [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.itur_709, CGColorSpace.itur_2020] {
            let space = try XCTUnwrap(CGColorSpace(name: name))
            XCTAssertEqual(MediaDecodeImages.thumbnailColorSpace(try XCTUnwrap(MediaDecodeImages.thumbnailColorSpaceID(space)))?.name, name)
        }
        for identifier in [Int64.min, -1, 10, Int64.max] { XCTAssertNil(MediaDecodeImages.thumbnailColorSpace(identifier)) }
    }

    func testThumbnailPixelImageColorSpaceSurfaceBackingRetentionAndPadding() throws {
        var retainedBuf: CVPixelBuffer? = try makePixelBuffer(width: 2, height: 2, surfaceBacked: false)
        let color = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        CVBufferSetAttachment(try XCTUnwrap(retainedBuf), kCVImageBufferCGColorSpaceKey, color, .shouldPropagate)
        weak var weakBuf = retainedBuf
        var image: CGImage? = try XCTUnwrap(MediaDecodeImages.thumbnailImage(try XCTUnwrap(retainedBuf)))
        XCTAssertEqual(image?.colorSpace?.name, color.name)
        retainedBuf = nil
        XCTAssertNotNil(weakBuf, "Thumbnail materialization copied and released shared pixels")
        XCTAssertEqual(image?.width, 2); XCTAssertEqual(image?.height, 2)
        image = nil
        XCTAssertNil(weakBuf)

        for (width, height) in [(1, 1), (17, 13), (64, 3)] {
            let surface = try XCTUnwrap(IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA]))
            let buffer = try XCTUnwrap(MediaDecodeLimits.pixelBuffer(surface))
            XCTAssertGreaterThanOrEqual(CVPixelBufferGetDataSize(buffer), CVPixelBufferGetBytesPerRow(buffer) * height)
            let img = try XCTUnwrap(MediaDecodeImages.thumbnailImage(buffer))
            XCTAssertEqual(img.width, width); XCTAssertEqual(img.height, height); XCTAssertEqual(img.bytesPerRow, surface.bytesPerRow)
            XCTAssertGreaterThanOrEqual((img.dataProvider?.data as Data?)?.count ?? 0, surface.bytesPerRow * height)
        }

        let padded = try makePixelBuffer(width: 17, height: 13)
        let surface = try XCTUnwrap(CVPixelBufferGetIOSurface(padded)?.takeUnretainedValue())
        let bpr = CVPixelBufferGetBytesPerRow(padded)
        XCTAssertGreaterThan(bpr, 17 * 4)
        let input = Data((0 ..< bpr * 13).map { $0 % 4 == 3 ? UInt8(192) : UInt8($0 % 191) })
        XCTAssertTrue(SurfaceBytes.write(input, to: surface, at: 0))
        CVBufferSetAttachment(padded, kCVImageBufferCGColorSpaceKey, color, .shouldPropagate)
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let baseline = try XCTUnwrap(try XCTUnwrap(SurfaceBytes.context(surface, width: 17, height: 13, bytesPerRow: bpr, space: color, bitmapInfo: bitmapInfo)).makeImage())
        let actual = try XCTUnwrap(MediaDecodeImages.thumbnailImage(padded))
        func raster(_ img: CGImage) -> Data {
            let ctx = CGContext(data: nil, width: 17, height: 13, bitsPerComponent: 8, bytesPerRow: 17 * 4, space: color, bitmapInfo: bitmapInfo)!
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 17, height: 13))
            return ctx.makeImage()!.dataProvider!.data! as Data
        }
        XCTAssertEqual(raster(actual), raster(baseline))
    }

    func testDescriptorURLAndSnapshotKeepOpenFileAliveAndCleanUp() throws {
        try withTempFile(data: Data([1, 2, 3, 4]), ext: "mp4") { original in
            var input: MediaDecodeThumbnailInput? = try XCTUnwrap(MediaDecodeThumbnailInput(file: FileHandle(forReadingFrom: original), descriptorURL: true))
            let asset = try XCTUnwrap(input).asset(fileExtension: "mp4")
            XCTAssertTrue(asset.url.isFileURL); XCTAssertEqual(asset.url.pathExtension, "mp4")
            XCTAssertTrue(try FileManager.default.destinationOfSymbolicLink(atPath: asset.url.path).hasPrefix("/dev/fd/"))
            try FileManager.default.removeItem(at: original)
            XCTAssertEqual(try Data(contentsOf: asset.url), Data([1, 2, 3, 4]))
            input = nil
            XCTAssertFalse(FileManager.default.fileExists(atPath: asset.url.path))
        }
        try withTempFile(data: Data([1, 2, 3, 4]), ext: "mp4") { original in
            var input: MediaDecodeThumbnailInput? = try XCTUnwrap(MediaDecodeThumbnailInput(file: FileHandle(forReadingFrom: original)))
            let asset = try XCTUnwrap(input).asset(fileExtension: "mp4")
            guard asset.url.isFileURL else { throw XCTSkip("Filesystem cannot clone descriptors") }
            XCTAssertNotEqual(asset.url, original); XCTAssertEqual(asset.url.pathExtension, "mp4")
            try FileManager.default.removeItem(at: original)
            XCTAssertEqual(try Data(contentsOf: asset.url), Data([1, 2, 3, 4]))
            input = nil
            XCTAssertFalse(FileManager.default.fileExists(atPath: asset.url.path))
        }
    }

    func testDescriptorInputsKeepTrackGeometryAndDurationAcrossModes() throws {
        for descriptorURL in [true, false] {
            for name in ["h264", "hevc", "h264-rotated"] {
                let url = fixtureURL("tools/tests/video-playback/fixtures/\(name).mp4")
                let input = try XCTUnwrap(descriptorURL ? MediaDecodeThumbnailInput(file: FileHandle(forReadingFrom: url), descriptorURL: true) : MediaDecodeThumbnailInput(file: FileHandle(forReadingFrom: url), snapshot: false))
                let asset = input.asset(fileExtension: "mp4")
                XCTAssertEqual(asset.url.isFileURL, descriptorURL)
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
    }

    func testThumbnailMatchesUnchangedAVFoundationPixels() throws {
        _ = try requireBoard()
        for name in ["h264", "hevc", "h264-rotated"] {
            let path = fixtureURL("tools/tests/video-playback/fixtures/\(name).mp4")
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: path))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 800, height: 800)
            let image = try generator.copyCGImage(at: .zero, actualTime: nil)
            let surface = try XCTUnwrap(MediaDecodeThumbnail.render(file: FileHandle(forReadingFrom: path), maximumSide: 800))
            XCTAssertEqual(surface.width, image.width); XCTAssertEqual(surface.height, image.height)
            let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue))
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let reference = try XCTUnwrap(context.makeImage()?.dataProvider?.data) as Data
            let actual = (0 ..< surface.height).reduce(into: Data()) { $0.append(SurfaceBytes.copy(surface, offset: $1 * surface.bytesPerRow, count: surface.width * 4) ?? Data()) }
            XCTAssertEqual(actual, reference, name)
        }
    }
}
