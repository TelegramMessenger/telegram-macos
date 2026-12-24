import AVFoundation
import PlatformServices
@testable import PlatformMac
import XCTest

final class MacVideoMessageCaptureTests: XCTestCase {
    final class SyntheticCamera: MacVideoMessageSource {
        let preview: AnyObject = CALayer()
        var send: ((MacVideoMessageSample) -> Void)?
        var stops = 0
        var refusal: PlatformCameraFailure?

        func start(_ receive: @escaping (MacVideoMessageSample) -> Void) {
            send = receive
            if let refusal { receive(.failed(refusal)) }
        }

        func stop() { stops += 1 }
    }

    private let queue = DispatchQueue(label: "capture-tests")
    private var events: [PlatformVideoMessageEvent] = []

    private func makeCapture(_ camera: SyntheticCamera) -> MacVideoMessageCapture {
        MacVideoMessageCapture(source: camera, settings: (MacVideoMessageMovies.videoSettings(kilobits: 1000), MacVideoMessageMovies.audioSettings(kilobits: 64)), queue: queue,
                               decoration: { nil }, notify: { [unowned self] in events.append($0) })
    }

    private func waitFor(_ event: @escaping (PlatformVideoMessageEvent) -> Bool, line: UInt = #line) {
        let deadline = Date(timeIntervalSinceNow: 20)
        while !queue.sync(execute: { events.contains(where: event) }) {
            guard Date() < deadline else { return XCTFail("no event in \(events)", line: line) }
            usleep(2000)
        }
    }

