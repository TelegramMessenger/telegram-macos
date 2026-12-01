import XCTest
import AppKit
import AVFoundation
import ImageIO
import ImageDecodeXPC
import ImageDecodeServer
import TGGifConverter
@testable import TGGifConverterXPC

final class TGGifConverterTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: ImageDecodeService!
    private var client: ImageDecodeClient!
    private var directory: URL!

    override func setUpWithError() throws {
        service = ImageDecodeService()
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
        let root = ProcessInfo.processInfo.environment["GIF_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        directory = root.appendingPathComponent("gif-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        client = nil
        service.invalidateAll()
        listener.invalidate()
        service = nil
        listener = nil
        try FileManager.default.removeItem(at: directory)
    }

    private func bitmap(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, side: Int = 32) -> CGImage {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo)!
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()!
    }

    private func animatedGif() -> Data {
        let result = NSMutableData()
        let destination = CGImageDestinationCreateWithData(result, "com.compuserve.gif" as CFString, 3, nil)!
        for (image, duration) in zip([bitmap(1, 0, 0), bitmap(0, 1, 0), bitmap(0, 0, 1)], [0.08, 0.15, 0.4]) {
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: duration]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return result as Data
    }

    private func requireH264Encoder() throws {
        let path = directory.appendingPathComponent("encoder-probe.mp4")
        let writer = try AVAssetWriter(outputURL: path, fileType: .mp4)
        writer.add(AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 32, AVVideoHeightKey: 32]))
        let started = writer.startWriting()
        let error = writer.error as NSError?
        writer.cancelWriting()
        if !started, error?.domain == AVFoundationErrorDomain, error?.code == AVError.encoderNotFound.rawValue {
            throw XCTSkip("The H.264 encoder is unavailable in this environment: \(error!)")
        }
        XCTAssertTrue(started, "\(String(describing: error))")
    }

    func testGIFFramesAndDurationsComeFromXPC() {
        let data = animatedGif()
        let referenceSource = CGImageSourceCreateWithData(data as CFData, nil)!
        let references = (0 ..< 3).map { index -> Data in
            let image = CGImageSourceCreateImageAtIndex(referenceSource, index, nil)!
            let context = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo)!
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32))
            return context.makeImage()!.dataProvider!.data! as Data
        }
        let done = expectation(description: "decoded GIF")
        DispatchQueue.global().async {
            guard let source = IsolatedGifFrameSource(data, client: self.client) else {
                XCTFail("Missing GIF source")
                done.fulfill()
                return
            }
            XCTAssertEqual(source.size, CGSize(width: 32, height: 32))
            XCTAssertEqual(source.frameCount, 3)
            XCTAssertNil(source.frame(at: -1))
            XCTAssertNil(source.frame(at: 3))
            for (index, expectedDuration) in [0.08, 0.15, 0.4].enumerated() {
                guard let frame = source.frame(at: index), let pixels = frame.image.dataProvider?.data as Data? else {
                    XCTFail("Missing GIF frame")
                    continue
                }
                XCTAssertEqual(frame.duration, expectedDuration, accuracy: 0.0001)
                for row in 0 ..< 32 {
                    XCTAssertEqual(pixels.subdata(in: row * frame.image.bytesPerRow ..< row * frame.image.bytesPerRow + 128), references[index].subdata(in: row * 128 ..< (row + 1) * 128))
                }
                XCTAssertEqual(frame.image.width, 32)
                XCTAssertEqual(frame.image.height, 32)
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
    }

    func testMainThreadRefusesColdGIFParsing() {
        let data = animatedGif()
        XCTAssertNil(IsolatedGifFrameSource(data, client: client))
        var failed = false
        IsolatedGifConverter.convert(data, exportPath: directory.appendingPathComponent("main.mp4").path, client: client, completion: { _ in XCTFail("Unexpected output") }, failure: { failed = true }, isCancelled: { false })
        XCTAssertTrue(failed)
    }

    func testGIFSessionStopsOnCancellationOrClose() {
        let data = animatedGif()
        let done = expectation(description: "cancelled source")
        DispatchQueue.global().async {
            var cancelled = false
            guard let source = IsolatedGifFrameSource(data, client: self.client, isCancelled: { cancelled }) else {
                XCTFail("Missing GIF source")
                done.fulfill()
                return
            }
            XCTAssertNil(source.frame(at: 1))
            XCTAssertEqual(source.decodedFrameCount, 0)
            XCTAssertNotNil(source.frame(at: 0))
            XCTAssertEqual(source.decodedFrameCount, 1)
            cancelled = true
            XCTAssertNil(source.frame(at: 1))
            cancelled = false
            source.close()
            XCTAssertNil(source.frame(at: 1))
            done.fulfill()
        }
        wait(for: [done], timeout: 15)
    }

    func testAnimatedGifStreamsThroughXPCWithFrameTiming() throws {
        try requireH264Encoder()
        let data = animatedGif()
        let path = directory.appendingPathComponent("animated.mp4").path
        let done = expectation(description: "converted")
        var success = false
        DispatchQueue.global().async {
            IsolatedGifConverter.convert(data, exportPath: path, client: self.client, completion: { result in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(result, path)
                success = true
                done.fulfill()
            }, failure: { done.fulfill() }, isCancelled: { false })
        }
        wait(for: [done], timeout: 20)
        XCTAssertTrue(success)
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let track = try XCTUnwrap(asset.tracks(withMediaType: .video).first)
        XCTAssertEqual(track.naturalSize, CGSize(width: 32, height: 32))
        XCTAssertEqual(asset.duration.seconds, 0.63, accuracy: 1.0 / 600)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var times: [Double] = []
        var colors: [[UInt8]] = []
        while let sample = output.copyNextSampleBuffer() {
            times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
            let pixels = try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
            CVPixelBufferLockBaseAddress(pixels, .readOnly)
            let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels)).assumingMemoryBound(to: UInt8.self)
            colors.append([base[0], base[1], base[2]])
            CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
        }
        XCTAssertEqual(times.count, 3)
        for (actual, expected) in zip(times, [0.0, 0.08, 0.23]) { XCTAssertEqual(actual, expected, accuracy: 1.0 / 600) }
        XCTAssertEqual(colors.count, 3)
        if colors.count == 3 {
            XCTAssertGreaterThan(colors[0][2], 220)
            XCTAssertGreaterThan(colors[1][1], 220)
            XCTAssertGreaterThan(colors[2][0], 220)
        }
    }

    func testUnavailableAndMalformedInputFailWithoutOutput() {
        let cases: [(Data, ImageDecodeClient)] = [(animatedGif(), ImageDecodeClient { nil }), (Data("GIF89a".utf8), client), (Data(), client)]
        for (index, entry) in cases.enumerated() {
            let path = directory.appendingPathComponent("failed-\(index).mp4").path
            let done = expectation(description: "failed")
            DispatchQueue.global().async {
                IsolatedGifConverter.convert(entry.0, exportPath: path, client: entry.1, completion: { _ in XCTFail("Unexpected output"); done.fulfill() }, failure: { done.fulfill() }, isCancelled: { false })
            }
            wait(for: [done], timeout: 15)
            XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        }
    }

    func testBoundsRejectBeforeRequestingPixels() {
        for (count, size) in [(0, CGSize(width: 32, height: 32)), (4097, CGSize(width: 32, height: 32)), (1, CGSize(width: CGFloat.nan, height: 32)), (1, CGSize(width: 8193, height: 32)), (1, CGSize(width: 8192, height: 8192))] {
            let done = expectation(description: "bounded")
            DispatchQueue.global().async {
                TGGifConverter.convertFrames(count: UInt(count), size: size, exportPath: self.directory.appendingPathComponent("invalid.mp4").path, frameProvider: { _ in XCTFail("Unexpected pixel request"); return nil }, completionHandler: { _ in XCTFail("Unexpected output"); done.fulfill() }, errorHandler: { done.fulfill() }, cancelHandler: { false })
            }
            wait(for: [done], timeout: 2)
        }
    }

    func testCancellationStopsFramesAndRemovesPartialOutput() throws {
        try requireH264Encoder()
        let done = expectation(description: "cancelled")
        let image = bitmap(1, 0, 0)
        let path = directory.appendingPathComponent("cancelled.mp4").path
        var indices: [UInt] = []
        DispatchQueue.global().async {
            var cancelled = false
            TGGifConverter.convertFrames(count: 100, size: CGSize(width: 32, height: 32), exportPath: path, frameProvider: { index in
                indices.append(index)
                if index == 1 { cancelled = true }
                return TGGifConverterFrame(image: image, duration: 0.1)
            }, completionHandler: { _ in XCTFail("Unexpected completion") }, errorHandler: { XCTFail("Unexpected error") }, cancelHandler: { cancelled })
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
        XCTAssertEqual(indices, [0, 1])
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testMissingFrameAndInvalidDurationFailAndRemovePartialOutput() throws {
        try requireH264Encoder()
        let image = bitmap(1, 0, 0)
        for duration in [Double.nan, -1, 656] {
            let path = directory.appendingPathComponent("duration-\(duration).mp4").path
            let done = expectation(description: "invalid duration")
            DispatchQueue.global().async {
                TGGifConverter.convertFrames(count: 1, size: CGSize(width: 32, height: 32), exportPath: path, frameProvider: { _ in TGGifConverterFrame(image: image, duration: duration) }, completionHandler: { _ in XCTFail("Unexpected output"); done.fulfill() }, errorHandler: { done.fulfill() }, cancelHandler: { false })
            }
            wait(for: [done], timeout: 20)
            XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        }
        let path = directory.appendingPathComponent("missing.mp4").path
        let done = expectation(description: "missing frame")
        DispatchQueue.global().async {
            TGGifConverter.convertFrames(count: 3, size: CGSize(width: 32, height: 32), exportPath: path, frameProvider: { index in index == 0 ? TGGifConverterFrame(image: image, duration: 0.1) : nil }, completionHandler: { _ in XCTFail("Unexpected output"); done.fulfill() }, errorHandler: { done.fulfill() }, cancelHandler: { false })
        }
        wait(for: [done], timeout: 20)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testLongConversionReleasesEachFrameBeforeNextRequest() throws {
        try requireH264Encoder()
        let path = directory.appendingPathComponent("streamed.mp4").path
        let image = bitmap(1, 0, 0)
        let done = expectation(description: "streamed")
        var live = 0
        var peak = 0
        var count = 0
        DispatchQueue.global().async {
            TGGifConverter.convertFrames(count: 120, size: CGSize(width: 32, height: 32), exportPath: path, frameProvider: { _ in
                count += 1
                live += 1
                peak = max(peak, live)
                return TrackedFrame(image: image, duration: 0.02, released: { live -= 1 })
            }, completionHandler: { _ in done.fulfill() }, errorHandler: { XCTFail("Unexpected error"); done.fulfill() }, cancelHandler: { false })
        }
        wait(for: [done], timeout: 20)
        XCTAssertEqual(count, 120)
        XCTAssertEqual(live, 0)
        XCTAssertEqual(peak, 1)
    }
}

private final class TrackedFrame: TGGifConverterFrame {
    let released: () -> Void

    init(image: CGImage, duration: Double, released: @escaping () -> Void) {
        self.released = released
        super.init(image: image, duration: duration)
    }

    deinit { released() }
}
