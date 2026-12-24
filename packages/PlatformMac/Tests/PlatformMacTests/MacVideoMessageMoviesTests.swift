import AVFoundation
@testable import PlatformMac
import XCTest

private final class TrackedPreviewLayer: AVCaptureVideoPreviewLayer {
    var onDeinit: ((Bool) -> Void)?

    deinit {
        onDeinit?(Thread.isMainThread)
    }
}

final class MacVideoMessageMoviesTests: XCTestCase {
    func testPreviewLayerStaysAliveWhileStopIsQueuedAndIsReleasedOnMain() {
        let queue = DispatchQueue(label: "org.telegram.MacVideoMessageCaptureStopTest")
        let capture = MacVideoMessageCapture(queue: queue) { _ in }
        let queueBlocked = DispatchSemaphore(value: 0)
        let releaseQueue = DispatchSemaphore(value: 0)
        queue.async {
            queueBlocked.signal()
            releaseQueue.wait()
        }
        XCTAssertEqual(queueBlocked.wait(timeout: .now() + 5), .success)

        var deinitOnMain: Bool?
        weak var weakLayer: AVCaptureVideoPreviewLayer?
        autoreleasepool {
            let layer = TrackedPreviewLayer()
            layer.onDeinit = { deinitOnMain = $0 }
            layer.session = capture.nativeSession as? AVCaptureSession
            weakLayer = layer
            capture.stopCapture(keepingAlive: layer)
        }

        XCTAssertNotNil(weakLayer)
        releaseQueue.signal()

        let drained = expectation(description: "stop drained")
        queue.async {
            DispatchQueue.main.async {
                drained.fulfill()
            }
        }
        wait(for: [drained], timeout: 5)
        XCTAssertNil(weakLayer)
        XCTAssertEqual(deinitOnMain, true)
    }

    func testMessageTracksAndEmptySegment() throws {
        let movies = try XCTUnwrap(MacPlatform().videoMessageMovies)
        let audioSettings = movies.audioSettings(bitrate: 32)
        let videoSettings = movies.videoSettings(bitrate: 1000)
        XCTAssertEqual(audioSettings[AVEncoderBitRateKey] as? Int, 32000)
        XCTAssertEqual(audioSettings[AVNumberOfChannelsKey] as? Int, 1)
        let compression = try XCTUnwrap(videoSettings[AVVideoCompressionPropertiesKey] as? [String: Any])
        XCTAssertEqual(compression[AVVideoAverageBitRateKey] as? Int, 1000000)
        let video = try MacStoryCameraRecorderTests.makeVideoSampleBuffer()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("caf")
        defer { try? FileManager.default.removeItem(at: file) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4410))
        buffer.frameLength = 4410
        try AVAudioFile(forWriting: file, settings: format.settings).write(from: buffer)
        let samples = try MacAACEncoderTests.readSampleBuffers(url: file, int16: true)
        let first = try XCTUnwrap(samples.first)
        for empty in [false, true] {
            let url = file.deletingPathExtension().appendingPathExtension("mp4")
            defer { try? FileManager.default.removeItem(at: url) }
            let prepared = expectation(description: "prepared")
            let finished = expectation(description: "finished")
            let writer = movies.writer(url: url, callbackQueue: .main) { event in
                XCTAssertTrue(Thread.isMainThread)
                switch event {
                case .prepared: prepared.fulfill()
                case .finished: finished.fulfill()
                case let .failed(error): XCTFail(String(describing: error))
                }
            }
            writer.prepare(videoFormat: CMSampleBufferGetFormatDescription(video), transform: CGAffineTransform.identity, videoSettings: videoSettings, audioFormat: CMSampleBufferGetFormatDescription(first), audioSettings: audioSettings)
            wait(for: [prepared], timeout: 5)
            writer.append(audio: first)
            if !empty {
                writer.append(pixelBuffer: try XCTUnwrap(CMSampleBufferGetImageBuffer(video)), presentationTime: CMTime.zero)
                try XCTUnwrap(writer as? MacVideoMessageWriter).queue.sync {}
                for sample in samples { writer.append(audio: sample) }
            }
            writer.finish()
            wait(for: [finished], timeout: 5)
            if empty {
                XCTAssertTrue(writer.duration.isNaN)
                XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            } else {
                XCTAssertEqual(writer.duration, 0.1, accuracy: 0.001)
                let movie = AVURLAsset(url: url)
                let track = try XCTUnwrap(movie.tracks(withMediaType: .video).first)
                XCTAssertEqual(Int(track.naturalSize.width), videoSettings[AVVideoWidthKey] as? Int)
                XCTAssertEqual(movie.tracks(withMediaType: .audio).count, 1)
            }
        }
    }
}
