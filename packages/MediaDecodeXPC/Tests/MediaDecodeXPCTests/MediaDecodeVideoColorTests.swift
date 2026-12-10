import XCTest
import CoreImage
import CoreMedia
import CoreVideo
@testable import MediaDecodeXPC

final class MediaDecodeVideoColorTests: XCTestCase {
    private let grays: [CGFloat] = [0, 0.099, 0.25, 0.5, 0.75, 1]
    private let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.75, 0, 0), (0, 0.75, 0), (0, 0, 0.75), (0.8, 0.6, 0.5), (0, 0.75, 0.75), (0.1, 0.05, 0.2)]
    private let patch = 16
    private let raw = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .useSoftwareRenderer: true])
    private let managed = CIContext(options: [.useSoftwareRenderer: true])
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private var width: Int { patch * grays.count }
    private var height: Int { patch * 2 }

    private func source() -> CIImage {
        var image = CIImage.empty()
        for (index, value) in grays.enumerated() {
            let rect = CGRect(x: index * patch, y: patch, width: patch, height: patch)
            image = CIImage(color: CIColor(red: value, green: value, blue: value)).cropped(to: rect).composited(over: image)
        }
        for (index, value) in colors.enumerated() {
            let rect = CGRect(x: index * patch, y: 0, width: patch, height: patch)
            image = CIImage(color: CIColor(red: value.0, green: value.1, blue: value.2)).cropped(to: rect).composited(over: image)
        }
        return image
    }

    private func frame(format: OSType, matrix: CFString) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, format, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
        let frame = try XCTUnwrap(buffer)
        CVBufferSetAttachment(frame, kCVImageBufferYCbCrMatrixKey, matrix, .shouldPropagate)
        raw.render(source(), to: frame, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: nil)
        CVBufferRemoveAllAttachments(frame)
        return frame
    }

    private func pixels(_ image: CIImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        managed.render(image, toBitmap: &bytes, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBA8, colorSpace: sRGB)
        return bytes
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        pixels(CIImage(cgImage: image))
    }

    private func value(_ bytes: [UInt8], column: Int, row: Int, channel: Int) -> Int {
        let x = column * patch + patch / 2
        let y = row * patch + patch / 2
        return Int(bytes[(y * width + x) * 4 + channel])
    }

    private func assertSource(_ bytes: [UInt8], tolerance: Int = 1, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        for (index, gray) in grays.enumerated() {
            let expected = Int((gray * 255).rounded())
            for channel in 0 ..< 3 {
                XCTAssertLessThanOrEqual(abs(value(bytes, column: index, row: 0, channel: channel) - expected), tolerance, "\(label) gray \(gray) channel \(channel): \(value(bytes, column: index, row: 0, channel: channel)) vs \(expected)", file: file, line: line)
            }
        }
    }

    private func assertSourceColors(_ bytes: [UInt8], tolerance: Int, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        for (index, color) in colors.enumerated() {
            for (channel, component) in [color.0, color.1, color.2].enumerated() {
                let expected = Int((component * 255).rounded())
                XCTAssertLessThanOrEqual(abs(value(bytes, column: index, row: 1, channel: channel) - expected), tolerance, "\(label) color \(color) channel \(channel): \(value(bytes, column: index, row: 1, channel: channel)) vs \(expected)", file: file, line: line)
            }
        }
    }

    private func info() throws -> MediaDecodeInfo {
        try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode([Int64(width), Int64(height), 0, 0, 1, 30, 0, Int64(bitPattern: Double(1).bitPattern)])))
    }

    private func appleDecoderAttachments(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        let hdtv = CVImageBufferCreateColorSpaceFromAttachments(CVBufferGetAttachments(buffer, .shouldPropagate)!)!.takeRetainedValue()
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, hdtv, .shouldPropagate)
    }

    func testPlaybackFramesShowTheSourceCodeValuesInBothRanges() throws {
        let cases: [(String, OSType, CFString, Int64, Int64)] = [
            ("709 video range", kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVImageBufferYCbCrMatrix_ITU_R_709_2, 2, 1),
            ("709 full range", kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVImageBufferYCbCrMatrix_ITU_R_709_2, 2, 1),
            ("601 video range", kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVImageBufferYCbCrMatrix_ITU_R_601_4, 1, 2),
            ("601 full range", kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVImageBufferYCbCrMatrix_ITU_R_601_4, 1, 2)
        ]
        for (label, format, matrix, matrixWire, primariesWire) in cases {
            let buffer = try frame(format: format, matrix: matrix)
            appleDecoderAttachments(buffer)
            XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: matrixWire, primaries: primariesWire, transfer: 1, to: buffer))
            let attachments = try XCTUnwrap(CVBufferGetAttachments(buffer, .shouldPropagate) as? [String: Any])
            XCTAssertEqual(attachments[kCVImageBufferTransferFunctionKey as String] as? String, kCVImageBufferTransferFunction_sRGB as String, label)
            let space = attachments[kCVImageBufferCGColorSpaceKey as String] as! CGColorSpace
            XCTAssertNotNil(MediaDecodeImages.thumbnailColorSpaceID(space), label)
            var description: CMVideoFormatDescription?
            XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &description), noErr)
            XCTAssertEqual(CMFormatDescriptionGetExtension(try XCTUnwrap(description), extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String, kCVImageBufferTransferFunction_sRGB as String, label)
            let played = pixels(CIImage(cvPixelBuffer: buffer))
            assertSource(played, label + " playback")
            if primariesWire == 1 { assertSourceColors(played, tolerance: 3, label + " playback") }
            let scrub = try XCTUnwrap(MediaDecodeImages.image(MediaDecodeVideoFrame(pixelBuffer: buffer, pts: .zero, duration: CMTime(value: 1, timescale: 30)), info: info(), maximumSize: CGSize(width: width, height: height)))
            let scrubbed = pixels(scrub)
            assertSource(scrubbed, label + " scrub")
            if primariesWire == 1 { assertSourceColors(scrubbed, tolerance: 3, label + " scrub") }
        }
    }

    func testUntaggedAndSoftwareFramesUseTheSameDisplayTransfer() throws {
        let tagged = try frame(format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        appleDecoderAttachments(tagged)
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: 2, primaries: 1, transfer: 1, to: tagged))
        let untagged = try frame(format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: 2, primaries: 1, transfer: 1, to: untagged))
        let unspecified = try frame(format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: 2, primaries: 0, transfer: 0, to: unspecified))
        let reference = pixels(CIImage(cvPixelBuffer: tagged))
        assertSource(reference, "tagged")
        XCTAssertEqual(pixels(CIImage(cvPixelBuffer: untagged)), reference)
        XCTAssertEqual(pixels(CIImage(cvPixelBuffer: unspecified)), reference)
    }

    func testHighDynamicRangeTransfersKeepTheirTags() throws {
        let buffer = try frame(format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, matrix: kCVImageBufferYCbCrMatrix_ITU_R_2020)
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: 3, primaries: 3, transfer: 3, to: buffer))
        let attachments = try XCTUnwrap(CVBufferGetAttachments(buffer, .shouldPropagate) as? [String: Any])
        XCTAssertEqual(attachments[kCVImageBufferTransferFunctionKey as String] as? String, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
        let space = attachments[kCVImageBufferCGColorSpaceKey as String] as! CGColorSpace
        XCTAssertTrue(space === MediaDecodeImages.videoColorSpace(primaries: 2, transfer: 2))
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: 3, primaries: 3, transfer: 4, to: buffer))
        XCTAssertEqual(CVBufferGetAttachments(buffer, .shouldPropagate).flatMap { ($0 as? [String: Any])?[kCVImageBufferTransferFunctionKey as String] as? String }, kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
        XCTAssertFalse(MediaDecodeVideoColor.attach(matrix: 4, primaries: 1, transfer: 1, to: buffer))
        XCTAssertFalse(MediaDecodeVideoColor.attach(matrix: 1, primaries: 1, transfer: 5, to: buffer))
    }

    func testSurfaceValuesAreDroppedBeforeTheBufferExists() throws {
        var producer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &producer), kCVReturnSuccess)
        let surface = try XCTUnwrap(CVPixelBufferGetIOSurface(try XCTUnwrap(producer))?.takeUnretainedValue())
        let hostile = Data(repeating: 0x7f, count: 8192) as CFData
        IOSurfaceSetValue(surface, kIOSurfaceICCProfile, hostile)
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, hostile)
        IOSurfaceSetValue(surface, "IOSurfaceTransferFunction" as CFString, kCVImageBufferTransferFunction_ITU_R_709_2)
        IOSurfaceSetValue(surface, "IOSurfaceYCbCrMatrix" as CFString, kCVImageBufferYCbCrMatrix_ITU_R_601_4)
        let buffer = try XCTUnwrap(MediaDecodeLimits.pixelBuffer(surface))
        for key in [kIOSurfaceICCProfile, kIOSurfaceColorSpace, "IOSurfaceTransferFunction" as CFString, "IOSurfaceYCbCrMatrix" as CFString] {
            XCTAssertNil(IOSurfaceCopyValue(surface, key))
        }
        XCTAssertTrue((CVBufferGetAttachments(buffer, .shouldPropagate) as? [String: Any] ?? [:]).isEmpty)
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: 2, primaries: 1, transfer: 1, to: buffer))
        let attachments = try XCTUnwrap(CVBufferGetAttachments(buffer, .shouldPropagate) as? [String: Any])
        XCTAssertEqual(Set(attachments.keys), Set([kCVImageBufferYCbCrMatrixKey, kCVImageBufferColorPrimariesKey, kCVImageBufferTransferFunctionKey, kCVImageBufferCGColorSpaceKey].map { $0 as String }))
    }

    func testFirstFrameStillMatchesPlayback() throws {
        for format in [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange] {
            let buffer = try frame(format: format, matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
            appleDecoderAttachments(buffer)
            let still = try XCTUnwrap(MediaDecodeImages.firstFrameImage(buffer, transform: .identity, aspect: 1, maximumSize: CGSize(width: width, height: height)))
            XCTAssertNotNil(still.colorSpace.flatMap { MediaDecodeImages.thumbnailColorSpaceID($0) })
            assertSource(pixels(still), "first frame \(format)")
        }
    }

    func testAppleVideoColorSpacesAreShownDisplayReferred() throws {
        let hdtv = try XCTUnwrap(MediaDecodeImages.videoColorSpace(primaries: 0, transfer: 0))
        let display = MediaDecodeVideoColor.displayColorSpace(replacing: hdtv)
        XCTAssertEqual(MediaDecodeImages.videoColorSpaceIndex(display)?.transfer, 1)
        let pq = try XCTUnwrap(MediaDecodeImages.videoColorSpace(primaries: 2, transfer: 2))
        XCTAssertTrue(MediaDecodeVideoColor.displayColorSpace(replacing: pq) === pq)
        let converted = CGColor(colorSpace: display, components: [0.099, 0.099, 0.099, 1])!.converted(to: sRGB, intent: .defaultIntent, options: nil)!
        XCTAssertEqual(Double(converted.components![0]), 0.099, accuracy: 0.5 / 255)
    }
}
