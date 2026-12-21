import XCTest
import Foundation
import MediaDecodeFFmpeg
@testable import MediaDecodeXPC
@testable import MediaDecodeServer

private let mebibyte = 1024 * 1024

private final class RecordingInput {
    let data: Data
    var reads = 0
    var bytes = 0

    init(data: Data) { self.data = data }
}

private final class RecordingReservations {
    var requests: [(bytes: Int64, output: Int64)] = []
    var accept: (Int64) -> Bool

    init(accept: @escaping (Int64) -> Bool) { self.accept = accept }
}

private func recordingRead(_ context: UnsafeMutableRawPointer?, _ offset: Int64, _ destination: UnsafeMutablePointer<UInt8>?, _ count: Int32) -> Int32 {
    guard let context, let destination else { return -1 }
    let input = Unmanaged<RecordingInput>.fromOpaque(context).takeUnretainedValue()
    guard offset >= 0, offset <= Int64(input.data.count) else { return -1 }
    let length = min(Int(count), input.data.count - Int(offset))
    input.data.copyBytes(to: destination, from: Int(offset) ..< Int(offset) + length)
    input.reads += 1
    input.bytes += length
    return Int32(length)
}

private func recordingReserve(_ context: UnsafeMutableRawPointer?, _ bytes: Int64) -> Bool {
    guard let context else { return false }
    let reservations = Unmanaged<RecordingReservations>.fromOpaque(context).takeUnretainedValue()
    reservations.requests.append((bytes, MDDecoderReservingOutputBytes()))
    return reservations.accept(bytes)
}

final class MediaDecodeAdmissionTests: XCTestCase {
    private static let alignedPixels720 = 1280 * 768
    private static let hardwareWorking720 = alignedPixels720 * 4 + 2 * mebibyte
    private static let surface720 = 1280 * 768 * 3 / 2 + 16384

