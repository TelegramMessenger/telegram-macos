import XCTest
import Foundation
import AVFoundation
import Darwin
import MediaDecodeFFmpeg
import VideoToolbox
import BoundedMemory
@testable import MediaDecodeXPC
@testable import MediaDecodeServer

private let mebibyte = 1024 * 1024

private final class RecordingInput {
    let data: Data
    var reads = 0, bytes = 0
    init(data: Data) { self.data = data }
}

private final class RecordingReservations {
    var requests: [(bytes: Int64, output: Int64)] = []
    var accept: (Int64) -> Bool
    init(accept: @escaping (Int64) -> Bool) { self.accept = accept }
}

private let recordingInputs = CallbackContexts<RecordingInput>()
private let recordingReservations = CallbackContexts<RecordingReservations>()

private let recordingRead: MDInputRead = { context, offset, sink, count in
    guard let sink, let input = recordingInputs.value(BMContextToken(context)), offset >= 0, offset <= Int64(input.data.count) else { return -1 }
    let length = min(Int(count), input.data.count - Int(offset))
    let written = MDInputSinkWrite(sink, input.data as CFData, offset, Int32(length))
    input.reads += 1; input.bytes += length
    return written
}

private let recordingReserve: MDWorkingReserve = { context, bytes in
    guard let reservations = recordingReservations.value(BMContextToken(context)) else { return false }
    reservations.requests.append((bytes, MDDecoderReservingOutputBytes()))
    return reservations.accept(bytes)
}

private func withRecording<T>(_ input: RecordingInput, _ reservations: RecordingReservations, _ body: (UInt, UInt) throws -> T) rethrows -> T {
    try recordingInputs.with(input) { i in try recordingReservations.with(reservations) { r in try body(i, r) } }
}

final class MediaDecodeAdmissionTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = fixtureURL("tools/tests/video-playback/fixtures/\(name).mp4")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("fixture \(name) is unavailable") }
        return try Data(contentsOf: url)
    }

    func testBackoffDoublesToTheCapWithBoundedJitter() {
        var backoff = MediaDecodeBackoff(initial: 0.01, maximum: 0.2)
        for (value, expected) in zip((0 ..< 8).map { _ in backoff.next(jitter: 0.5) }, [0.01, 0.02, 0.04, 0.08, 0.16, 0.2, 0.2, 0.2]) {
            XCTAssertEqual(value, expected, accuracy: 1e-12)
        }
        XCTAssertEqual(MediaDecodeBackoff.delay(attempt: 0, initial: 0.01, maximum: 0.2, jitter: 0), 0.0075, accuracy: 1e-12)
        XCTAssertEqual(MediaDecodeBackoff.delay(attempt: 40, initial: 0.01, maximum: 0.2, jitter: 1), 0.25, accuracy: 1e-12)
        for _ in 0 ..< 100 {
            var random = MediaDecodeBackoff(initial: 0.002, maximum: 0.032)
            for attempt in 0 ..< 10 {
                let value = random.next(), base = min(0.032, 0.002 * pow(2, Double(attempt)))
                XCTAssertGreaterThanOrEqual(value, base * 0.75 - 1e-12); XCTAssertLessThanOrEqual(value, base * 1.25 + 1e-12)
            }
        }
        backoff.reset(); XCTAssertEqual(backoff.next(jitter: 0.5), 0.01, accuracy: 1e-12)
    }

    func testStarvedPrefetchAndReadAheadBackOffInsteadOfPolling() {
        let lock = NSLock()
        var prefetchAttempts = 0, prefetchBusy = true, readerAttempts = 0, readerBusy = true
        let prefetchDelivered = expectation(description: "prefetch"), readerDelivered = expectation(description: "reader")
        let buffer = MediaDecodePrefetch<Int, Int>(capacity: 1, read: { completion in
            lock.lock(); prefetchAttempts += 1; let refuse = prefetchBusy; lock.unlock()
            if refuse { completion(.failure(.busy)) } else { completion(.success(1)); prefetchDelivered.fulfill() }
        }, seek: { _, done in done(true) })
        let reader = MediaDecodeBufferedReader<Int, Int>(capacity: 1, read: { completion in
            lock.lock(); readerAttempts += 1; let refuse = readerBusy; lock.unlock()
            completion(refuse ? .failure(.busy) : .success(1))
        }, seek: { _, done in done(true) })
        buffer.start(); reader.start()
        Thread.sleep(forTimeInterval: 0.3)
        lock.lock()
        let starvedPrefetch = prefetchAttempts, starvedReader = readerAttempts
        prefetchBusy = false; readerBusy = false
        lock.unlock()
        XCTAssertTrue((4 ... 20).contains(starvedPrefetch), "prefetch=\(starvedPrefetch)")
        XCTAssertTrue((4 ... 20).contains(starvedReader), "reader=\(starvedReader)")
        reader.read { if case .success(1) = $0 { readerDelivered.fulfill() } }
        wait(for: [prefetchDelivered, readerDelivered], timeout: 1)
        buffer.close(); reader.close()
    }

    func testRefusedVideoOpenAndHardwareVsSoftwareReservations() throws {
        let data = try fixture("h264")
        let accepted = RecordingInput(data: data), acceptedRes = RecordingReservations { _ in true }
        withRecording(accepted, acceptedRes) { i, r in
            let dec = MDDecoderOpenInputWithBudget(BMContextFromToken(i), Int64(data.count), recordingRead, true, false, false, BMContextFromToken(r), recordingReserve)
            XCTAssertNotNil(dec); MDDecoderClose(dec)
        }
        let refused = RecordingInput(data: data), refusedRes = RecordingReservations { _ in false }
        let none = withRecording(refused, refusedRes) { i, r in
            MDDecoderOpenInputWithBudget(BMContextFromToken(i), Int64(data.count), recordingRead, true, false, false, BMContextFromToken(r), recordingReserve)
        }
        XCTAssertNil(none); XCTAssertEqual(refusedRes.requests.count, 1); XCTAssertEqual(refusedRes.requests[0].output, 0)
        XCTAssertGreaterThan(try XCTUnwrap(acceptedRes.requests.last).output, 0)
        XCTAssertEqual(refusedRes.requests[0].bytes, acceptedRes.requests[0].bytes); XCTAssertGreaterThanOrEqual(acceptedRes.requests.count, 2)
        XCTAssertLessThanOrEqual(refused.bytes, accepted.bytes); XCTAssertEqual(MDDecoderReservingOutputBytes(), 0)
        XCTAssertEqual(Set(acceptedRes.requests.map(\.bytes)).count, 1)

        let hwInput = RecordingInput(data: data), hwRes = RecordingReservations { _ in true }
        try withRecording(hwInput, hwRes) { i, r in
            guard let dec = MDDecoderOpenInputWithBudget(BMContextFromToken(i), Int64(data.count), recordingRead, true, true, false, BMContextFromToken(r), recordingReserve) else { return XCTFail("open failed") }
            defer { MDDecoderClose(dec) }
            var hw = 0, sw = 0
            for _ in 0 ..< 4 {
                var frame = MDDecodedFrame()
                guard MDDecoderRead(dec, &frame) == 1 else { break }
                if frame.hardwareAccelerated { hw += 1 } else { sw += 1 }
                MDDecodedFrameRelease(&frame)
            }
            XCTAssertGreaterThan(hw + sw, 0)
            let info = MDDecoderGetInfo(dec)
            let pixels = Int64((Int(info.width) + 63) & ~63) * Int64((Int(info.height) + 63) & ~63)
            let software = try XCTUnwrap(hwRes.requests.map(\.bytes).max()), last = try XCTUnwrap(hwRes.requests.last)
            XCTAssertGreaterThan(last.output, 0)
            if sw == 0 { XCTAssertEqual(last.bytes, pixels * 4 + Int64(2 * mebibyte)); XCTAssertLessThan(last.bytes, software) }
            else { XCTAssertEqual(last.bytes, software) }
        }
    }

    private func writeHEVCClip(width: Int, height: Int, tenBit: Bool) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let profile = tenBit ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel
        let settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoCompressionPropertiesKey: [AVVideoProfileLevelKey: profile]]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw XCTSkip("HEVC encoding unavailable") }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw XCTSkip("HEVC encoding unavailable") }
        writer.startSession(atSourceTime: .zero)
        let frame = try makePixelBuffer(width: width, height: height, format: tenBit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        for index in 0 ..< 12 {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
            XCTAssertTrue(adaptor.append(frame, withPresentationTime: CMTime(value: Int64(index), timescale: 30)))
        }
        input.markAsFinished()
        let finished = expectation(description: "written")
        writer.finishWriting { finished.fulfill() }
        wait(for: [finished], timeout: 20)
        guard writer.status == .completed else { throw XCTSkip("HEVC encoding failed: \(String(describing: writer.error))") }
        return try Data(contentsOf: url)
    }

    func testHardwareDecodingReservesHardwareMemoryBeforeTheFirstFrame() throws {
        guard VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) else { throw XCTSkip("hardware decoding unavailable") }
        let width = 640, height = 448, pixels = Int64(width * height), overhead = Int64(2 * mebibyte)
        for tenBit in [false, true] {
            let data = try writeHEVCClip(width: width, height: height, tenBit: tenBit), reservations = RecordingReservations { _ in true }
            withRecording(RecordingInput(data: data), reservations) { input, reserve in
                guard let decoder = MDDecoderOpenInputWithBudget(BMContextFromToken(input), Int64(data.count), recordingRead, true, true, false, BMContextFromToken(reserve), recordingReserve) else { return XCTFail("open failed") }
                defer { MDDecoderClose(decoder) }
                var frame = MDDecodedFrame(), count = 0
                while MDDecoderRead(decoder, &frame) == MDDecodeFrame {
                    XCTAssertTrue(frame.hardwareAccelerated)
                    count += 1
                    MDDecodedFrameRelease(&frame)
                }
                XCTAssertEqual(count, 12)
            }
            XCTAssertEqual(reservations.requests.map(\.bytes), [pixels * 32 + overhead, pixels * (tenBit ? 8 : 4) + overhead], "tenBit=\(tenBit)")
            XCTAssertEqual(reservations.requests.map { $0.output > 0 }, [false, true], "tenBit=\(tenBit)")
        }
    }
}
