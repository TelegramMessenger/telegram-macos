import XCTest
import CoreMedia
import SwiftSignalKit
@testable import MediaInput

final class LocalTestDecoder: MediaTrackFrameDecoder {
    func send(frame: MediaTrackDecodableFrame) -> Bool { false }
    func decode() -> MediaTrackFrame? { nil }
    func takeQueuedFrame() -> MediaTrackFrame? { nil }
    func takeRemainingFrame() -> MediaTrackFrame? { nil }
    func reset() {}
    func sendEndToDecoder() -> Bool { true }
}

final class LocalTestSource: MediaFrameSource {
    let queue: Queue
    var sought: Double?
    lazy var buffer: MediaTrackFrameBuffer? = MediaTrackFrameBuffer(frameSource: self, decoder: LocalTestDecoder(), type: .audio, startTime: .zero, duration: CMTime(value: 12, timescale: 1), rotationAngle: 0, aspect: 1)
    init(queue: Queue) { self.queue = queue }
    func addEventSink(_ f: @escaping (MediaTrackEvent) -> Void) -> Int { 1 }
    func removeEventSink(_ index: Int) {}
    func generateFrames(until timestamp: Double, types: [MediaTrackFrameType]) {}
    func seek(timestamp: Double) -> Signal<QueueLocalObject<MediaFrameSourceSeekResult>, MediaFrameSourceSeekError> {
        sought = timestamp
        return .single(QueueLocalObject(queue: queue, generate: {
            MediaFrameSourceSeekResult(buffers: MediaPlaybackBuffers(audioBuffer: self.buffer, videoBuffer: nil), extraDecodedVideoFrames: [], timestamp: CMTime(value: 7, timescale: 1))
        }))
    }
}

final class FrameSourceTests: XCTestCase {
    override func setUp() {
        MediaDecodeClient.shared.videoOpenResults = []
        MediaDecodeClient.shared.videoOpenCount = 0
    }

    func testBusyVideoOpenKeepsAudioAndRetriesTheMissingAdmission() {
        let video = MediaDecodeStream(outputs: [frame(0)])
        let audio = MediaDecodeStream(outputs: [.success(nil)])
        MediaDecodeClient.shared.videoOpenResults = [.failure(.busy), .failure(.unavailable), .failure(.interrupted)]
        run(video: video, audio: audio) { result, _ in
            XCTAssertNotNil(result.buffers.audioBuffer)
            XCTAssertNotNil(result.buffers.videoBuffer)
            XCTAssertEqual(MediaDecodeClient.shared.videoOpenCount, 4)
            XCTAssertFalse(audio.closed)
        }
    }

    func testMissingVideoTrackAllowsAudioOnlyPlayback() {
        MediaDecodeClient.shared.videoOpenResults = [.failure(.missingTrack)]
        run(video: MediaDecodeStream(outputs: []), audio: MediaDecodeStream(outputs: [.success(nil)])) { result, _ in
            XCTAssertNotNil(result.buffers.audioBuffer)
            XCTAssertNil(result.buffers.videoBuffer)
            XCTAssertEqual(MediaDecodeClient.shared.videoOpenCount, 1)
        }
    }

    func testTerminalVideoOpenCannotPublishAudioOnlyPlayback() {
        MediaDecodeClient.shared.videoOpenResults = [.failure(.poisoned)]
        run(video: MediaDecodeStream(outputs: []), audio: MediaDecodeStream(outputs: [.success(nil)]), expectedFailure: true) { _, _ in }
    }

    func testFailedVideoPrimeCannotPublishAudioOnlyPlayback() {
        run(video: MediaDecodeStream(outputs: [.failure(.rejected)]), audio: MediaDecodeStream(outputs: [.success(nil)]), expectedFailure: true) { _, _ in }
    }