    private func fixture(_ name: String) throws -> Data {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("tools/tests/video-playback/fixtures/\(name).mp4")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("fixture \(name) is unavailable") }
        return try Data(contentsOf: url)
    }

    func testEveryAdmittedStreamReceivesItsOutputHeadroom() {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 432 * mebibyte, maximumSurfaceBytes: 128 * mebibyte, maximumResidentBytes: 448 * mebibyte, residentBytes: { 30 * mebibyte })
        var owners: [UUID] = []
        while owners.count < 64 {
            let owner = UUID()
            guard budget.reserveWorking(owner: owner, bytes: 4 * mebibyte) else { break }
            guard budget.resizeWorking(owner: owner, bytes: Self.hardwareWorking720, outputHeadroom: 6 * Self.surface720) else {
                budget.releaseWorking(owner: owner)
                break
            }
            budget.materializeWorking(owner: owner)
            owners.append(owner)
        }
        XCTAssertGreaterThan(owners.count, 13)
        var surface: UInt32 = 1
        var starved = 0
        for owner in owners {
            var granted = 0
            for _ in 0 ..< 5 {
                if budget.reserve(owner: owner, surface: surface, bytes: Self.surface720) { granted += 1 }
                surface += 1
            }
            if granted < 5 { starved += 1 }
        }
        XCTAssertEqual(starved, 0)
    }

    func testSurfacesBeyondHeadroomCompeteForTheSharedBudget() {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
        let first = UUID()
        let second = UUID()
        XCTAssertTrue(budget.reserveWorking(owner: first, bytes: 10, outputHeadroom: 20))
        XCTAssertEqual(budget.reservedBytes, 30)
        XCTAssertTrue(budget.reserve(owner: first, surface: 1, bytes: 10))
        XCTAssertTrue(budget.reserve(owner: first, surface: 2, bytes: 10))
        XCTAssertEqual(budget.reservedBytes, 30)
        XCTAssertTrue(budget.reserveWorking(owner: second, bytes: 60))
        XCTAssertTrue(budget.reserve(owner: first, surface: 3, bytes: 10))
        XCTAssertEqual(budget.reservedBytes, 100)
        XCTAssertFalse(budget.reserve(owner: first, surface: 4, bytes: 10))
        budget.release(owner: first, surface: 3)
        XCTAssertEqual(budget.reservedBytes, 90)
        budget.release(owner: first, surface: 2)
        XCTAssertEqual(budget.reservedBytes, 90)
        XCTAssertTrue(budget.reserve(owner: first, surface: 5, bytes: 10))
        XCTAssertEqual(budget.reservedBytes, 90)
        budget.release(owner: first)
        XCTAssertEqual(budget.reservedBytes, 90)
        budget.releaseWorking(owner: first)
        XCTAssertEqual(budget.reservedBytes, 60)
        budget.releaseWorking(owner: second)
        XCTAssertEqual(budget.reservedBytes, 0)
    }

    func testPendingAllocationsDrawOnHeadroom() {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 40, maximumSurfaceBytes: 40)
        let owner = UUID()
        XCTAssertTrue(budget.reserveWorking(owner: owner, bytes: 10, outputHeadroom: 30))
        XCTAssertTrue(budget.reserveAllocation(owner: owner, bytes: 12))
        XCTAssertEqual(budget.reservedBytes, 40)
        XCTAssertTrue(budget.reserve(owner: owner, surface: 9, bytes: 12))
        XCTAssertEqual(budget.reservedBytes, 40)
        XCTAssertTrue(budget.reserveAllocation(owner: owner, bytes: 12))
        budget.releaseAllocation(owner: owner)
        XCTAssertEqual(budget.reservedBytes, 40)
        budget.release(owner: owner)
        budget.releaseWorking(owner: owner)
        XCTAssertEqual(budget.reservedBytes, 0)
    }

    func testHardwareShrinkAdmitsMoreStreamsAndSoftwareGrowthCanBeRefused() {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
        let first = UUID()
        let second = UUID()
        XCTAssertTrue(budget.reserveWorking(owner: first, bytes: 4))
        XCTAssertTrue(budget.resizeWorking(owner: first, bytes: 60, outputHeadroom: 10))
        XCTAssertFalse(budget.reserveWorking(owner: second, bytes: 40))
        XCTAssertTrue(budget.resizeWorking(owner: first, bytes: 20, outputHeadroom: 10))
        XCTAssertEqual(budget.reservedBytes, 30)
        XCTAssertTrue(budget.reserveWorking(owner: second, bytes: 40))
        XCTAssertFalse(budget.resizeWorking(owner: first, bytes: 60, outputHeadroom: 10))
        XCTAssertEqual(budget.reservedBytes, 70)
        XCTAssertEqual(budget.outputHeadroom(owner: first), 10)
        budget.releaseWorking(owner: second)
        XCTAssertTrue(budget.resizeWorking(owner: first, bytes: 60, outputHeadroom: 10))
        XCTAssertEqual(budget.reservedBytes, 70)
    }

    func testStreamBudgetKeepsSlotsForAudio() {
        let budget = MediaDecodeStreamBudget(maximum: 8, reservedForAudio: 2)
        var video = 0
        while budget.reserve(audio: false) { video += 1 }
        XCTAssertEqual(video, 6)
        XCTAssertTrue(budget.reserve(audio: true))
        XCTAssertTrue(budget.reserve(audio: true))
        XCTAssertFalse(budget.reserve(audio: true))
        budget.release(audio: true)
        XCTAssertFalse(budget.reserve(audio: false))
        XCTAssertTrue(budget.reserve(audio: true))
        budget.release(audio: false)
        XCTAssertTrue(budget.reserve(audio: false))
    }

    func testClientAdmissionKeepsSlotsForAudio() {
        let maximum = MediaDecodeLimits.maximumStreams
        let reserved = MediaDecodeLimits.audioReservedStreams
        XCTAssertGreaterThan(reserved, 0)
        XCTAssertTrue(MediaDecodeLimits.admits(audio: false, streams: maximum - reserved - 1, audioStreams: 0))
        XCTAssertFalse(MediaDecodeLimits.admits(audio: false, streams: maximum - reserved, audioStreams: 0))
        XCTAssertTrue(MediaDecodeLimits.admits(audio: true, streams: maximum - reserved, audioStreams: 0))
        XCTAssertTrue(MediaDecodeLimits.admits(audio: false, streams: maximum - reserved, audioStreams: 1))
        XCTAssertFalse(MediaDecodeLimits.admits(audio: true, streams: maximum, audioStreams: reserved))
    }

    func testBackoffDoublesToTheCapWithBoundedJitter() {
        var backoff = MediaDecodeBackoff(initial: 0.01, maximum: 0.2)
        let delays = (0 ..< 8).map { _ in backoff.next(jitter: 0.5) }
        for (value, expected) in zip(delays, [0.01, 0.02, 0.04, 0.08, 0.16, 0.2, 0.2, 0.2]) {
            XCTAssertEqual(value, expected, accuracy: 1e-12)
        }
        XCTAssertEqual(MediaDecodeBackoff.delay(attempt: 0, initial: 0.01, maximum: 0.2, jitter: 0), 0.0075, accuracy: 1e-12)
        XCTAssertEqual(MediaDecodeBackoff.delay(attempt: 40, initial: 0.01, maximum: 0.2, jitter: 1), 0.25, accuracy: 1e-12)
        for _ in 0 ..< 100 {
            var random = MediaDecodeBackoff(initial: 0.002, maximum: 0.032)
            for attempt in 0 ..< 10 {
                let value = random.next()
                let base = min(0.032, 0.002 * pow(2, Double(attempt)))
                XCTAssertGreaterThanOrEqual(value, base * 0.75 - 1e-12)
                XCTAssertLessThanOrEqual(value, base * 1.25 + 1e-12)
            }
        }
        backoff.reset()
        XCTAssertEqual(backoff.next(jitter: 0.5), 0.01, accuracy: 1e-12)
    }

    func testStarvedPrefetchBacksOffInsteadOfPolling() {
        let lock = NSLock()
        var attempts = 0
        var busy = true
        let delivered = expectation(description: "frame after pressure")
        let buffer = MediaDecodePrefetch<Int>(capacity: 1, read: { completion in
            lock.lock(); attempts += 1; let refuse = busy; lock.unlock()
            if refuse { completion(.failure(.busy)) } else { completion(.success(1)); delivered.fulfill() }
        }, seek: { _, done in done(true) })
        buffer.start()
        Thread.sleep(forTimeInterval: 0.3)
        lock.lock(); let starved = attempts; busy = false; lock.unlock()
        XCTAssertLessThanOrEqual(starved, 20)
        XCTAssertGreaterThanOrEqual(starved, 4)
        wait(for: [delivered], timeout: 1)
        buffer.close()
    }

    func testStarvedReadAheadBacksOffInsteadOfPolling() {
        let lock = NSLock()
        var attempts = 0
        var busy = true
        let delivered = expectation(description: "frame after pressure")
        let reader = MediaDecodeBufferedReader<Int>(capacity: 1, read: { completion in
            lock.lock(); attempts += 1; let refuse = busy; lock.unlock()
            completion(refuse ? .failure(.busy) : .success(1))
        }, seek: { _, done in done(true) })
        reader.start()
        Thread.sleep(forTimeInterval: 0.3)
        lock.lock(); let starved = attempts; busy = false; lock.unlock()
        XCTAssertLessThanOrEqual(starved, 20)
        XCTAssertGreaterThanOrEqual(starved, 4)
        reader.read { result in
            if case .success(1) = result { delivered.fulfill() }
        }
        wait(for: [delivered], timeout: 1)
        reader.close()
    }

    func testRefusedVideoOpenFailsBeforeStreamProbing() throws {
        let data = try fixture("h264")
        let accepted = RecordingInput(data: data)
        let acceptedReservations = RecordingReservations(accept: { _ in true })
        let decoder = withExtendedLifetime((accepted, acceptedReservations)) {
            MDDecoderOpenInputWithBudget(Unmanaged.passUnretained(accepted).toOpaque(), Int64(data.count), recordingRead, true, false, false, Unmanaged.passUnretained(acceptedReservations).toOpaque(), recordingReserve)
        }
        XCTAssertNotNil(decoder)
        MDDecoderClose(decoder)
        let refused = RecordingInput(data: data)
        let refusedReservations = RecordingReservations(accept: { _ in false })
        let none = withExtendedLifetime((refused, refusedReservations)) {
            MDDecoderOpenInputWithBudget(Unmanaged.passUnretained(refused).toOpaque(), Int64(data.count), recordingRead, true, false, false, Unmanaged.passUnretained(refusedReservations).toOpaque(), recordingReserve)
        }
        XCTAssertNil(none)
        XCTAssertEqual(refusedReservations.requests.count, 1)
        XCTAssertEqual(refusedReservations.requests[0].output, 0)
        XCTAssertEqual(refusedReservations.requests[0].bytes, acceptedReservations.requests[0].bytes)
        XCTAssertGreaterThanOrEqual(acceptedReservations.requests.count, 2)
        XCTAssertLessThanOrEqual(refused.bytes, accepted.bytes)
        XCTAssertEqual(MDDecoderReservingOutputBytes(), 0)
    }

    func testHardwareDecodeShrinksTheWorkingReservation() throws {
        let data = try fixture("h264")
        let input = RecordingInput(data: data)
        let reservations = RecordingReservations(accept: { _ in true })
        guard let decoder = withExtendedLifetime((input, reservations), {
            MDDecoderOpenInputWithBudget(Unmanaged.passUnretained(input).toOpaque(), Int64(data.count), recordingRead, true, true, false, Unmanaged.passUnretained(reservations).toOpaque(), recordingReserve)
        }) else { return XCTFail("open failed") }
        defer { MDDecoderClose(decoder) }
        var hardwareFrames = 0
        var softwareFrames = 0
        for _ in 0 ..< 4 {
            var frame = MDDecodedFrame()
            let status = withExtendedLifetime((input, reservations)) { MDDecoderRead(decoder, &frame) }
            guard status == 1 else { break }
            if frame.hardwareAccelerated { hardwareFrames += 1 } else { softwareFrames += 1 }
            MDDecodedFrameRelease(&frame)
        }
        XCTAssertGreaterThan(hardwareFrames + softwareFrames, 0)
        let info = MDDecoderGetInfo(decoder)
        let pixels = Int64((Int(info.width) + 63) & ~63) * Int64((Int(info.height) + 63) & ~63)
        let software = try XCTUnwrap(reservations.requests.map(\.bytes).max())
        let last = try XCTUnwrap(reservations.requests.last)
        XCTAssertGreaterThan(last.output, 0)
        XCTAssertTrue(reservations.requests.dropLast().allSatisfy { $0.output == 0 })
        if softwareFrames == 0 {
            XCTAssertEqual(last.bytes, pixels * 4 + Int64(2 * mebibyte))
            XCTAssertLessThan(last.bytes, software)
        } else {
            XCTAssertEqual(last.bytes, software)
        }
    }

    func testSoftwareDecodeKeepsTheSoftwareReservation() throws {
        let data = try fixture("h264")
        let input = RecordingInput(data: data)
        let reservations = RecordingReservations(accept: { _ in true })
        guard let decoder = withExtendedLifetime((input, reservations), {
            MDDecoderOpenInputWithBudget(Unmanaged.passUnretained(input).toOpaque(), Int64(data.count), recordingRead, true, false, false, Unmanaged.passUnretained(reservations).toOpaque(), recordingReserve)
        }) else { return XCTFail("open failed") }
        MDDecoderClose(decoder)
        let values = Set(reservations.requests.map(\.bytes))
        XCTAssertEqual(values.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(reservations.requests.last).output, 0)
    }
}
