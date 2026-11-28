import XCTest
import CoreMedia

public enum MediaTrackFrameType { case audio, video }
public final class MediaTrackDecodableFrame {
    public let type: MediaTrackFrameType = .audio
    public let pts = CMTime.zero
    public let duration = CMTime(value: 1, timescale: 10)
}
public enum MediaTrackEvent {
    case frames([MediaTrackDecodableFrame])
    case endOfStream
}
public protocol MediaFrameSource {
    func addEventSink(_ f: @escaping (MediaTrackEvent) -> Void) -> Int
    func removeEventSink(_ index: Int)
    func generateFrames(until: Double, types: [MediaTrackFrameType])
}
final class LegacySource: MediaFrameSource {
    var sinks: [Int: (MediaTrackEvent) -> Void] = [:]
    var next = 0
    var requests = 0
    func addEventSink(_ f: @escaping (MediaTrackEvent) -> Void) -> Int { next += 1; sinks[next] = f; return next }
    func removeEventSink(_ index: Int) { sinks.removeValue(forKey: index) }
    func generateFrames(until: Double, types: [MediaTrackFrameType]) { requests += 1 }
    func emit(_ event: MediaTrackEvent) { for sink in Array(sinks.values) { sink(event) } }
}
final class Source: DecodedMediaFrameSource {
    var sinks: [Int: (DecodedMediaTrackEvent) -> Void] = [:]
    var next = 0
    var requests = 0
    func addEventSink(_ f: @escaping (DecodedMediaTrackEvent) -> Void) -> Int { next += 1; sinks[next] = f; return next }
    func removeEventSink(_ index: Int) { sinks.removeValue(forKey: index) }
    func generateFrames(until: Double, types: [MediaTrackFrameType]) { requests += 1 }
    func emit(_ event: DecodedMediaTrackEvent) { for sink in Array(sinks.values) { sink(event) } }
}
func sample(_ type: MediaTrackFrameType, _ index: Int, timescale: Int32 = 10) -> MediaTrackFrame {
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: timescale), presentationTimeStamp: CMTime(value: Int64(index), timescale: timescale), decodeTimeStamp: .invalid)
    var buffer: CMSampleBuffer?
    precondition(CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: nil, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &buffer) == noErr)
    return MediaTrackFrame(type: type, sampleBuffer: buffer!, resetDecoder: false, decoded: true)
}
final class Decoder: MediaTrackFrameDecoder {
    var sends = 0
    func send(frame: MediaTrackDecodableFrame) -> Bool { sends += 1; return true }
    func decode() -> MediaTrackFrame? { sample(.audio, 0) }
    func takeQueuedFrame() -> MediaTrackFrame? { nil }
    func takeRemainingFrame() -> MediaTrackFrame? { nil }
    func reset() {}
    func sendEndToDecoder() -> Bool { true }
}
final class DecodedBufferTests: XCTestCase {
    func testNonzeroPTSDoesNotMistakeDurationForAbsoluteEnd() {
        let source = Source()
        let buffer = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: .video, startTime: .zero, duration: CMTime(value: 3, timescale: 1), rotationAngle: 0, aspect: 1, maximumDecodedFrames: 4, consumed: {})
        source.emit(.decodedFrames([sample(.video, 1000)]))
        guard case .full = buffer.status(at: 100) else { XCTFail("stream ended before its absolute EOF"); return }
        _ = buffer.takeFrame()
        _ = buffer.status(at: 100.1)
        XCTAssertEqual(source.requests, 1)
        source.emit(.decodedEndOfStream(.video))
        guard case .finished = buffer.status(at: 100.1) else { XCTFail("explicit EOF was ignored"); return }
    }

    func testShortVideoWatermarkStillRequestsFrames() {
        let source = Source()
        let buffer = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: .video, startTime: .zero, duration: .zero, rotationAngle: 0, aspect: 1, maximumDecodedFrames: 4, consumed: {})
        _ = buffer.status(at: 0)
        XCTAssertEqual(source.requests, 1)
    }
    func testHighFrameRateDoesNotWaitForMoreThanItsSurfaceCapacity() {
        let source = Source()
        let buffer = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: .video, startTime: .zero, duration: CMTime(value: 10, timescale: 1), rotationAngle: 0, aspect: 1, maximumDecodedFrames: 4, consumed: {})
        _ = buffer.status(at: 0)
        source.emit(.decodedFrames((0 ..< 4).map { sample(.video, $0, timescale: 240) }))
        guard case .full = buffer.status(at: 0) else { XCTFail("240 fps cannot reach the fixed watermark with four surfaces"); return }
    }
    func testShortAudioPacketsDoNotWaitForMoreThanTheirCapacity() {
        let source = Source()
        let buffer = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: .audio, startTime: .zero, duration: CMTime(value: 10, timescale: 1), rotationAngle: 0, aspect: 1, maximumDecodedFrames: 256, consumed: {})
        source.emit(.decodedFrames((0 ..< 256).map { sample(.audio, $0, timescale: 400) }))
        guard case .full = buffer.status(at: 0) else { XCTFail("short Opus packets cannot reach two seconds within the queue capacity"); return }
    }
    func testDecodedFramesAreBoundedAndConsumptionReturnsCredit() {
        let source = Source()
        var consumed = 0
        let buffer = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: .video, startTime: .zero, duration: CMTime(value: 10, timescale: 1), rotationAngle: 0, aspect: 1, maximumDecodedFrames: 4, consumed: { consumed += 1 })
        source.emit(.decodedFrames((0 ..< 10).map { sample(.video, $0) }))
        XCTAssertTrue(buffer.hasFrames)
        for index in 0 ..< 4 {
            guard case let .frame(frame) = buffer.takeFrame() else { XCTFail("missing decoded frame"); return }
            XCTAssertEqual(frame.position, CMTime(value: Int64(index), timescale: 10))
        }
        XCTAssertEqual(consumed, 4)
        XCTAssertFalse(buffer.hasFrames)
        guard case .noFrames = buffer.takeFrame() else { XCTFail("queue exceeded limit"); return }
    }
    func testAudioEndDoesNotFinishVideo() {
        let source = Source()
        let buffer = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: .video, startTime: .zero, duration: .zero, rotationAngle: 0, aspect: 1, maximumDecodedFrames: 4, consumed: {})
        source.emit(.decodedEndOfStream(.audio))
        guard case .noFrames = buffer.takeFrame() else { XCTFail("other track ended video"); return }
        source.emit(.decodedEndOfStream(.video))
        guard case .finished = buffer.takeFrame() else { XCTFail("video did not end"); return }
    }
    func testCompressedPathStillUsesItsDecoder() {
        let source = LegacySource()
        let decoder = Decoder()
        let buffer = MediaTrackFrameBuffer(frameSource: source, decoder: decoder, type: .audio, startTime: .zero, duration: .zero, rotationAngle: 0, aspect: 1)
        source.emit(.frames([MediaTrackDecodableFrame()]))
        guard case .frame = buffer.takeFrame() else { XCTFail("legacy frame lost"); return }
        XCTAssertEqual(decoder.sends, 1)
    }
    func testDecodedSinkIsRemovedWhenBufferIsReleased() {
        let source = Source()
        var buffer: DecodedMediaTrackFrameBuffer? = DecodedMediaTrackFrameBuffer(decodedFrameSource: source, type: .audio, startTime: .zero, duration: .zero, rotationAngle: 0, aspect: 1, maximumDecodedFrames: 128, consumed: {})
        weak var weakBuffer = buffer
        XCTAssertEqual(source.sinks.count, 1)
        buffer = nil
        XCTAssertNil(weakBuffer)
        XCTAssertTrue(source.sinks.isEmpty)
    }
}