    func testCancellationStopsTransientOpenRetryAndClosesTheAdmittedTrack() {
        let queue = Queue(name: "test.media.cancel-open")
        let audio = MediaDecodeStream(outputs: [.success(nil)])
        MediaDecodeClient.shared.audio = audio
        MediaDecodeClient.shared.video = MediaDecodeStream(outputs: [])
        MediaDecodeClient.shared.videoOpenResults = Array(repeating: .failure(.busy), count: 100)
        let holder = Atomic<IsolatedMediaFrameSource?>(value: nil)
        let disposable = MetaDisposable()
        let done = expectation(description: "cancelled opening")
        queue.async {
            let source = IsolatedMediaFrameSource(queue: queue, postbox: Postbox(), userLocation: .other, userContentType: .other, resourceReference: MediaResourceReference(resource: MediaResource(id: MediaResourceId(stringRepresentation: "cancel-open"))), tempFilePath: nil, limitedFileRange: nil, streamable: true, isSeekable: true, video: true, preferSoftwareDecoding: true, fetchAutomatically: false, resourceSize: 16)
            _ = holder.swap(source)
            disposable.set(source.seek(timestamp: 0).start(next: { _ in XCTFail("partial playback") }, error: { _ in XCTFail("cancelled opening completed") }))
            queue.after(0.01) {
                disposable.dispose()
                queue.async {
                    let attempts = MediaDecodeClient.shared.videoOpenCount
                    _ = holder.swap(nil)
                    queue.after(0.03) {
                        XCTAssertEqual(MediaDecodeClient.shared.videoOpenCount, attempts)
                        XCTAssertTrue(audio.closed)
                        done.fulfill()
                    }
                }
            }
        }
        wait(for: [done], timeout: 1)
    }

    func testLocalPlaybackKeepsTheExactBetaBufferAndSeekResult() {
        let queue = Queue(name: "test.local-frame-source")
        let done = expectation(description: "local seek")
        queue.async {
            let beta = LocalTestSource(queue: queue)
            let adapter = LocalMediaFrameSource(queue: queue, source: beta)
            _ = adapter.seek(timestamp: 6).start(next: { result in
                result.with { value in
                    XCTAssertEqual(beta.sought, 6)
                    XCTAssertTrue(value.buffers.audioBuffer === beta.buffer)
                    XCTAssertNil(value.buffers.videoBuffer)
                    XCTAssertEqual(value.timestamp, CMTime(value: 7, timescale: 1))
                    XCTAssertFalse(value.buffers.audioBuffer?.hasFailed == true)
                    beta.buffer = nil
                    done.fulfill()
                }
            })
        }
        wait(for: [done], timeout: 1)
    }

    func frame(_ time: Int64) -> Result<MediaDecodeOutput?, MediaDecodeError> {
        .success(.video(MediaDecodeVideoFrame(pts: CMTime(value: time, timescale: 1), duration: CMTime(value: 1, timescale: 30))))
    }

    func run(video: MediaDecodeStream?, audio: MediaDecodeStream? = nil, timestamp: Double = 0, expectedFailure: Bool = false, check: @escaping (DecodedMediaFrameSourceSeekResult, IsolatedMediaFrameSource) -> Void) {
        MediaDecodeClient.shared.video = video
        MediaDecodeClient.shared.audio = audio
        let queue = Queue(name: "test.media.frame-source")
        let done = expectation(description: "seek completed")
        let holder = Atomic<IsolatedMediaFrameSource?>(value: nil)
        let disposable = MetaDisposable()
        queue.async {
            let source = IsolatedMediaFrameSource(queue: queue, postbox: Postbox(), userLocation: .other, userContentType: .other, resourceReference: MediaResourceReference(resource: MediaResource(id: MediaResourceId(stringRepresentation: "fixture"))), tempFilePath: nil, limitedFileRange: nil, streamable: true, isSeekable: true, video: video != nil, preferSoftwareDecoding: true, fetchAutomatically: false, resourceSize: 16)
            _ = holder.swap(source)
            disposable.set(source.seek(timestamp: timestamp).start(next: { result in
                XCTAssertFalse(expectedFailure, "Terminal failure published a partial track set")
                result.with { value in check(value, source); done.fulfill() }
            }, error: { _ in
                XCTAssertTrue(expectedFailure, "seek failed")
                XCTAssertTrue(audio == nil || audio?.closed == true)
                done.fulfill()
            }))
        }
        wait(for: [done], timeout: 2)
        let released = expectation(description: "source released")
        queue.async { disposable.dispose(); _ = holder.swap(nil); released.fulfill() }
        wait(for: [released], timeout: 1)
    }

