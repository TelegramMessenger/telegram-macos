import XCTest
import CoreMedia
import MediaDecodeXPC
@testable import ChunkReaderHarness

final class ReaderTests: XCTestCase {
    func testOpeningAndTemporaryStarvationDoNotBecomeEndOfStream() {
        let queue = Queue()
        let source = StubStream()
        var open: ((Result<IsolatedMediaReaderStream, MediaDecodeError>) -> Void)?
        var updates = 0
        let reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: false, startAt: 0, updated: { updates += 1 }) { open = $0 }
        assertWaiting(reader.readSampleBuffer())
        XCTAssertTrue(reader.isOpening)
        open?(.success(source))
        XCTAssertFalse(reader.isOpening)
        assertWaiting(reader.readSampleBuffer())
        source.complete(.success(.audio(frame(index: 0))))
        XCTAssertGreaterThan(updates, 0)
        assertFrame(reader.readSampleBuffer(), index: 0)
        assertWaiting(reader.readSampleBuffer())
        source.complete(.success(.audio(frame(index: 1))))
        assertFrame(reader.readSampleBuffer(), index: 1)
    }

    func testBusyRetriesAndPreservesFramePosition() {
        let queue = Queue()
        let source = StubStream()
        let reader = IsolatedChunkMediaDataReader(queue: queue, isVideo: false, startAt: 0, updated: {}) { $0(.success(source)) }
        source.complete(.failure(.busy))
        XCTAssertEqual(queue.delayed.count, 1)
        assertWaiting(reader.readSampleBuffer())
        queue.delayed.removeFirst()()
        source.complete(.success(.audio(frame(index: 3))))
        assertFrame(reader.readSampleBuffer(), index: 3)
    }

    func testPrefetchIsBoundedAndEndDrainsQueuedFrames() {
        let source = StubStream()
        let reader = IsolatedChunkMediaDataReader(queue: Queue(), isVideo: false, startAt: 0, updated: {}) { $0(.success(source)) }
        for index in 0..<32 { source.complete(.success(.audio(frame(index: index)))) }
        XCTAssertNil(source.pending)
        for index in 0..<32 {
            assertFrame(reader.readSampleBuffer(), index: index)
            if index == 0 { source.complete(.success(nil)) }
        }
        if case .endOfStream = reader.readSampleBuffer() {} else { XCTFail("queue did not drain") }
    }

    func testSeekCompletesBeforeFramesAreRequested() {
        let source = StubStream()
        let reader = IsolatedChunkMediaDataReader(queue: Queue(), isVideo: false, startAt: 1.5, updated: {}) { $0(.success(source)) }
        XCTAssertEqual(source.seekTime, CMTime(value: 1500000, timescale: 1000000))
        XCTAssertNil(source.pending)
        assertWaiting(reader.readSampleBuffer())
        source.seekReply?(true)
        XCTAssertNotNil(source.pending)
    }

    func testAbsentTrackDoesNotFailASilentVideoOrAnAudioOnlySegment() {
        for isVideo in [false, true] {
            let reader = IsolatedChunkMediaDataReader(queue: Queue(), isVideo: isVideo, startAt: 0, updated: {}) { $0(.failure(.missingTrack)) }
            XCTAssertFalse(reader.isOpening)
            XCTAssertFalse(reader.hasAudio)
            XCTAssertFalse(reader.hasVideo)
            if case .endOfStream = reader.readSampleBuffer() {} else { XCTFail("Absent track must drain without a terminal item failure") }
        }
    }

    func testOpenFailureAndPoisonRemainTerminal() {
        let reader = IsolatedChunkMediaDataReader(queue: Queue(), isVideo: false, startAt: 0, updated: {}) { $0(.failure(.poisoned)) }
        XCTAssertFalse(reader.isOpening)
        XCTAssertFalse(reader.hasAudio)
        if case .error = reader.readSampleBuffer() {} else { XCTFail("poison must fail") }
        let source = StubStream()
        let active = IsolatedChunkMediaDataReader(queue: Queue(), isVideo: false, startAt: 0, updated: {}) { $0(.success(source)) }
        source.state?(.failed(.poisoned))
        if case .error = active.readSampleBuffer() {} else { XCTFail("poison must fail") }
        XCTAssertEqual(source.closeCount, 1)
    }

    func testDestructionClosesStreamAndLateOpen() {
        let source = StubStream()
        var reader: IsolatedChunkMediaDataReader? = IsolatedChunkMediaDataReader(queue: Queue(), isVideo: false, startAt: 0, updated: {}) { $0(.success(source)) }
        XCTAssertNotNil(reader)
        reader = nil
        XCTAssertEqual(source.closeCount, 1)
        var open: ((Result<IsolatedMediaReaderStream, MediaDecodeError>) -> Void)?
        reader = IsolatedChunkMediaDataReader(queue: Queue(), isVideo: false, startAt: 0, updated: {}) { open = $0 }
        reader = nil
        open?(.success(source))
        XCTAssertEqual(source.closeCount, 2)
    }

    func testDestructionDuringSeekDoesNotRetainTheStream() {
        var source: StubStream? = StubStream()
        weak var weakSource = source
        var reader: IsolatedChunkMediaDataReader? = IsolatedChunkMediaDataReader(queue: Queue(), isVideo: false, startAt: 1, updated: {}) { $0(.success(source!)) }
        XCTAssertNotNil(reader)
        reader = nil
        source = nil
        XCTAssertNil(weakSource)
    }

    private func frame(index: Int) -> MediaDecodeAudioFrame {
        MediaDecodeAudioFrame(data: Data(repeating: UInt8(index), count: 1764), sampleCount: 441, sampleRate: 44100, channels: 2, pts: CMTime(value: Int64(index * 441), timescale: 44100), duration: CMTime(value: 441, timescale: 44100))
    }

    private func assertFrame(_ result: MediaDataReaderReadSampleBufferResult, index: Int, file: StaticString = #filePath, line: UInt = #line) {
        if case let .frame(sample) = result {
            XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(sample), CMTime(value: Int64(index * 441), timescale: 44100), file: file, line: line)
            XCTAssertEqual(CMSampleBufferGetNumSamples(sample), 441, file: file, line: line)
        } else { XCTFail("expected frame", file: file, line: line) }
    }

    private func assertWaiting(_ result: MediaDataReaderReadSampleBufferResult, file: StaticString = #filePath, line: UInt = #line) {
        if case .waitingForMoreData = result {} else { XCTFail("expected pending input", file: file, line: line) }
    }
}

private final class StubStream: IsolatedMediaReaderStream {
    let info = MediaDecodeInfo(wire: MediaDecodeWire.encode([0, 0, 44100, 2, 10, 1, 0, Int64(bitPattern: Double(1).bitPattern)]))!
    var pending: ((Result<MediaDecodeOutput?, MediaDecodeError>) -> Void)?
    var seekTime: CMTime?
    var seekReply: ((Bool) -> Void)?
    var state: ((MediaDecodeStreamState) -> Void)?
    var closeCount = 0
    func read(completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) { XCTAssertNil(pending); pending = completion }
    func seek(to time: CMTime, completion: @escaping (Bool) -> Void) { seekTime = time; seekReply = completion }
    func setStateHandler(_ handler: @escaping (MediaDecodeStreamState) -> Void) { state = handler }
    func close() { closeCount += 1 }
    func complete(_ result: Result<MediaDecodeOutput?, MediaDecodeError>) {
        let callback = pending
        pending = nil
        XCTAssertNotNil(callback)
        callback?(result)
    }
}
