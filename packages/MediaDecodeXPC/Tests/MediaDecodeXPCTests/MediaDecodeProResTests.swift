import XCTest
import AVFoundation
import CoreImage
import CoreVideo
import MediaDecodeFFmpeg
@testable import MediaDecodeXPC

final class MediaDecodeProResTests: XCTestCase {
    private let grays: [CGFloat] = [0, 0.099, 0.25, 0.5, 0.75, 1]
    private let patch = 32
    private var width: Int { patch * grays.count }
    private var height: Int { patch * 2 }
    private let managed = CIContext(options: [.useSoftwareRenderer: true])
    private let raw = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .useSoftwareRenderer: true])
    private let tags: [CFString: CFString] = [kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2, kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2, kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2]

    private func source(alpha: CGFloat) -> CIImage {
        var image = CIImage.empty()
        for (index, value) in grays.enumerated() {
            image = CIImage(color: CIColor(red: value, green: value, blue: value)).cropped(to: CGRect(x: index * patch, y: patch, width: patch, height: patch)).composited(over: image)
        }
        let translucent = CIImage(color: CIColor(red: 0.75 * alpha, green: 0, blue: 0, alpha: alpha)).cropped(to: CGRect(x: 0, y: 0, width: width, height: patch))
        return image.composited(over: translucent)
    }

    private func clip(_ codec: AVVideoCodecType, alpha: CGFloat) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let properties = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: codec, AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoColorPropertiesKey: properties])
        guard writer.canAdd(input) else { throw XCTSkip("\(codec.rawValue) encoding unavailable") }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw XCTSkip("\(codec.rawValue) encoding unavailable") }
        writer.startSession(atSourceTime: .zero)
        var storage: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &storage), kCVReturnSuccess)
        let frame = try XCTUnwrap(storage)
        raw.render(source(alpha: alpha), to: frame, bounds: CGRect(x: 0, y: 0, width: width, height: height), colorSpace: nil)
        for (key, value) in tags { CVBufferSetAttachment(frame, key, value, .shouldPropagate) }
        CVBufferSetAttachment(frame, kCVImageBufferCGColorSpaceKey, CVImageBufferCreateColorSpaceFromAttachments(tags as CFDictionary)!.takeRetainedValue(), .shouldPropagate)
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

    private func decode(_ url: URL, hardware: Bool, seekSeconds: Double? = nil) throws -> (CVPixelBuffer, MDDecodedFrame) {
        let file = try FileHandle(forReadingFrom: url)
        defer { file.closeFile() }
        let decoder = try XCTUnwrap(MDDecoderOpen(file.fileDescriptor, true, hardware))
        defer { MDDecoderClose(decoder) }
        if let seekSeconds { XCTAssertTrue(MDDecoderSeek(decoder, Int64(seekSeconds * 600), 600)) }
        var frame = MDDecodedFrame()
        XCTAssertTrue(MDDecoderRead(decoder, &frame) == MDDecodeFrame)
        defer { MDDecodedFrameRelease(&frame) }
        let decoded = try XCTUnwrap(frame.pixelBuffer?.takeUnretainedValue())
        let surface = try XCTUnwrap(CVPixelBufferGetIOSurface(decoded)?.takeUnretainedValue())
        let delivered = try XCTUnwrap(MediaDecodeLimits.pixelBuffer(surface))
        XCTAssertTrue(MediaDecodeVideoColor.attach(matrix: Int64(frame.colorMatrix), primaries: Int64(frame.colorPrimaries), transfer: Int64(frame.transferFunction), chromaLeft: frame.hardwareAccelerated, to: delivered))
        return (delivered, frame)
    }

    private func pixels(_ buffer: CVPixelBuffer) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        managed.render(CIImage(cvPixelBuffer: buffer), toBitmap: &bytes, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return bytes
    }

    private func value(_ bytes: [UInt8], column: Int, row: Int, channel: Int) -> Int {
        Int(bytes[((row * patch + patch / 2) * width + column * patch + patch / 2) * 4 + channel])
    }

    private func assertGrays(_ bytes: [UInt8], _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        for (index, gray) in grays.enumerated() {
            let expected = Int((gray * 255).rounded())
            for channel in 0 ..< 3 {
                let actual = value(bytes, column: index, row: 0, channel: channel)
                XCTAssertLessThanOrEqual(abs(actual - expected), 2, "\(label) gray \(gray) channel \(channel): \(actual) vs \(expected)", file: file, line: line)
            }
        }
    }

    func testProRes422PlaysThroughVideoToolboxWithTheSourceValues() throws {
        let url = try clip(.proRes422, alpha: 1)
        defer { try? FileManager.default.removeItem(at: url) }
        for hardware in [true, false] {
            let (buffer, frame) = try decode(url, hardware: hardware)
            XCTAssertTrue(frame.hardwareAccelerated)
            XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
            XCTAssertEqual(frame.colorMatrix, 2)
            XCTAssertEqual(frame.colorPrimaries, 1)
            XCTAssertEqual(frame.transferFunction, 1)
            XCTAssertEqual(frame.pts, 0)
            let bytes = pixels(buffer)
            assertGrays(bytes, "422 hardware \(hardware)")
            XCTAssertLessThanOrEqual(abs(value(bytes, column: 0, row: 1, channel: 0) - 191), 2)
        }
        let (_, sought) = try decode(url, hardware: true, seekSeconds: 1)
        XCTAssertEqual(CMTime(value: sought.pts, timescale: sought.timescale).seconds, 1, accuracy: 0.05)
    }

    func testProRes4444KeepsItsAlpha() throws {
        let url = try clip(.proRes4444, alpha: 0.5)
        defer { try? FileManager.default.removeItem(at: url) }
        let (buffer, frame) = try decode(url, hardware: true)
        XCTAssertTrue(frame.hardwareAccelerated)
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_32BGRA)
        let bytes = pixels(buffer)
        assertGrays(bytes, "4444")
        XCTAssertLessThanOrEqual(abs(value(bytes, column: 0, row: 1, channel: 3) - 128), 2)
        if #available(macOS 10.15, *) {
            XCTAssertEqual(CVBufferGetAttachment(buffer, kCVImageBufferAlphaChannelModeKey, nil)?.takeUnretainedValue() as? String, kCVImageBufferAlphaChannelMode_StraightAlpha as String)
        }
    }
}