    func testAudioFailureClosesVideoAndDiscardsItsLateReply() {
        let audioFrame = MediaDecodeAudioFrame(data: Data(repeating: 0, count: 1764), sampleCount: 441, sampleRate: 44100, channels: 2, pts: .zero, duration: CMTime(value: 441, timescale: 44100))
        let audio = MediaDecodeStream(outputs: [.success(.audio(audioFrame))])
        let video = MediaDecodeStream(outputs: [frame(0)])
        let failed = expectation(description: "both tracks failed")
        var retained: DecodedMediaFrameSourceSeekResult?
        run(video: video, audio: audio) { result, source in
            retained = result
            video.deferReads = true
            source.generateFrames(until: 1, types: [.video])
            XCTAssertNotNil(video.pending)
            let pending = video.pending
            video.pending = nil
            result.buffers.videoBuffer?.statusUpdated = {
                XCTAssertTrue(audio.closed)
                XCTAssertTrue(video.closed)
                XCTAssertTrue(result.buffers.audioBuffer?.hasFailed == true)
                XCTAssertTrue(result.buffers.videoBuffer?.hasFailed == true)
                XCTAssertFalse(result.buffers.videoBuffer?.hasFrames == true)
                failed.fulfill()
            }
            audio.stateHandler?(.failed(.rejected))
            pending?(self.frame(1))
        }
        wait(for: [failed], timeout: 1)
        XCTAssertFalse(retained?.buffers.videoBuffer?.hasFrames == true)
        retained?.buffers.videoBuffer?.statusUpdated = {}
        retained = nil
    }

    func testReadFailureClearsBufferedFramesWithoutReportingEOF() { exerciseFailure(stateChange: false) }

    func testTerminalStreamStateClearsBufferedFramesWithoutReportingEOF() { exerciseFailure(stateChange: true) }

    private func exerciseFailure(stateChange: Bool) {
        let stream = MediaDecodeStream(outputs: [frame(0), .failure(.rejected)])
        let failed = expectation(description: "failure delivered")
        var retained: DecodedMediaFrameSourceSeekResult?
        var eof = 0
        run(video: stream) { result, source in
            retained = result
            _ = source.addEventSink { event in
                if case .decodedEndOfStream = event { eof += 1 }
            }
            source.generateFrames(until: 0.01, types: [.video])
            XCTAssertTrue(result.buffers.videoBuffer?.hasFrames == true)
            result.buffers.videoBuffer?.statusUpdated = {
                XCTAssertEqual(eof, 0)
                XCTAssertFalse(result.buffers.videoBuffer?.hasFrames == true)
                if case .noFrames? = result.buffers.videoBuffer?.takeFrame() {} else { XCTFail("Failure exposed queued output or successful EOF") }
                XCTAssertTrue(stream.closed)
                failed.fulfill()
            }
            if stateChange { stream.stateHandler?(.failed(.rejected)) }
            else { source.generateFrames(until: 2, types: [.video]) }
        }
        wait(for: [failed], timeout: 1)
        retained?.buffers.videoBuffer?.statusUpdated = {}
        retained = nil
    }

    func testPortraitVideoUsesEncodedAspectForRendererCompensation() {
        run(video: MediaDecodeStream(outputs: [frame(0)])) { result, _ in
            XCTAssertEqual(result.buffers.videoBuffer?.aspect ?? 0, 16.0 / 9.0, accuracy: 0.00001)
            XCTAssertEqual(result.buffers.videoBuffer?.rotationAngle, Double.pi / 2)
        }
    }

