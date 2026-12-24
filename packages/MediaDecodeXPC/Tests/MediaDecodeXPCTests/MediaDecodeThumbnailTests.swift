@testable import MacVideoPixels
import XCTest
import AVFoundation
import CoreVideo
import IOSurface
@testable import MediaDecodeXPC
import BoundedMemory
@testable import MediaDecodeServer

final class MediaDecodeThumbnailTests: XCTestCase {
    func testThumbnailColorSpaceValidationRoundTripsAndWhitelisting() throws {
        let attachments: [CFString: CFString] = [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2]
        let color = try XCTUnwrap(CVImageBufferCreateColorSpaceFromAttachments(attachments as CFDictionary)?.takeRetainedValue())
        let id = try XCTUnwrap(MacVideoImages.thumbnailColorSpaceID(color))
        XCTAssertEqual(MacVideoImages.thumbnailColorSpace(id), color)
        XCTAssertEqual(MacVideoImages.thumbnailOutputColorSpace(color), color)

        let calibrated = try XCTUnwrap(CGColorSpace(calibratedRGBWhitePoint: [0.95047, 1, 1.08883], blackPoint: [0, 0, 0], gamma: [2.2, 2.2, 2.2], matrix: [0.4124, 0.2126, 0.0193, 0.3576, 0.7152, 0.1192, 0.1805, 0.0722, 0.9505]))
        XCTAssertNotEqual(MacVideoImages.thumbnailColorSpaceID(calibrated), 0)
        XCTAssertNotNil(MacVideoImages.thumbnailColorSpaceID(MacVideoImages.thumbnailOutputColorSpace(calibrated)))

        let iccDecoded = try XCTUnwrap(CGColorSpace(iccData: try XCTUnwrap(try XCTUnwrap(CGColorSpace(name: CGColorSpace.itur_709)).copyICCData())))
        XCTAssertNotNil(MacVideoImages.thumbnailColorSpaceID(iccDecoded))

        for name in [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.itur_709, CGColorSpace.itur_2020] {
            let space = try XCTUnwrap(CGColorSpace(name: name))
            XCTAssertEqual(MacVideoImages.thumbnailColorSpace(try XCTUnwrap(MacVideoImages.thumbnailColorSpaceID(space)))?.name, name)
        }
        for identifier in [Int64.min, -1, 10, Int64.max] { XCTAssertNil(MacVideoImages.thumbnailColorSpace(identifier)) }
    }