    private static func frame(at time: CMTime, white: Bool) throws -> CMSampleBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 500, 500, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &buffer)
        let picture = try XCTUnwrap(buffer)
        CIContext().render(CIImage(color: white ? .white : .black).cropped(to: CGRect(x: 0, y: 0, width: 500, height: 500)), to: picture)
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: picture, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid), sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: picture, formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &sample)
        return try XCTUnwrap(sample)
    }

    private static func sound(seconds: Double, clickAt click: Double) throws -> [CMSampleBuffer] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)), count = Int(seconds * 44100)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))), samples = try XCTUnwrap(buffer.floatChannelData?[0])
        buffer.frameLength = AVAudioFrameCount(count)
        for index in 0 ..< count { samples[index] = Double(index) / 44100 >= click ? 0.8 * sin(Float(index) * 0.1) : 0 }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return try MacAACEncoderTests.readSampleBuffers(url: url, int16: true)
    }

    func testTheMovieHasTheOldFormatAndItsSoundFollowsThePicture() throws {
        let camera = SyntheticCamera(), capture = makeCapture(camera), url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let sounds = try Self.sound(seconds: 2, clickAt: 1), first = try XCTUnwrap(sounds.first)
        let frames = try (0 ..< 60).map { try Self.frame(at: CMTime(value: CMTimeValue($0), timescale: 30), white: $0 >= 30) }
        queue.sync {
            capture.start()
            for _ in 0 ..< 10 { camera.send?(.video(frames[0])) }
            camera.send?(.audio(first, 0))
            XCTAssertEqual(events, [])
            camera.send?(.video(frames[0]))
            XCTAssertEqual(events, [.ready])
            capture.begin(url.path)
        }
        waitFor { $0 == .prepared }
        queue.sync { camera.send?(.video(frames[0])) }
        usleep(200_000)
        var waiting = sounds[...]
        for frame in frames.dropFirst() {
            let time = CMSampleBufferGetPresentationTimeStamp(frame)
            queue.sync {
                camera.send?(.video(frame))
                while let next = waiting.first, CMSampleBufferGetPresentationTimeStamp(next) <= time { camera.send?(.audio(waiting.removeFirst(), 0.5)) }
            }
            usleep(15000)
        }
        queue.sync {
            waiting.forEach { camera.send?(.audio($0, 0.5)) }
            capture.end()
        }
        waitFor { if case .ended = $0 { return true } else { return false } }
        queue.sync {
            XCTAssertEqual(events.filter { if case .thumbnail = $0 { return true } else { return false } }.count, 1)
            guard case let .ended(seconds)? = events.last else { return XCTFail("\(events)") }
            XCTAssertEqual(seconds, 2, accuracy: 0.05)
            capture.stop()
            capture.stop()
        }
        XCTAssertEqual(camera.stops, 1)

        let movie = AVURLAsset(url: url), video = try XCTUnwrap(movie.tracks(withMediaType: .video).first), audio = try XCTUnwrap(movie.tracks(withMediaType: .audio).first)
        XCTAssertEqual([movie.tracks.count, Int(video.naturalSize.width), Int(video.naturalSize.height)], [2, 300, 300])
        XCTAssertEqual(video.preferredTransform, .identity)
        XCTAssertEqual(video.nominalFrameRate, 30, accuracy: 0.6)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(video.formatDescriptions[0] as! CMFormatDescription), kCMVideoCodecType_H264)
        let sound = try XCTUnwrap(CMAudioFormatDescriptionGetStreamBasicDescription(audio.formatDescriptions[0] as! CMFormatDescription)?.pointee)
        XCTAssertEqual([Double(sound.mFormatID), sound.mSampleRate, Double(sound.mChannelsPerFrame)], [Double(kAudioFormatMPEG4AAC), 44100, 1])
        XCTAssertEqual(try Self.flash(in: movie, video), 1, accuracy: 1 / 30)
        XCTAssertEqual(try Self.click(in: movie, audio), try Self.flash(in: movie, video), accuracy: 1 / 30)
    }

    static func flash(in movie: AVAsset, _ track: AVAssetTrack) throws -> Double {
        let reader = try AVAssetReader(asset: movie), output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        reader.startReading()
        while let sample = output.copyNextSampleBuffer() {
            guard let picture = CMSampleBufferGetImageBuffer(sample) else { continue }
            let average = CIImage(cvPixelBuffer: picture).applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(x: 100, y: 100, z: 100, w: 100)])
            var pixel = [UInt8](repeating: 0, count: 4)
            CIContext().render(average, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            if pixel[0] > 127 { return CMSampleBufferGetPresentationTimeStamp(sample).seconds }
        }
        throw CocoaError(.fileReadCorruptFile)
    }

    static func click(in movie: AVAsset, _ track: AVAssetTrack) throws -> Double {
        let reader = try AVAssetReader(asset: movie), output = AVAssetReaderTrackOutput(track: track, outputSettings: MacMicrophone.format)
        reader.add(output)
        reader.startReading()
        while let sample = output.copyNextSampleBuffer() {
            let bytes = MacMicrophone.bytes(of: sample)
            for index in 0 ..< bytes.count / 2 where Int16(bitPattern: UInt16(bytes[2 * index]) | UInt16(bytes[2 * index + 1]) << 8).magnitude > 6000 {
                return CMSampleBufferGetPresentationTimeStamp(sample).seconds + Double(index) / 48000
            }
        }
        throw CocoaError(.fileReadCorruptFile)
    }

    func testRefusalLossAndAWriteErrorReachTheRecorderAndReleaseTheCamera() throws {
        for refusal in [PlatformCameraFailure.permissionDenied, .deviceRemoved, .unavailable] {
            events = []
            let camera = SyntheticCamera(), capture = makeCapture(camera)
            camera.refusal = refusal
            queue.sync {
                capture.start()
                XCTAssertEqual(events, [.failed(refusal)])
                capture.stop()
                camera.send?(.failed(refusal))
                XCTAssertEqual(events.count, 1)
            }
            XCTAssertEqual(camera.stops, 1)
        }
        events = []
        let camera = SyntheticCamera(), frame = try Self.frame(at: .zero, white: true), sound = try XCTUnwrap(Self.sound(seconds: 0.1, clickAt: 0).first)
        var capture: MacVideoMessageCapture? = makeCapture(camera)
        queue.sync {
            capture?.start()
            for _ in 0 ..< 11 { camera.send?(.audio(sound, 0)) }
            camera.send?(.video(frame))
            capture?.begin("/nonexistent/folder/video.mp4")
        }
        waitFor { $0 == .failed(.unavailable) }
        capture = nil
        queue.sync {}
        XCTAssertEqual(camera.stops, 1)
    }

    func testJoiningSegmentsAndTrimmingKeepTheFormat() throws {
        let folder = FileManager.default.temporaryDirectory, movies = MacVideoMessageMovies()
        let missing = expectation(description: "missing")
        _ = movies.join([folder.appendingPathComponent("missing.mp4").path], range: nil, to: folder.appendingPathComponent("out.mp4").path) { XCTAssertNil($0); missing.fulfill() }
        wait(for: [missing], timeout: 5)
        let source = folder.appendingPathComponent(UUID().uuidString + ".mp4"), joined = source.path + ".joined.mp4", cut = source.path + ".cut.mp4"
        defer { for path in [source.path, joined, cut] { try? FileManager.default.removeItem(atPath: path) } }
        let writer = MacVideoMessageWriter(url: source) { [unowned self] event in
            queue.async {
                switch event {
                case .prepared: self.events.append(.prepared)
                case .finished: self.events.append(.ended(seconds: 0))
                case .failed: self.events.append(.failed(.unavailable))
                }
            }
        }
        let frames = try (0 ..< 45).map { try Self.frame(at: CMTime(value: CMTimeValue($0), timescale: 30), white: true) }, sounds = try Self.sound(seconds: 1.5, clickAt: 0)
        writer.prepare(videoFormat: try XCTUnwrap(CMSampleBufferGetFormatDescription(frames[0])), videoSettings: MacVideoMessageMovies.videoSettings(kilobits: 1000),
                       audioFormat: try XCTUnwrap(CMSampleBufferGetFormatDescription(sounds[0])), audioSettings: MacVideoMessageMovies.audioSettings(kilobits: 64))
        waitFor { $0 == .prepared }
        for frame in frames {
            writer.append(try XCTUnwrap(CMSampleBufferGetImageBuffer(frame)), at: CMSampleBufferGetPresentationTimeStamp(frame))
            usleep(8000)
        }
        sounds.forEach { writer.append(audio: $0) }
        writer.finish()
        waitFor { $0 == .ended(seconds: 0) }
        for (paths, range, output, seconds) in [([source.path, source.path], nil, joined, 3), ([source.path], 0.5 ..< 1.2, cut, 0.7)] as [([String], Range<Double>?, String, Double)] {
            let done = expectation(description: output)
            let export = movies.join(paths, range: range, to: output) {
                XCTAssertEqual($0 ?? 0, seconds, accuracy: 0.1)
                done.fulfill()
            }
            wait(for: [done], timeout: 20)
            export.cancel()
            let movie = AVURLAsset(url: URL(fileURLWithPath: output))
            XCTAssertEqual(movie.tracks(withMediaType: .video).map { Int($0.naturalSize.width) }, [300])
            XCTAssertEqual(movie.tracks(withMediaType: .audio).count, 1)
        }
    }
}
