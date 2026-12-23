import AppKit
import AVFoundation
import ImageDecodeXPC
import ImageIO
import PlatformServices
import XCTest
@testable import TelegramMedia

final class TGGifConverterTests: XCTestCase {
    private var xpc: TestImageDecodeXPC!
    private var dir: URL!

    override func setUpWithError() throws {
        xpc = TestImageDecodeXPC()
        let root = ProcessInfo.processInfo.environment["GIF_TEST_SCRATCH"].map(URL.init(fileURLWithPath:)) ?? FileManager.default.temporaryDirectory
        dir = root.appendingPathComponent("gif-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { xpc?.invalidate(); xpc = nil; try FileManager.default.removeItem(at: dir) }

    private func bitmap(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGImage {
        makeSolidCGImage(width: 32, height: 32, red: r, green: g, blue: b, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo)
    }

    private func animatedGif() -> Data {
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, "com.compuserve.gif" as CFString, 3, nil)!
        for (img, d) in zip([bitmap(1, 0, 0), bitmap(0, 1, 0), bitmap(0, 0, 1)], [0.08, 0.15, 0.4]) {
            CGImageDestinationAddImage(dest, img, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: d]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private func requireH264Encoder() throws {
        let writer = try AVAssetWriter(outputURL: dir.appendingPathComponent("probe.mp4"), fileType: .mp4)
        writer.add(AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 32, AVVideoHeightKey: 32]))
        let ok = writer.startWriting(); let err = writer.error as NSError?; writer.cancelWriting()
        if !ok, err?.domain == AVFoundationErrorDomain, err?.code == AVError.encoderNotFound.rawValue { throw XCTSkip("H.264 encoder unavailable: \(err!)") }
        XCTAssertTrue(ok, "\(String(describing: err))")
    }

    private func runOffMain(timeout: TimeInterval = 20, _ work: @escaping (@escaping () -> Void) -> Void) {
        let done = expectation(description: "async"); DispatchQueue.global().async { work { done.fulfill() } }; wait(for: [done], timeout: timeout)
    }

    private func expectConvertFails(count: UInt, size: CGSize = CGSize(width: 32, height: 32), name: String, timeout: TimeInterval = 20, provider: @escaping (UInt) -> TGGifConverterFrame?) {
        let path = dir.appendingPathComponent(name).path
        runOffMain(timeout: timeout) { done in
            TGGifConverter.convertFrames(count: count, size: size, exportPath: path, frameProvider: provider, completionHandler: { _ in XCTFail(); done() }, errorHandler: { done() }, cancelHandler: { false })
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testGIFFramesMainThreadGuardAndSessionCancellation() {
        let data = animatedGif()
        XCTAssertNil(IsolatedGifFrameSource(data, client: xpc.client))
        var mainFailed = false
        IsolatedGifConverter.convert(data, exportPath: dir.appendingPathComponent("main.mp4").path, client: xpc.client, completion: { _ in XCTFail() }, failure: { mainFailed = true }, isCancelled: { false })
        XCTAssertTrue(mainFailed)

        let refSource = CGImageSourceCreateWithData(data as CFData, nil)!
        let refs = (0 ..< 3).map { i -> Data in
            let ctx = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo)!
            ctx.interpolationQuality = .high; ctx.draw(CGImageSourceCreateImageAtIndex(refSource, i, nil)!, in: CGRect(x: 0, y: 0, width: 32, height: 32))
            return ctx.makeImage()!.dataProvider!.data! as Data
        }
        runOffMain(timeout: 15) { done in
            guard let src = IsolatedGifFrameSource(data, client: self.xpc.client) else { XCTFail(); return done() }
            XCTAssertEqual(src.size, CGSize(width: 32, height: 32)); XCTAssertEqual(src.frameCount, 3)
            XCTAssertNil(src.frame(at: -1)); XCTAssertNil(src.frame(at: 3))
            for (i, dur) in [0.08, 0.15, 0.4].enumerated() {
                guard let f = src.frame(at: i), let px = f.image.dataProvider?.data as Data? else { XCTFail(); continue }
                XCTAssertEqual(f.duration, dur, accuracy: 0.0001)
                for r in 0 ..< 32 { XCTAssertEqual(px.subdata(in: r * f.image.bytesPerRow ..< r * f.image.bytesPerRow + 128), refs[i].subdata(in: r * 128 ..< (r + 1) * 128)) }
                XCTAssertEqual([f.image.width, f.image.height], [32, 32])
            }
            var cancelled = false
            guard let ses = IsolatedGifFrameSource(data, client: self.xpc.client, isCancelled: { cancelled }) else { XCTFail(); return done() }
            XCTAssertNil(ses.frame(at: 1)); XCTAssertEqual(ses.decodedFrameCount, 0)
            XCTAssertNotNil(ses.frame(at: 0)); XCTAssertEqual(ses.decodedFrameCount, 1)
            cancelled = true; XCTAssertNil(ses.frame(at: 1))
            cancelled = false; ses.close(); XCTAssertNil(ses.frame(at: 1))
            done()
        }
    }

    func testAnimatedGifStreamsThroughXPCWithFrameTiming() throws {
        try requireH264Encoder()
        let data = animatedGif(), path = dir.appendingPathComponent("animated.mp4").path
        var ok = false
        runOffMain { done in
            IsolatedGifConverter.convert(data, exportPath: path, client: self.xpc.client, completion: { r in
                XCTAssertFalse(Thread.isMainThread); XCTAssertEqual(r, path); ok = true; done()
            }, failure: { done() }, isCancelled: { false })
        }
        XCTAssertTrue(ok)
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        XCTAssertEqual(track.naturalSize, CGSize(width: 32, height: 32))
        XCTAssertEqual(asset.duration.seconds, 0.63, accuracy: 1.0 / 600)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output); XCTAssertTrue(reader.startReading())
        var times: [Double] = [], colors: [[UInt8]] = []
        while let sample = output.copyNextSampleBuffer() {
            times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
            let px = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
            CVPixelBufferLockBaseAddress(px, .readOnly)
            colors.append(Array((try XCTUnwrap(lockedPixelBufferBytes(px))).prefix(3)))
            CVPixelBufferUnlockBaseAddress(px, .readOnly)
        }
        XCTAssertEqual(times.count, 3)
        for (a, e) in zip(times, [0.0, 0.08, 0.23]) { XCTAssertEqual(a, e, accuracy: 1.0 / 600) }
        XCTAssertEqual(colors.count, 3)
        if colors.count == 3 { XCTAssertGreaterThan(colors[0][2], 220); XCTAssertGreaterThan(colors[1][1], 220); XCTAssertGreaterThan(colors[2][0], 220) }
    }

    func testUnavailableMalformedAndDoSBoundsRejectWithoutOutput() {
        let unavailable = IsolatedTransport(helper: .imageDecode, backend: HeadlessIsolatedHelpers())
        for (i, entry) in [(animatedGif(), ImageDecodeClient { unavailable }), (Data("GIF89a".utf8), xpc.client), (Data(), xpc.client)].enumerated() {
            let path = dir.appendingPathComponent("failed-\(i).mp4").path
            runOffMain(timeout: 15) { done in
                IsolatedGifConverter.convert(entry.0, exportPath: path, client: entry.1, completion: { _ in XCTFail(); done() }, failure: { done() }, isCancelled: { false })
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        }
        for (count, size) in [(0 as UInt, CGSize(width: 32, height: 32)), (4097, CGSize(width: 32, height: 32)), (1, CGSize(width: CGFloat.nan, height: 32)), (1, CGSize(width: 8193, height: 32)), (1, CGSize(width: 8192, height: 8192))] {
            expectConvertFails(count: count, size: size, name: "invalid.mp4", timeout: 2) { _ in XCTFail("Unexpected pixel request"); return nil }
        }
    }

    func testCancellationInvalidDurationsMissingFrameAndPeakOneFrameMemory() throws {
        try requireH264Encoder()
        let img = bitmap(1, 0, 0), cancelPath = dir.appendingPathComponent("cancelled.mp4").path
        var indices: [UInt] = []
        runOffMain { done in
            var cancelled = false
            TGGifConverter.convertFrames(count: 100, size: CGSize(width: 32, height: 32), exportPath: cancelPath, frameProvider: { idx in
                indices.append(idx); if idx == 1 { cancelled = true }
                return TGGifConverterFrame(image: img, duration: 0.1)
            }, completionHandler: { _ in XCTFail() }, errorHandler: { XCTFail() }, cancelHandler: { cancelled })
            done()
        }
        XCTAssertEqual(indices, [0, 1]); XCTAssertFalse(FileManager.default.fileExists(atPath: cancelPath))

        for d in [Double.nan, -1, 656] { expectConvertFails(count: 1, name: "dur-\(d).mp4") { _ in TGGifConverterFrame(image: img, duration: d) } }
        expectConvertFails(count: 3, name: "missing.mp4") { $0 == 0 ? TGGifConverterFrame(image: img, duration: 0.1) : nil }

        let streamedPath = dir.appendingPathComponent("streamed.mp4").path
        var live = 0, peak = 0, count = 0
        runOffMain { done in
            TGGifConverter.convertFrames(count: 120, size: CGSize(width: 32, height: 32), exportPath: streamedPath, frameProvider: { _ in
                count += 1; live += 1; peak = max(peak, live)
                return TrackedFrame(image: img, duration: 0.02, released: { live -= 1 })
            }, completionHandler: { _ in done() }, errorHandler: { XCTFail(); done() }, cancelHandler: { false })
        }
        XCTAssertEqual([count, live, peak], [120, 0, 1])
    }
}

private final class TrackedFrame: TGGifConverterFrame {
    let released: () -> Void
    init(image: CGImage, duration: Double, released: @escaping () -> Void) { self.released = released; super.init(image: image, duration: duration) }
    deinit { released() }
}
