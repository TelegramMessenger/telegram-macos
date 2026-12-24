import XCTest
import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import MediaDecodeFFmpeg
import PlatformMac
import PlatformServices
@testable import MediaDecodeXPC

final class MediaDecodeVideoColorTests: XCTestCase {
    func testFirstFrameOnlyRequestsConversionWhenNeededAndReleasesItOnFailure() throws {
        final class Owner {}
        weak var owner: Owner?
        var attempts = 0
        let size = CGSize(width: width, height: height)
        let rgb = try makePixelBuffer(width: width, height: height)
        XCTAssertNotNil(MediaDecodeImages.firstFrameImage(rgb, transform: .identity, aspect: 1, maximumSize: size) {
            XCTFail("BGRA must not open a transfer session")
            return nil
        })
        let source = try frame(format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        XCTAssertNil(MediaDecodeImages.firstFrameImage(source, transform: .identity, aspect: 1, maximumSize: size) { nil })
        XCTAssertNil(MediaDecodeImages.firstFrameImage(source, transform: .identity, aspect: 1, maximumSize: size) {
            let session = Owner()
            owner = session
            return { _, _ in
                attempts += 1
                XCTAssertTrue(owner === session)
                return false
            }
        })
        XCTAssertEqual(attempts, 1)
        XCTAssertNil(owner)
        XCTAssertNotNil(MediaDecodeImages.firstFrameImage(source, transform: .identity, aspect: 1, maximumSize: size))
        XCTAssertNil(MediaDecodeImages.firstFrameGeometry(size: size, transform: .identity, aspect: .infinity, maximumSize: size))
        XCTAssertNil(MediaDecodeImages.firstFrameGeometry(size: size, transform: CGAffineTransform(translationX: .nan, y: 1), aspect: 1, maximumSize: size))
    }

    override class func setUp() {
        super.setUp()
        MacPlatform.install()
    }

    private let grays: [CGFloat] = [0, 0.099, 0.25, 0.5, 0.75, 1]
    private let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.75, 0, 0), (0, 0.75, 0), (0, 0, 0.75), (0.8, 0.6, 0.5), (0, 0.75, 0.75), (0.1, 0.05, 0.2)]
    private let patch = 16
    private let raw = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .useSoftwareRenderer: true])
    private let managed = CIContext(options: [.useSoftwareRenderer: true])
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private let tags709: [CFString: CFString] = [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2]
    private var width: Int { patch * grays.count }
    private var height: Int { patch * 2 }

    private func patchImage(patchSize: Int, bottomAlpha: CGFloat? = nil) -> CIImage {
        var image = CIImage.empty()
        for (i, v) in grays.enumerated() {
            image = CIImage(color: CIColor(red: v, green: v, blue: v)).cropped(to: CGRect(x: i * patchSize, y: patchSize, width: patchSize, height: patchSize)).composited(over: image)
        }
        if let a = bottomAlpha {
            return image.composited(over: CIImage(color: CIColor(red: 0.75 * a, green: 0, blue: 0, alpha: a)).cropped(to: CGRect(x: 0, y: 0, width: patchSize * grays.count, height: patchSize)))
        }
        for (i, c) in colors.enumerated() {
            image = CIImage(color: CIColor(red: c.0, green: c.1, blue: c.2)).cropped(to: CGRect(x: i * patchSize, y: 0, width: patchSize, height: patchSize)).composited(over: image)
        }
        return image
    }

    private func frame(format: OSType, matrix: CFString) throws -> CVPixelBuffer {
        let buffer = try makePixelBuffer(width: width, height: height, format: format)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, matrix, .shouldPropagate)
        raw.render(patchImage(patchSize: patch), to: buffer, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: nil)
        CVBufferRemoveAllAttachments(buffer)
        return buffer
    }

    private func renderPixels(_ image: CIImage, width w: Int? = nil, height h: Int? = nil) -> [UInt8] {
        let tw = w ?? width, th = h ?? height
        var bytes = [UInt8](repeating: 0, count: tw * th * 4)
        managed.render(image, toBitmap: &bytes, rowBytes: tw * 4, bounds: CGRect(x: 0, y: 0, width: tw, height: th), format: .RGBA8, colorSpace: sRGB)
        return bytes
    }

    private func sample(_ bytes: [UInt8], column: Int, row: Int, channel: Int, patchSize: Int = 16) -> Int {
        Int(bytes[((row * patchSize + patchSize / 2) * patchSize * grays.count + column * patchSize + patchSize / 2) * 4 + channel])
    }

    private func assertGrays(_ bytes: [UInt8], patchSize: Int = 16, tolerance: Int = 1, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        for (i, g) in grays.enumerated() {
            let expected = Int((g * 255).rounded())
            for ch in 0 ..< 3 {
                let actual = sample(bytes, column: i, row: 0, channel: ch, patchSize: patchSize)
                XCTAssertLessThanOrEqual(abs(actual - expected), tolerance, "\(label) gray \(g) ch \(ch): \(actual) vs \(expected)", file: file, line: line)
            }
        }
    }

    private func assertColors(_ bytes: [UInt8], tolerance: Int, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        for (i, c) in colors.enumerated() {
            for (ch, comp) in [c.0, c.1, c.2].enumerated() {
                let expected = Int((comp * 255).rounded())
                XCTAssertLessThanOrEqual(abs(sample(bytes, column: i, row: 1, channel: ch) - expected), tolerance, "\(label) color \(c) ch \(ch)", file: file, line: line)
            }
        }
    }

    private func appleDecoderAttachments(_ buffer: CVPixelBuffer) {
        for (k, v) in tags709 { CVBufferSetAttachment(buffer, k, v, .shouldPropagate) }
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, CVImageBufferCreateColorSpaceFromAttachments(tags709 as CFDictionary)!.takeRetainedValue(), .shouldPropagate)
    }

    private func transformInfo(_ transform: [Double]) -> MediaDecodeInfo? {
        MediaDecodeInfo(wire: MediaDecodeWire.encode([20, 10, 0, 0, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern)] + transform.map { Int64(bitPattern: $0.bitPattern) } + [1]))
    }

    func testPlaybackFramesShowTheSourceCodeValuesInBothRanges() throws {
        let info = try XCTUnwrap(MediaDecodeInfo(wire: MediaDecodeWire.encode(infoWords(width: Int64(width), height: Int64(height), duration: 1, timescale: 30))))
        let cases: [(String, OSType, CFString, Int64, Int64)] = [
            ("709 video", kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVImageBufferYCbCrMatrix_ITU_R_709_2, 2, 1),
            ("709 full", kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVImageBufferYCbCrMatrix_ITU_R_709_2, 2, 1),
            ("601 video", kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVImageBufferYCbCrMatrix_ITU_R_601_4, 1, 2),
            ("601 full", kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVImageBufferYCbCrMatrix_ITU_R_601_4, 1, 2)
        ]
        for (label, format, matrix, matrixWire, primariesWire) in cases {
            let buffer = try frame(format: format, matrix: matrix)
            appleDecoderAttachments(buffer)
            XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: matrixWire, primaries: primariesWire, transfer: 1, to: buffer))
            let attachments = try XCTUnwrap(CVBufferGetAttachments(buffer, .shouldPropagate) as? [String: Any])
            XCTAssertEqual(attachments[kCVImageBufferTransferFunctionKey as String] as? String, kCVImageBufferTransferFunction_sRGB as String, label)
            XCTAssertNotNil(MediaDecodeImages.thumbnailColorSpaceID(attachments[kCVImageBufferCGColorSpaceKey as String] as! CGColorSpace), label)
            var description: CMVideoFormatDescription?
            XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &description), noErr)
            XCTAssertEqual(CMFormatDescriptionGetExtension(try XCTUnwrap(description), extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String, kCVImageBufferTransferFunction_sRGB as String, label)
            let played = renderPixels(CIImage(cvPixelBuffer: buffer))
            assertGrays(played, label + " playback")
            if primariesWire == 1 { assertColors(played, tolerance: 3, label + " playback") }
            let scrub = try XCTUnwrap(MediaDecodeImages.image(MediaDecodeVideoFrame(pixelBuffer: buffer, pts: .zero, duration: MediaTime(value: 1, timescale: 30)), info: info, maximumSize: CGSize(width: width, height: height))?.cgImage)
            let scrubbed = renderPixels(CIImage(cgImage: scrub))
            assertGrays(scrubbed, label + " scrub")
            if primariesWire == 1 { assertColors(scrubbed, tolerance: 3, label + " scrub") }
        }
    }

    func testUntaggedSoftwareHDRDisplaySpacesAndHostileSurfaceValues() throws {
        let tagged = try frame(format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        appleDecoderAttachments(tagged); XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: 2, primaries: 1, transfer: 1, to: tagged))
        let untagged = try frame(format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: 2, primaries: 1, transfer: 1, to: untagged))
        let unspecified = try frame(format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: 2, primaries: 0, transfer: 0, to: unspecified))
        let reference = renderPixels(CIImage(cvPixelBuffer: tagged))
        assertGrays(reference, "tagged")
        XCTAssertEqual(renderPixels(CIImage(cvPixelBuffer: untagged)), reference)
        XCTAssertEqual(renderPixels(CIImage(cvPixelBuffer: unspecified)), reference)

        let hdr = try frame(format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, matrix: kCVImageBufferYCbCrMatrix_ITU_R_2020)
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: 3, primaries: 3, transfer: 3, to: hdr))
        let hdrAtt = try XCTUnwrap(CVBufferGetAttachments(hdr, .shouldPropagate) as? [String: Any])
        XCTAssertEqual(hdrAtt[kCVImageBufferTransferFunctionKey as String] as? String, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)
        XCTAssertTrue((hdrAtt[kCVImageBufferCGColorSpaceKey as String] as! CGColorSpace) === MediaDecodeImages.videoColorSpace(primaries: 2, transfer: 2))
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: 3, primaries: 3, transfer: 4, to: hdr))
        XCTAssertEqual(CVBufferGetAttachments(hdr, .shouldPropagate).flatMap { ($0 as? [String: Any])?[kCVImageBufferTransferFunctionKey as String] as? String }, kCVImageBufferTransferFunction_ITU_R_2100_HLG as String)
        XCTAssertFalse(MediaDecodeVideoColor.attach(matrix: 4, primaries: 1, transfer: 1, to: hdr))
        XCTAssertFalse(MediaDecodeVideoColor.attach(matrix: 1, primaries: 1, transfer: 5, to: hdr))

        let display = MediaDecodeVideoColor.displayColorSpace(replacing: try XCTUnwrap(MediaDecodeImages.videoColorSpace(primaries: 0, transfer: 0)))
        XCTAssertEqual(MediaDecodeImages.videoColorSpaceIndex(display)?.transfer, 1)
        let pq = try XCTUnwrap(MediaDecodeImages.videoColorSpace(primaries: 2, transfer: 2))
        XCTAssertTrue(MediaDecodeVideoColor.displayColorSpace(replacing: pq) === pq)
        XCTAssertEqual(Double(CGColor(colorSpace: display, components: [0.099, 0.099, 0.099, 1])!.converted(to: sRGB, intent: .defaultIntent, options: nil)!.components![0]), 0.099, accuracy: 0.5 / 255)

        let producer = try makePixelBuffer(width: width, height: height, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let surface = try XCTUnwrap(CVPixelBufferGetIOSurface(producer)?.takeUnretainedValue())
        let system = CVBufferGetAttachments(producer, .shouldPropagate) as? [String: Any] ?? [:], hostile = Data(repeating: 0x7f, count: 8192) as CFData
        IOSurfaceSetValue(surface, kIOSurfaceICCProfile, hostile); IOSurfaceSetValue(surface, kIOSurfaceColorSpace, hostile)
        IOSurfaceSetValue(surface, "IOSurfaceTransferFunction" as CFString, kCVImageBufferTransferFunction_ITU_R_709_2)
        IOSurfaceSetValue(surface, "IOSurfaceYCbCrMatrix" as CFString, kCVImageBufferYCbCrMatrix_ITU_R_601_4)
        let clean = try XCTUnwrap(MediaDecodeLimits.pixelBuffer(surface))
        for key in [kIOSurfaceICCProfile, kIOSurfaceColorSpace, "IOSurfaceTransferFunction" as CFString, "IOSurfaceYCbCrMatrix" as CFString] { XCTAssertNil(IOSurfaceCopyValue(surface, key)) }
        XCTAssertEqual((CVBufferGetAttachments(clean, .shouldPropagate) as? [String: Any] ?? [:]) as NSDictionary, system as NSDictionary)
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: 2, primaries: 1, transfer: 1, to: clean))
        XCTAssertEqual(Set((try XCTUnwrap(CVBufferGetAttachments(clean, .shouldPropagate) as? [String: Any])).keys), Set([kCVImageBufferYCbCrMatrixKey, kCVImageBufferColorPrimariesKey, kCVImageBufferTransferFunctionKey, kCVImageBufferCGColorSpaceKey].map { $0 as String }).union(system.keys))
    }

    func testPackedFirstFrameKeepsStraightAlphaAndTheDisplaySpace() throws {
        let buffer = try makePixelBuffer(width: width, height: height, format: kCVPixelFormatType_4444AYpCbCr8)
        appleDecoderAttachments(buffer)
        raw.render(patchImage(patchSize: patch, bottomAlpha: 0.5), to: buffer, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: nil)
        let image = try XCTUnwrap(MediaDecodeImages.firstFrameImage(buffer, transform: .identity, aspect: 1, maximumSize: CGSize(width: width, height: height)))
        XCTAssertEqual(image.colorSpace.flatMap { MediaDecodeImages.videoColorSpaceIndex($0)?.transfer }, MediaDecodeVideoColor.displayTransferIndex)
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertEqual(bytes[3], 255)
        let index = (height - 1) * image.bytesPerRow
        XCTAssertEqual(Int(bytes[index + 3]), 128, accuracy: 1)
    }

    func testFirstFrameStillMatchesPlayback() throws {
        for format in [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange] {
            let buffer = try frame(format: format, matrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
            appleDecoderAttachments(buffer)
            let still = try XCTUnwrap(MediaDecodeImages.firstFrameImage(buffer, transform: .identity, aspect: 1, maximumSize: CGSize(width: width, height: height)))
            XCTAssertNotNil(still.colorSpace.flatMap { MediaDecodeImages.thumbnailColorSpaceID($0) })
            assertGrays(renderPixels(CIImage(cgImage: still)), "first frame \(format)")
            let downscaled = try XCTUnwrap(MediaDecodeImages.firstFrameImage(buffer, transform: .identity, aspect: 1, maximumSize: CGSize(width: width / 2, height: height / 2)))
            XCTAssertEqual(downscaled.width, width / 2); XCTAssertEqual(downscaled.height, height / 2)
            XCTAssertNotNil(downscaled.colorSpace.flatMap { MediaDecodeImages.thumbnailColorSpaceID($0) })
            assertGrays(renderPixels(CIImage(cgImage: downscaled).transformed(by: CGAffineTransform(scaleX: 2, y: 2))), tolerance: 2, "downscaled \(format)")
            let rotated = try XCTUnwrap(MediaDecodeImages.firstFrameImage(buffer, transform: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0), aspect: 1, maximumSize: CGSize(width: height, height: width)))
            XCTAssertEqual(rotated.width, height); XCTAssertEqual(rotated.height, width)
            XCTAssertNotNil(rotated.colorSpace.flatMap { MediaDecodeImages.thumbnailColorSpaceID($0) })
        }
    }

    private func writeProResClip(_ codec: AVVideoCodecType, alpha: CGFloat, patchSize: Int = 32) throws -> URL {
        let pw = patchSize * grays.count, ph = patchSize * 2
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let properties = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: codec, AVVideoWidthKey: pw, AVVideoHeightKey: ph, AVVideoColorPropertiesKey: properties])
        guard writer.canAdd(input) else { throw XCTSkip("\(codec.rawValue) encoding unavailable") }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw XCTSkip("\(codec.rawValue) encoding unavailable") }
        writer.startSession(atSourceTime: .zero)
        let frame = try makePixelBuffer(width: pw, height: ph)
        raw.render(patchImage(patchSize: patchSize, bottomAlpha: alpha), to: frame, bounds: CGRect(x: 0, y: 0, width: pw, height: ph), colorSpace: nil)
        appleDecoderAttachments(frame)
        for index in 0 ..< 45 {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            XCTAssertTrue(adaptor.append(frame, withPresentationTime: CMTime(value: Int64(index), timescale: 30)))
        }
        input.markAsFinished()
        let finished = expectation(description: "written")
        writer.finishWriting { finished.fulfill() }
        wait(for: [finished], timeout: 20)
        guard writer.status == .completed else { throw XCTSkip("\(codec.rawValue) encoding failed: \(String(describing: writer.error))") }
        return url
    }

    private func decodeProRes(_ url: URL, hardware: Bool, seekSeconds: Double? = nil) throws -> (CVPixelBuffer, MDDecodedFrame) {
        let file = try FileHandle(forReadingFrom: url)
        defer { file.closeFile() }
        let decoder = try XCTUnwrap(MDDecoderOpen(file.fileDescriptor, true, hardware))
        defer { MDDecoderClose(decoder) }
        if let seekSeconds { XCTAssertTrue(MDDecoderSeek(decoder, Int64(seekSeconds * 600), 600)) }
        var frame = MDDecodedFrame()
        XCTAssertTrue(MDDecoderRead(decoder, &frame) == MDDecodeFrame)
        defer { MDDecodedFrameRelease(&frame) }
        let surface = try XCTUnwrap(CVPixelBufferGetIOSurface(try XCTUnwrap(frame.pixelBuffer?.takeUnretainedValue()))?.takeUnretainedValue())
        let delivered = try XCTUnwrap(MediaDecodeLimits.pixelBuffer(surface))
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: Int64(frame.colorMatrix), primaries: Int64(frame.colorPrimaries), transfer: Int64(frame.transferFunction), chromaLeft: frame.hardwareAccelerated, to: delivered))
        return (delivered, frame)
    }

    func testProRes422And4444PlayThroughVideoToolboxPreservingColorAndAlpha() throws {
        let p = 32, pw = p * grays.count, ph = p * 2
        let url422 = try writeProResClip(.proRes422, alpha: 1, patchSize: p)
        defer { try? FileManager.default.removeItem(at: url422) }
        for hardware in [true, false] {
            let (buffer, frame) = try decodeProRes(url422, hardware: hardware)
            XCTAssertTrue(frame.hardwareAccelerated); XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
            XCTAssertEqual(frame.colorMatrix, 2); XCTAssertEqual(frame.colorPrimaries, 1); XCTAssertEqual(frame.transferFunction, 1); XCTAssertEqual(frame.pts, 0)
            let bytes = renderPixels(CIImage(cvPixelBuffer: buffer), width: pw, height: ph)
            assertGrays(bytes, patchSize: p, tolerance: 2, "422 hardware \(hardware)")
            XCTAssertLessThanOrEqual(abs(sample(bytes, column: 0, row: 1, channel: 0, patchSize: p) - 191), 2)
        }
        let (_, sought) = try decodeProRes(url422, hardware: true, seekSeconds: 1)
        XCTAssertEqual(CMTime(value: sought.pts, timescale: sought.timescale).seconds, 1, accuracy: 0.05)

        let url4444 = try writeProResClip(.proRes4444, alpha: 0.5, patchSize: p)
        defer { try? FileManager.default.removeItem(at: url4444) }
        let (buffer4444, frame4444) = try decodeProRes(url4444, hardware: true)
        XCTAssertTrue(frame4444.hardwareAccelerated); XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer4444), kCVPixelFormatType_32BGRA)
        let bytes4444 = renderPixels(CIImage(cvPixelBuffer: buffer4444), width: pw, height: ph)
        assertGrays(bytes4444, patchSize: p, tolerance: 2, "4444")
        XCTAssertLessThanOrEqual(abs(sample(bytes4444, column: 0, row: 1, channel: 3, patchSize: p) - 128), 2)
        if #available(macOS 10.15, *) {
            XCTAssertEqual(CVBufferGetAttachment(buffer4444, kCVImageBufferAlphaChannelModeKey, nil)?.takeUnretainedValue() as? String, kCVImageBufferAlphaChannelMode_StraightAlpha as String)
        }
    }

    func testSoftwareVP9PreservesPackedBytesDespiteTheARGBLabel() throws {
        let buffer = try makePixelBuffer(width: 16, height: 8, format: kCVPixelFormatType_32ARGB, surfaceBacked: false)
        let bounds = CGRect(x: 0, y: 0, width: 16, height: 8)
        let image = CIImage(color: CIColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 0.5))
        raw.render(image.cropped(to: bounds), to: buffer, bounds: bounds, colorSpace: nil)
        XCTAssertNil(MediaDecodePixels.webm(buffer, width: 8, height: 4, bytesPerRow: 48, unpremultiply: false))
        for unpremultiply in [false, true] {
            let pixels = try XCTUnwrap(MediaDecodePixels.webm(buffer, width: 8, height: 4, bytesPerRow: 48, unpremultiply: unpremultiply, softwareVP9: true))
            XCTAssertEqual(pixels.count, 48 * 4)
            for row in 0 ..< 4 {
                for (offset, value) in [128, 26, 51, 102].enumerated() {
                    XCTAssertEqual(Int(pixels[48 * row + offset]), value, accuracy: 1)
                }
                XCTAssertEqual(pixels[(48 * row + 32) ..< (48 * row + 48)], Data(repeating: 0, count: 16))
            }
        }
    }

    func testWebMPixelsPreserveFullRangeLumaAndOpaqueAndAlphaBGRA() throws {
        let w = 16, h = 16, rowBytes = w * 4
        func renderColor(_ format: OSType, _ color: CIColor, matrix: CFString? = kCVImageBufferYCbCrMatrix_ITU_R_601_4) throws -> CVPixelBuffer {
            let buf = try makePixelBuffer(width: w, height: h, format: format)
            if let matrix { CVBufferSetAttachment(buf, kCVImageBufferYCbCrMatrixKey, matrix, .shouldPropagate) }
            raw.render(CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: w, height: h)), to: buf, bounds: CGRect(x: 0, y: 0, width: w, height: h), colorSpace: nil)
            return buf
        }
        let dark = try XCTUnwrap(MediaDecodePixels.webm(try renderColor(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, CIColor(red: 0.04, green: 0.04, blue: 0.04, alpha: 1)), width: w, height: h, bytesPerRow: rowBytes, unpremultiply: false))
        let bright = try XCTUnwrap(MediaDecodePixels.webm(try renderColor(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, CIColor(red: 0.94, green: 0.94, blue: 0.94, alpha: 1)), width: w, height: h, bytesPerRow: rowBytes, unpremultiply: false))
        XCTAssertEqual(Int(dark[0]), 10, accuracy: 3); XCTAssertEqual(Int(bright[0]), 240, accuracy: 3); XCTAssertEqual(dark[3], 255); XCTAssertEqual(bright[3], 255)

        let opaque = try renderColor(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, CIColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        let opaquePremul = try XCTUnwrap(MediaDecodePixels.webm(opaque, width: w, height: h, bytesPerRow: rowBytes, unpremultiply: false))
        let opaqueUnpremul = try XCTUnwrap(MediaDecodePixels.webm(opaque, width: w, height: h, bytesPerRow: rowBytes, unpremultiply: true))
        XCTAssertEqual(opaquePremul, opaqueUnpremul)
        XCTAssertEqual(Int(opaquePremul[0]), 204, accuracy: 6); XCTAssertEqual(Int(opaquePremul[1]), 102, accuracy: 6); XCTAssertEqual(Int(opaquePremul[2]), 51, accuracy: 6); XCTAssertEqual(opaquePremul[3], 255)

        let alpha = try renderColor(MediaDecodePixels.alphaPlanarFormat, CIColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 0.5), matrix: nil)
        let alphaPremul = try XCTUnwrap(MediaDecodePixels.webm(alpha, width: w, height: h, bytesPerRow: rowBytes, unpremultiply: false))
        let alphaUnpremul = try XCTUnwrap(MediaDecodePixels.webm(alpha, width: w, height: h, bytesPerRow: rowBytes, unpremultiply: true))
        XCTAssertEqual(alphaPremul.count, rowBytes * h); XCTAssertEqual(alphaUnpremul.count, rowBytes * h); XCTAssertEqual(alphaPremul[3], alphaUnpremul[3])
    }

    func testGeometryTransformsAlphaPlanarAndInvalidTransforms() throws {
        let pictures = Platform.current.pictures, red = pictures.color(PlatformColor(red: 1, green: 0, blue: 0, alpha: 1)), blue = pictures.color(PlatformColor(red: 0, green: 0, blue: 1, alpha: 1))
        let rect20x10 = red.cropped(to: CGRect(x: 0, y: 0, width: 20, height: 10))
        let reflected = try XCTUnwrap(transformInfo([-1, 0, 0, 1, 20, 0]))
        XCTAssertEqual(reflected.displayTransform.a, -1); XCTAssertEqual(reflected.displayTransform.d, 1)
        XCTAssertEqual(MediaDecodeImages.preparedImage(rect20x10, info: reflected, maximumSize: CGSize(width: 100, height: 100))?.extent, CGRect(x: 0, y: 0, width: 20, height: 10))

        let rotated = try XCTUnwrap(transformInfo([0, -1, -1, 0, 10, 20]))
        XCTAssertEqual(rotated.displayTransform.b, -1); XCTAssertEqual(rotated.displayTransform.c, -1)
        XCTAssertEqual(MediaDecodeImages.preparedImage(rect20x10, info: rotated, maximumSize: CGSize(width: 100, height: 100))?.extent, CGRect(x: 0, y: 0, width: 10, height: 20))

        let pair = red.cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1)).composited(over: blue.cropped(to: CGRect(x: 1, y: 0, width: 1, height: 1)))
        let flipped = try XCTUnwrap(MediaDecodeImages.preparedImage(pair, info: try XCTUnwrap(transformInfo([-1, 0, 0, 1, 2, 0])), maximumSize: CGSize(width: 2, height: 1)))
        func pixels(_ picture: PlatformPicture) throws -> [UInt8] { renderPixels(CIImage(cgImage: try XCTUnwrap(pictures.renderer(managesColor: true).image(picture, in: picture.extent)?.cgImage)), width: 2, height: 1) }
        if try pixels(pair) == [255, 0, 0, 255, 0, 0, 255, 255] {
            XCTAssertEqual(try pixels(flipped), [0, 0, 255, 255, 255, 0, 0, 255])
        }

        let alphaBuf = try makePixelBuffer(width: 100, height: 100, format: MediaDecodePixels.alphaPlanarFormat)
        let alphaImg = try XCTUnwrap(MediaDecodeImages.image(MediaDecodeVideoFrame(pixelBuffer: alphaBuf, pts: .zero, duration: .zero), info: try XCTUnwrap(transformInfo([1, 0, 0, 1, 0, 0])), maximumSize: CGSize(width: 40, height: 40))?.cgImage)
        XCTAssertEqual(alphaImg.width, 40); XCTAssertEqual(alphaImg.height, 40)
        XCTAssertFalse([CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(alphaImg.alphaInfo))
        let alphaPixels = renderPixels(CIImage(cgImage: alphaImg), width: 40, height: 40)
        XCTAssertEqual(stride(from: 3, to: alphaPixels.count, by: 4).map { alphaPixels[$0] }.max(), 0)

        for bad in [[0.0, 0, 0, 0, 0, 0], [.infinity, 0, 0, 1, 0, 0], [1, 0, 0, .nan, 0, 0]] { XCTAssertNil(transformInfo(bad)) }
    }
}
