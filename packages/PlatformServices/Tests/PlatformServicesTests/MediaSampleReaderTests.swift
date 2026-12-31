import Foundation
import PlatformServices
import XCTest

final class HeadlessClip: PlatformMediaSampleReader {
    final class Frame: PlatformVideoBuffer {
        let presentationTime: Double
        init(_ seconds: Double) { presentationTime = seconds }
    }

    let frameRate = 25.0
    let hasAudio: Bool
    let samples: [PlatformMediaTrack: [AnyObject]]
    var failed = false
    var onRead: (() -> Void)?
    private(set) var cancelled = false
    private var read: [PlatformMediaTrack: Int] = [:]
    var position: Int { read[.video] ?? 0 }

    init(pictures: [AnyObject]? = nil, sounds: [AnyObject]? = nil) {
        samples = [.video: pictures ?? (0 ..< 4).map { Frame(Double($0) / 25) }, .audio: sounds ?? []]
        hasAudio = sounds != nil
    }

    func start() -> Bool { !cancelled }

    func nextSample(_ track: PlatformMediaTrack) -> AnyObject? {
        let index = read[track] ?? 0
        guard let samples = samples[track], index < samples.count else { return nil }
        read[track] = index + 1
        onRead?()
        return samples[index]
    }

    func cancel() { cancelled = true }
}

private final class HeadlessH264Encoder: PlatformH264Encoder {
    private(set) var times: [Int64] = []
    private(set) var bytes = 0
    var progress: ((Int) -> Void)?

    func prepareBuffer(from sampleBuffer: AnyObject) -> PlatformVideoBuffer? {
        sampleBuffer as? PlatformVideoBuffer
    }

    func encode(_ buffer: PlatformVideoBuffer, completion: @escaping (PlatformH264Output) -> Void) -> Bool {
        let time = Int64((buffer.presentationTime * 1000).rounded())
        completion(.frame(PlatformH264Frame(data: Data([1, 2]), decoderConfiguration: nil, presentationTime: time, duration: 40, isKeyFrame: time == 0)))
        return true
    }

    func append(_ sample: AnyObject) -> Bool {
        guard let buffer = prepareBuffer(from: sample) else { return false }
        return encode(buffer) { output in
            guard case let .frame(frame) = output else { return }
            self.times.append(frame.presentationTime)
            self.bytes += frame.data.count
            self.progress?(self.bytes)
        }
    }

    func finish() {}
    func invalidate() {}
}

final class MediaSampleReaderTests: XCTestCase {
    func testBackpressureResumesAtNextFrameWithOriginalTimestamps() {
        let reader = HeadlessClip()
        let encoder = HeadlessH264Encoder()
        var progress: [Int] = []
        encoder.progress = { progress.append($0) }
        XCTAssertTrue(reader.start())
        XCTAssertEqual(reader.drain(.video, ready: { encoder.bytes < 4 }, cancelled: { false }, append: encoder.append), .waiting)
        XCTAssertEqual(reader.position, 2)
        XCTAssertEqual(reader.drain(.video, ready: { true }, cancelled: { false }, append: encoder.append), .finished)
        XCTAssertEqual(encoder.times, [0, 40, 80, 120])
        XCTAssertEqual(progress, [2, 4, 6, 8])
    }

    func testCancelDuringReadDoesNotSubmitThePendingFrame() {
        let reader = HeadlessClip()
        let encoder = HeadlessH264Encoder()
        reader.onRead = { [weak reader] in
            if reader?.position == 3 { reader?.cancel() }
        }
        XCTAssertTrue(reader.start())
        XCTAssertEqual(reader.drain(.video, ready: { true }, cancelled: { reader.cancelled }, append: encoder.append), .cancelled)
        XCTAssertEqual(encoder.times, [0, 40])
        XCTAssertEqual(encoder.bytes, 4)
    }

    func testReadAndAppendFailuresAreNotEndOfStream() {
        let reader = HeadlessClip()
        XCTAssertTrue(reader.start())
        XCTAssertEqual(reader.drain(.video, ready: { true }, cancelled: { false }, append: { _ in false }), .failed)
        XCTAssertEqual(reader.position, 1)
        reader.onRead = { [weak reader] in reader?.failed = true }
        XCTAssertEqual(reader.drain(.video, ready: { true }, cancelled: { false }, append: { _ in XCTFail(); return true }), .failed)
    }
}
