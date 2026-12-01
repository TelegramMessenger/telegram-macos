import XCTest
import AVFoundation
import SwiftSignalKit

enum ReadResult { case frame(CMSampleBuffer), waitingForMoreData, endOfStream, error }
final class Reader {
    var results: [ReadResult]
    var reads = 0
    init(_ results: [ReadResult]) { self.results = results }
    func readSampleBuffer() -> ReadResult { reads += 1; return results.isEmpty ? .waitingForMoreData : results.removeFirst() }
}
struct ChunkMediaPlayerPart { typealias Id = Int }
final class LoadedPart {
    final class Media {
        var reader: Reader?
        var isFinished = false
        var didBeginReading = false
        let offset = 0.0
        init(_ reader: Reader) { self.reader = reader }
    }
    final class MediaData {
        var video: Media?
        var audio: Media?
        init(video: Media? = nil, audio: Media? = nil) { self.video = video; self.audio = audio }
    }
}
func createSampleBuffer(fromSampleBuffer sample: CMSampleBuffer, withTimeOffset: CMTime, duration: CMTime?) -> CMSampleBuffer? { sample }
final class Renderer: AVSampleBufferDisplayLayer {
    var enqueued = 0
    var removed = 0
    var stops = 0
    override var isReadyForMoreMediaData: Bool { true }
    override func enqueue(_ sampleBuffer: CMSampleBuffer) { enqueued += 1 }
    override func flushAndRemoveImage() { removed += 1 }
    override func stopRequestingMediaData() { stops += 1 }
}
final class Target {
    var stopped = false
    var flushed = false
    func stopRequestingMediaData() { stopped = true }
    func flush() { flushed = true }
    func flushAndRemoveImage() { flushed = true }
    var sampleBufferRenderer: Target { self }
}
final class Synchronizer {
    var rate: Float = 1
    func setRate(_ rate: Float, time: CMTime) { self.rate = rate }
}
final class Source {
    var playing: Bool?
    func updatePlaybackState(seekTimestamp: Double, position: Double, isPlaying: Bool) { playing = isPlaying }
}
final class Box<T> {
    var value: T
    init(_ value: T) { self.value = value }
    func with(_ f: (T) -> Void) { f(value) }
}
struct MediaPlayerStatus: Equatable {
    enum Status { case paused }
    init(generationTimestamp: Double, duration: Double, dimensions: CGSize, timestamp: Double, baseRate: Double, volume: Float, seekId: Int, status: Status) {}
}
__TIMING__
__DATA__
final class ChunkMediaPlayerV2 {
    var hasFailed = false
    var seekId = 7
    let renderGeneration = Atomic<Int>(value: 7)
    var isPlaying = true
    var pendingSeekTimestamp: Double? = 2
    var pendingVideoFrameTimestamp: Double? = 2
    var pendingVideoFramePresentation: Int? = 1
    var pendingContinuePlaybackAfterSeekToTimestamp: Double? = 2
    var shouldNotifySeeked = true
    var renderSynchronizerRate = 1.0
    let renderSynchronizer = Synchronizer()
    var videoIsRequestingMediaData = true
    var audioIsRequestingMediaData = true
    let videoRenderer = Target()
    let audioRenderer: Target? = Target()
    let source = Source()
    let seekTimestamp = 2.0
    var partsStateDisposable: Disposable?
    var updateTimer: Foundation.Timer?
    var loadedParts: [Int] = [1, 2]
    let loadedPartsMediaData = Box(LoadedPartsMediaData())
    let statusPromise = ValuePromise<MediaPlayerStatus>()
    let videoDimensions = CGSize(width: 10, height: 10)
    let baseRate = 1.0
    let volume: Float = 1
    let partsState = (duration: Optional(10.0), content: 0)
    func synchronizerCurrentTime() -> CMTime { CMTime(value: 2, timescale: 1) }
__METHODS__
__FAIL__
}
final class ChunkFailureTests: XCTestCase {
    func sample() -> CMSampleBuffer {
        var result: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: nil, sampleCount: 0, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &result)
        return result!
    }
    func testTerminalTrackFailureDiscardsAllSegmentsAndOtherTrack() {
        for video in [false, true] {
            let data = LoadedPartsMediaData()
            let bad = LoadedPart.Media(Reader([.error]))
            let healthy = LoadedPart.Media(Reader([.frame(sample())]))
            let following = LoadedPart.Media(Reader([.frame(sample())]))
            data.ids = [1, 2]
            data.parts = [1: LoadedPart.MediaData(video: video ? bad : healthy, audio: video ? healthy : bad), 2: LoadedPart.MediaData(video: following, audio: following)]
            let target = Renderer()
            let generation = Atomic<Int>(value: 7)
            _ = ChunkMediaPlayerV2.fillRendererBuffer(bufferTarget: target, loadedPartsMediaData: data, isVideo: video, videoSeekTimestamp: nil, generation: generation, expectedGeneration: 7)
            _ = ChunkMediaPlayerV2.fillRendererBuffer(bufferTarget: target, loadedPartsMediaData: data, isVideo: !video, videoSeekTimestamp: nil, generation: generation, expectedGeneration: 7)
            XCTAssertEqual(target.enqueued, 0)
            XCTAssertTrue(data.parts.isEmpty)
            XCTAssertFalse(bad.isFinished, "Failure was converted to successful EOF")
        }
    }
    func testSuccessfulEOFStillAdvancesToTheNextSegment() {
        let data = LoadedPartsMediaData()
        let first = LoadedPart.Media(Reader([.endOfStream]))
        let next = LoadedPart.Media(Reader([.frame(sample())]))
        data.ids = [1, 2]
        data.parts = [1: LoadedPart.MediaData(video: first), 2: LoadedPart.MediaData(video: next)]
        let renderer = Renderer()
        _ = ChunkMediaPlayerV2.fillRendererBuffer(bufferTarget: renderer, loadedPartsMediaData: data, isVideo: true, videoSeekTimestamp: nil, generation: Atomic(value: 7), expectedGeneration: 7)
        XCTAssertEqual(renderer.enqueued, 1)
        XCTAssertTrue(first.isFinished)
        XCTAssertEqual(data.parts.count, 2)
    }
    func testFailureStopsClocksClearsImageAndRejectsStaleCallbacks() {
        let player = ChunkMediaPlayerV2()
        player.failPlayback(seekId: 6)
        XCTAssertFalse(player.hasFailed)
        player.failPlayback(seekId: 7)
        XCTAssertTrue(player.hasFailed)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.renderSynchronizer.rate, 0)
        XCTAssertTrue(player.videoRenderer.stopped)
        XCTAssertTrue(player.videoRenderer.flushed)
        XCTAssertTrue(player.audioRenderer!.stopped)
        XCTAssertTrue(player.audioRenderer!.flushed)
        XCTAssertNil(player.pendingVideoFrameTimestamp)
        XCTAssertTrue(player.loadedParts.isEmpty)
        XCTAssertNotEqual(player.renderGeneration.with { $0 }, 7)
        XCTAssertEqual(player.source.playing, false)
    }
}