    func testThumbnailPixelImageColorSpaceSurfaceBackingRetentionAndPadding() throws {
        var retainedBuf: CVPixelBuffer? = try makePixelBuffer(width: 2, height: 2, surfaceBacked: false)
        let color = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        CVBufferSetAttachment(try XCTUnwrap(retainedBuf), kCVImageBufferCGColorSpaceKey, color, .shouldPropagate)
        weak var weakBuf = retainedBuf
        var image: CGImage? = try XCTUnwrap(MacVideoImages.thumbnailImage(try XCTUnwrap(retainedBuf)))
        XCTAssertEqual(image?.colorSpace?.name, color.name)
        retainedBuf = nil
        XCTAssertNotNil(weakBuf, "Thumbnail materialization copied and released shared pixels")
        XCTAssertEqual(image?.width, 2); XCTAssertEqual(image?.height, 2)
        image = nil
        XCTAssertNil(weakBuf)

        for (width, height) in [(1, 1), (17, 13), (64, 3)] {
            let surface = try XCTUnwrap(IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA]))
            let buffer = try XCTUnwrap(MediaDecodeLimits.pixels(surface)?.buffer)
            XCTAssertGreaterThanOrEqual(CVPixelBufferGetDataSize(buffer), CVPixelBufferGetBytesPerRow(buffer) * height)
            let img = try XCTUnwrap(MacVideoImages.thumbnailImage(buffer))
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
        let actual = try XCTUnwrap(MacVideoImages.thumbnailImage(padded))
        func raster(_ img: CGImage) -> Data {
            let ctx = CGContext(data: nil, width: 17, height: 13, bitsPerComponent: 8, bytesPerRow: 17 * 4, space: color, bitmapInfo: bitmapInfo)!
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 17, height: 13))
            return ctx.makeImage()!.dataProvider!.data! as Data
        }
        XCTAssertEqual(raster(actual), raster(baseline))
    }

    func testOnlyBoundedReadOnlyRegularFilesAreAccepted() throws {
        try withTempFile { url in
            let reader = try FileHandle(forReadingFrom: url), writer = try FileHandle(forWritingTo: url)
            for file in [writer, try FileHandle(forUpdating: url), Pipe().fileHandleForReading, FileHandle(fileDescriptor: -1, closeOnDealloc: false)] {
                XCTAssertNil(MediaDecodeThumbnailInput(file: file))
            }
            let limit = UInt64(MediaDecodeLimits.maximumInputBytes)
            for size in [1, limit, limit + 1, 0] {
                writer.truncateFile(atOffset: size)
                XCTAssertEqual(MediaDecodeThumbnailInput(file: reader, snapshot: false) != nil, size == 1 || size == limit)
            }
        }
    }

    func testSnapshotKeepsOpenFileAliveAndCleansUp() throws {
        try withTempFile { original in
            let file = try FileHandle(forReadingFrom: original)
            var input = MediaDecodeThumbnailInput(file: file)
            try Data([2]).write(to: original)
            let initial = try XCTUnwrap(input).asset(fileExtension: "../bad").urlAsset.url
            guard initial.isFileURL else { throw XCTSkip("Filesystem cannot clone descriptors") }
            XCTAssertEqual(initial.pathExtension, "mp4")
            let url = try XCTUnwrap(input).asset(fileExtension: "m4a").urlAsset.url
            XCTAssertFalse(FileManager.default.fileExists(atPath: initial.path))
            XCTAssertEqual(url.pathExtension, "m4a")
            try FileManager.default.removeItem(at: original)
            XCTAssertEqual(try Data(contentsOf: url), Data([1]))
            input = nil
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            XCTAssertEqual(file.readData(ofLength: 1), Data([2]))
        }
    }

    func testOccupiedExtensionKeepsTheSnapshotAndPreservesTheOtherFile() throws {
        try withTempFile { original in
            var input = MediaDecodeThumbnailInput(file: try FileHandle(forReadingFrom: original))
            let snapshot = try XCTUnwrap(input).asset(fileExtension: "mp4").urlAsset.url
            guard snapshot.isFileURL else { throw XCTSkip("Filesystem cannot clone descriptors") }
            let occupied = snapshot.appendingPathExtension("m4a")
            try Data([2]).write(to: occupied, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: occupied) }
            XCTAssertEqual(try XCTUnwrap(input).asset(fileExtension: "m4a").urlAsset.url, snapshot)
            XCTAssertEqual(try Data(contentsOf: snapshot), Data([1]))
            input = nil
            XCTAssertFalse(FileManager.default.fileExists(atPath: snapshot.path))
            XCTAssertEqual(try Data(contentsOf: occupied), Data([2]))
        }
    }

    func testByteLoaderLivesWithItsAsset() throws {
        let url = fixtureURL("tools/tests/video-playback/fixtures/h264.mp4")
        weak var loader: AnyObject?
        try autoreleasepool {
            var input = MediaDecodeThumbnailInput(file: try FileHandle(forReadingFrom: url), snapshot: false)
            let asset = try XCTUnwrap(input).asset(fileExtension: "mp4").urlAsset
            input = nil
            loader = asset.resourceLoader.delegate
            XCTAssertNotNil(loader)
            XCTAssertEqual(asset.duration.seconds, 3, accuracy: 0.001)
        }
        XCTAssertNil(loader)
    }

    func testProbeUsesOpenDescriptorAfterPathReplacementWithoutSeeking() throws {
        let movie = try Data(contentsOf: fixtureURL("tools/tests/video-playback/fixtures/h264.mp4"))
        try withTempFile(data: movie, ext: "mp4") { url in
            let file = try FileHandle(forReadingFrom: url)
            file.seek(toFileOffset: 37)
            try Data([0]).write(to: url, options: .atomic)
            for snapshot in [true, false] {
                let result = try XCTUnwrap(MediaDecodeMetadataProbe.read(file: file, fileExtension: "mp4", snapshot: snapshot))
                let metadata = try XCTUnwrap(MediaDecodeMetadata(values: result.values, title: result.title, performer: result.performer))
                XCTAssertTrue(metadata.hasVideo)
                XCTAssertEqual(metadata.duration, 3, accuracy: 0.001)
                XCTAssertEqual(file.offsetInFile, 37)
            }
        }
    }

    func testInputsKeepTrackGeometryAndDurationAcrossModes() throws {
        for snapshot in [true, false] {
            for name in ["h264", "hevc", "h264-rotated"] {
                let url = fixtureURL("tools/tests/video-playback/fixtures/\(name).mp4")
                let file = try FileHandle(forReadingFrom: url)
                let input = try XCTUnwrap(MediaDecodeThumbnailInput(file: file, snapshot: snapshot))
                try withExtendedLifetime(input) {
                    let asset = input.asset(fileExtension: "mp4").urlAsset, baseline = AVURLAsset(url: url)
                    if !snapshot { XCTAssertEqual(asset.url.scheme, "tgmedia") }
                    XCTAssertEqual(asset.duration, baseline.duration)
                    let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first), reference = try XCTUnwrap(baseline.tracks(withMediaType: .video).first)
                    XCTAssertEqual(track.naturalSize, reference.naturalSize)
                    XCTAssertEqual(track.preferredTransform, reference.preferredTransform)
                    let result = try XCTUnwrap(MediaDecodeMetadataProbe.read(file: file, fileExtension: "mp4", snapshot: snapshot))
                    let audio = try XCTUnwrap(baseline.tracks(withMediaType: .audio).first).timeRange
                    let size = reference.naturalSize.applying(reference.preferredTransform)
                    let expected = MediaDecodeMetadataProbe.facts(duration: baseline.duration.seconds, audio: (audio.duration.seconds, audio.start.seconds),
                                                                  video: (size, Double(reference.nominalFrameRate)))
                    XCTAssertEqual(result.values, expected)
                    XCTAssertNil(result.title)
                    XCTAssertNil(result.performer)
                }
            }
        }
    }
}