    func testSampleAspectDoesNotReplaceEncodedGeometry() {
        var info = MediaDecodeInfo()
        info.width = 720; info.height = 576; info.sampleAspectRatio = 16.0 / 15.0
        run(video: MediaDecodeStream(info: info, outputs: [frame(0)])) { result, _ in
            XCTAssertEqual(result.buffers.videoBuffer?.aspect ?? 0, 720.0 / 576.0, accuracy: 0.00001)
        }
    }

    func testNonzeroFirstPTSStartsClockAndPreservesFirstFrame() {
        let stream = MediaDecodeStream(outputs: [frame(100), frame(101)])
        run(video: stream) { result, source in
            XCTAssertEqual(result.timestamp, CMTime(value: 100, timescale: 1))
            source.generateFrames(until: 100.1, types: [.video])
            if case let .frame(frame)? = result.buffers.videoBuffer?.takeFrame() {
                XCTAssertEqual(frame.position, CMTime(value: 100, timescale: 1))
            } else { XCTFail("initial decoded frame was lost") }
        }
    }

    func testSeekUsesFirstDecodedPTSAtOrAfterTarget() {
        run(video: MediaDecodeStream(outputs: [frame(10), frame(11)]), timestamp: 10.5) { result, _ in
            XCTAssertEqual(result.timestamp, CMTime(value: 11, timescale: 1))
        }
    }

    func testBusyInitialReadRetriesWithoutFailingSeek() {
        run(video: MediaDecodeStream(outputs: [.failure(.busy), frame(100)])) { result, _ in
            XCTAssertEqual(result.timestamp, CMTime(value: 100, timescale: 1))
        }
    }

    func testAudioOnlyClockUsesActualPCMStart() {
        let audio = MediaDecodeAudioFrame(data: Data(repeating: 0, count: 1764), sampleCount: 441, sampleRate: 44100, channels: 2, pts: CMTime(value: 100, timescale: 1), duration: CMTime(value: 441, timescale: 44100))
        run(video: nil, audio: MediaDecodeStream(outputs: [.success(.audio(audio))])) { result, _ in
            XCTAssertEqual(result.timestamp, audio.pts)
            XCTAssertEqual(result.buffers.audioBuffer?.aspect, 1)
        }
    }

    func testEmptyStreamStillCompletesAndSignalsEOF() {
        run(video: MediaDecodeStream(outputs: [.success(nil)])) { result, _ in
            XCTAssertEqual(result.timestamp.seconds, 0)
            if case .finished? = result.buffers.videoBuffer?.takeFrame() {} else { XCTFail("empty stream did not finish") }
        }
    }

    func testCancelledPrimeCannotCompleteAReplacedSeek() {
        let queue = Queue(name: "test.media.cancel-prime")
        let ready = expectation(description: "first read pending")
        let cancelled = expectation(description: "cancelled read ignored")
        let stream = MediaDecodeStream(outputs: [])
        stream.deferReads = true
        MediaDecodeClient.shared.video = stream
        MediaDecodeClient.shared.audio = nil
        let holder = Atomic<IsolatedMediaFrameSource?>(value: nil)
        let disposable = MetaDisposable()
        queue.async {
            let source = IsolatedMediaFrameSource(queue: queue, postbox: Postbox(), userLocation: .other, userContentType: .other, resourceReference: MediaResourceReference(resource: MediaResource(id: MediaResourceId(stringRepresentation: "cancel"))), tempFilePath: nil, limitedFileRange: nil, streamable: true, isSeekable: true, video: true, preferSoftwareDecoding: true, fetchAutomatically: false, resourceSize: 16)
            _ = holder.swap(source)
            disposable.set(source.seek(timestamp: 0).start(next: { _ in XCTFail("cancelled seek delivered") }))
            queue.async { ready.fulfill() }
        }
        wait(for: [ready], timeout: 1)
        disposable.dispose()
        queue.async {
            stream.pending?(self.frame(100))
            stream.pending = nil
            queue.async { _ = holder.swap(nil); cancelled.fulfill() }
        }
        wait(for: [cancelled], timeout: 1)
    }
}
