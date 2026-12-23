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
    private static let hardwareWorking720 = 1280 * 768 * 4 + 2 * mebibyte
    private static let surface720 = 1280 * 768 * 3 / 2 + 16384

    private func fixture(_ name: String) throws -> Data {
        let url = fixtureURL("tools/tests/video-playback/fixtures/\(name).mp4")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("fixture \(name) is unavailable") }
        return try Data(contentsOf: url)
    }

    func testEveryAdmittedStreamReceivesItsOutputHeadroom() {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 432 * mebibyte, maximumSurfaceBytes: 128 * mebibyte, maximumResidentBytes: 448 * mebibyte, residentBytes: { 30 * mebibyte })
        var owners: [UUID] = []
        while owners.count < 64 {
            let owner = UUID()
            guard budget.reserveWorking(owner: owner, bytes: 4 * mebibyte) else { break }
            guard budget.resizeWorking(owner: owner, bytes: Self.hardwareWorking720, outputHeadroom: 6 * Self.surface720) else { budget.releaseWorking(owner: owner); break }
            budget.materializeWorking(owner: owner)
            owners.append(owner)
        }
        XCTAssertGreaterThan(owners.count, 13)
        var surface: UInt32 = 1, starved = 0
        for owner in owners {
            var granted = 0
            for _ in 0 ..< 5 { if budget.reserve(owner: owner, surface: surface, bytes: Self.surface720) { granted += 1 }; surface += 1 }
            if granted < 5 { starved += 1 }
        }
        XCTAssertEqual(starved, 0)
    }

    func testSurfaceHeadroomPendingAllocationsAndWorkingResize() {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
        let first = UUID(), second = UUID()
        XCTAssertTrue(budget.reserveWorking(owner: first, bytes: 10, outputHeadroom: 20)); XCTAssertEqual(budget.reservedBytes, 30)
        XCTAssertTrue(budget.reserve(owner: first, surface: 1, bytes: 10)); XCTAssertTrue(budget.reserve(owner: first, surface: 2, bytes: 10)); XCTAssertEqual(budget.reservedBytes, 30)
        XCTAssertTrue(budget.reserveWorking(owner: second, bytes: 60)); XCTAssertTrue(budget.reserve(owner: first, surface: 3, bytes: 10)); XCTAssertEqual(budget.reservedBytes, 100)
        XCTAssertFalse(budget.reserve(owner: first, surface: 4, bytes: 10))
        budget.release(owner: first, surface: 3); XCTAssertEqual(budget.reservedBytes, 90)
        budget.release(owner: first, surface: 2); XCTAssertEqual(budget.reservedBytes, 90)
        XCTAssertTrue(budget.reserve(owner: first, surface: 5, bytes: 10)); XCTAssertEqual(budget.reservedBytes, 90)
        budget.release(owner: first); XCTAssertEqual(budget.reservedBytes, 90)
        budget.releaseWorking(owner: first); XCTAssertEqual(budget.reservedBytes, 60)
        budget.releaseWorking(owner: second); XCTAssertEqual(budget.reservedBytes, 0)

        let pending = MediaDecodeSurfaceBudget(maximumBytes: 40, maximumSurfaceBytes: 40)
        let owner = UUID()
        XCTAssertTrue(pending.reserveWorking(owner: owner, bytes: 10, outputHeadroom: 30))
        XCTAssertTrue(pending.reserveAllocation(owner: owner, bytes: 12)); XCTAssertEqual(pending.reservedBytes, 40)
        XCTAssertTrue(pending.reserve(owner: owner, surface: 9, bytes: 12)); XCTAssertEqual(pending.reservedBytes, 40)
        XCTAssertTrue(pending.reserveAllocation(owner: owner, bytes: 12)); pending.releaseAllocation(owner: owner); XCTAssertEqual(pending.reservedBytes, 40)
        pending.release(owner: owner); pending.releaseWorking(owner: owner); XCTAssertEqual(pending.reservedBytes, 0)

        let resize = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
        XCTAssertTrue(resize.reserveWorking(owner: first, bytes: 4))
        XCTAssertTrue(resize.resizeWorking(owner: first, bytes: 60, outputHeadroom: 10))
        XCTAssertFalse(resize.reserveWorking(owner: second, bytes: 40))
        XCTAssertTrue(resize.resizeWorking(owner: first, bytes: 20, outputHeadroom: 10)); XCTAssertEqual(resize.reservedBytes, 30)
        XCTAssertTrue(resize.reserveWorking(owner: second, bytes: 40))
        XCTAssertFalse(resize.resizeWorking(owner: first, bytes: 60, outputHeadroom: 10)); XCTAssertEqual(resize.reservedBytes, 70)
        resize.releaseWorking(owner: second)
        XCTAssertTrue(resize.resizeWorking(owner: first, bytes: 60, outputHeadroom: 10)); XCTAssertEqual(resize.reservedBytes, 70)
    }

    func testStreamAndClientAdmissionReserveAudioSlotsAndEnforceLimits() {
        let budget = MediaDecodeStreamBudget(maximum: 8, reservedForAudio: 2)
        var video = 0
        while budget.reserve(audio: false) { video += 1 }
        XCTAssertEqual(video, 6)
        XCTAssertTrue(budget.reserve(audio: true)); XCTAssertTrue(budget.reserve(audio: true)); XCTAssertFalse(budget.reserve(audio: true))
        budget.release(audio: true); XCTAssertFalse(budget.reserve(audio: false)); XCTAssertTrue(budget.reserve(audio: true))
        budget.release(audio: false); XCTAssertTrue(budget.reserve(audio: false))

        let maximum = MediaDecodeLimits.maximumStreams, reserved = MediaDecodeLimits.audioReservedStreams
        XCTAssertGreaterThan(reserved, 0)
        XCTAssertTrue(MediaDecodeLimits.admits(audio: false, streams: maximum - reserved - 1, audioStreams: 0))
        XCTAssertFalse(MediaDecodeLimits.admits(audio: false, streams: maximum - reserved, audioStreams: 0))
        XCTAssertTrue(MediaDecodeLimits.admits(audio: true, streams: maximum - reserved, audioStreams: 0))
        XCTAssertTrue(MediaDecodeLimits.admits(audio: false, streams: maximum - reserved, audioStreams: 1))
        XCTAssertFalse(MediaDecodeLimits.admits(audio: true, streams: maximum, audioStreams: reserved))

        let global = MediaDecodeStreamBudget(maximum: 3), lock = NSLock()
        var admitted = 0
        DispatchQueue.concurrentPerform(iterations: 64) { _ in if global.reserve() { lock.lock(); admitted += 1; lock.unlock() } }
        XCTAssertEqual(admitted, 3); XCTAssertFalse(global.reserve())
        global.release(); XCTAssertTrue(global.reserve())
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

    func testSurfaceBudgetConcurrencyRecyclingLeasesOwnershipAndAudioFormatGuards() {
        let concurrent = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 10)
        DispatchQueue.concurrentPerform(iterations: 64) { _ = concurrent.reserve(owner: UUID(), surface: UInt32($0 + 1), bytes: 10) }
        XCTAssertEqual(concurrent.reservedBytes, 100)

        let owner = UUID()
        let recycled = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100, maximumSurfacesPerOwner: 8)
        for _ in 0 ..< 21 { XCTAssertTrue(recycled.reserve(owner: owner, surface: 4, bytes: 100)) }
        XCTAssertEqual(recycled.reservedBytes, 100); XCTAssertFalse(recycled.reserve(owner: owner, surface: 5, bytes: 1))
        recycled.release(owner: owner); XCTAssertEqual(recycled.reservedBytes, 0); XCTAssertTrue(recycled.reserve(owner: UUID(), surface: 5, bytes: 100))

        let historical = MediaDecodeSurfaceBudget(maximumBytes: 1000, maximumSurfaceBytes: 1000, maximumSurfacesPerOwner: 8)
        for surface in UInt32(1) ... 100 {
            XCTAssertTrue(historical.reserve(owner: owner, surface: surface, bytes: Int(surface)))
            historical.release(owner: owner, surface: surface); XCTAssertEqual(historical.reservedBytes, 0)
        }

        let shared = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
        XCTAssertTrue(shared.reserve(owner: owner, surface: 1, bytes: 100)); XCTAssertTrue(shared.reserve(owner: owner, surface: 1, bytes: 100))
        shared.release(owner: owner, surface: 1); XCTAssertEqual(shared.reservedBytes, 100)
        shared.release(owner: owner, surface: 1); XCTAssertEqual(shared.reservedBytes, 0)
        shared.release(owner: owner, surface: 1); XCTAssertEqual(shared.reservedBytes, 0)

        let owned = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 50, maximumSurfacesPerOwner: 2)
        let first = UUID(), second = UUID()
        for size in [0, -1, 51, Int.max] { XCTAssertFalse(owned.reserve(owner: first, surface: 1, bytes: size)) }
        XCTAssertFalse(owned.reserve(owner: first, surface: 0, bytes: 10))
        XCTAssertTrue(owned.reserve(owner: first, surface: 1, bytes: 20)); XCTAssertFalse(owned.reserve(owner: first, surface: 1, bytes: 21))
        XCTAssertTrue(owned.reserve(owner: first, surface: 2, bytes: 20)); XCTAssertFalse(owned.reserve(owner: first, surface: 3, bytes: 1))
        XCTAssertTrue(owned.reserve(owner: second, surface: 1, bytes: 50)); XCTAssertEqual(owned.reservedBytes, 90)
        owned.release(owner: first); owned.release(owner: first); XCTAssertEqual(owned.reservedBytes, 50)
        owned.release(owner: second); XCTAssertEqual(owned.reservedBytes, 0)

        XCTAssertTrue(MediaDecodeAudioFormat.accepts(sampleRate: 48000, channels: 1, expectedRate: 48000, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 44100, channels: 1, expectedRate: 48000, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 48000, channels: 2, expectedRate: 48000, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 0, channels: 1, expectedRate: 0, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 48000, channels: 3, expectedRate: 48000, expectedChannels: 3))
    }
}
