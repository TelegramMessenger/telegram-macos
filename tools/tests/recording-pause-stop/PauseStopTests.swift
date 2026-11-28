import Foundation
import CoreGraphics
import CoreMedia
import SwiftSignalKit
import XCTest

enum MediaType { case video }
final class Track {
    var timeRange: CMTimeRange
    init(_ seconds: Double) { timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 1000)) }
}
class AVAsset {
    var duration: CMTime
    var video: Track?
    init(_ seconds: Double) {
        duration = CMTime(seconds: seconds, preferredTimescale: 1000)
        video = seconds > 0 ? Track(seconds) : nil
    }
    func tracks(withMediaType: MediaType) -> [Track] { video.map { [$0] } ?? [] }
}
var assets: [String: AVAsset] = [:]
final class AVURLAsset: AVAsset {
    init(url: URL) {
        let source = assets[url.path] ?? AVAsset(0)
        super.init(0)
        duration = source.duration
        video = source.video
    }
}
final class AVMutableComposition: AVAsset {
    var inserted: [AVAsset] = []
    init() { super.init(0) }
    func insertTimeRange(_ range: CMTimeRange, of asset: AVAsset, at: CMTime) throws {
        inserted.append(asset)
        duration = CMTimeAdd(duration, range.duration)
        video = Track(duration.seconds)
    }
}
__HELPERS__

final class Export {
    var subscribers: [Subscriber<String?, NoError>] = []
    var signal: Signal<String?, NoError> {
        Signal { [weak self] subscriber in
            self?.subscribers.append(subscriber)
            return EmptyDisposable
        }
    }
    func send(_ value: String?) { subscribers.forEach { $0.putNext(value) } }
}
var exports: [Export] = []
var exportAssets: [AVAsset] = []
func passthroughExport(asset: AVAsset, name: String) -> Signal<String?, NoError> {
    exportAssets.append(asset)
    let export = Export()
    exports.append(export)
    return export.signal
}
func removeFile(at: String) {}
extension String {
    var duration: Double { assets[self]?.duration.seconds ?? .nan }
    func takePath() -> String? { self }
    func discard() {}
}

final class ManualQueue {
    let queue = 0
    var pending: [() -> Void] = []
    func async(_ f: @escaping () -> Void) { pending.append(f) }
    func drain() {
        while !pending.isEmpty {
            let current = pending
            pending = []
            current.forEach { $0() }
        }
    }
}

let TGMediaVideoConversionPresetVideoMessage = 0
enum TGMediaVideoConversionPresetSettings {
    static func audioSettings(for preset: Int, bitrate: Int32) -> [String: Any] { [:] }
    static func maximumSize(for preset: Int) -> CGSize { CGSize(width: 240, height: 240) }
    static func videoSettings(for preset: Int, dimensions: CGSize, bitrate: Int32) -> [String: Any] { [:] }
}

final class TGVideoCameraMovieRecorder {
    enum State { case idle, preparing, recording, finishing, finished }
    var state = State.idle
    var frames: Double = 0
    let url: URL
    weak var delegate: VideoRecorderPipeline?
    init(url: URL, delegate: VideoRecorderPipeline, callbackQueue: Int) {
        self.url = url
        self.delegate = delegate
    }
    func addAudioTrack(withSourceFormatDescription: Int?, settings: [String: Any]) {}
    func addVideoTrack(withSourceFormatDescription: Int?, transform: CGAffineTransform, settings: [String: Any]) {}
    func prepareToRecord() {
        if state == .idle { state = .preparing }
    }
    func finishPreparing() {
        guard state == .preparing else { return }
        state = .recording
        delegate?.movieRecorderDidFinishPreparing(self)
    }
    func finishRecording() {
        if state == .recording { state = .finishing }
    }
    func completeFinish() {
        guard state == .finishing else { return }
        state = .finished
        assets[url.path] = AVAsset(frames)
        delegate?.movieRecorderDidFinishRecording(self)
    }
    func videoDuration() -> Double { frames }
}

struct ChatRecordingPreviewData {
    let path: String
    let duration: Double
    let waveform: Int?
    let thumb: Int?
}
enum VideoCameraRecordingStatus {
    case idle, startingRecording, recording, madeThumbnail, stoppingRecording, failed
    case finishRecording(path: String, duration: Int, id: Int64?, thumb: Int?)
    case paused(info: ChatRecordingPreviewData)
    case stopped(thumb: Int?)
}
final class Upload {
    let id: Int64 = 42
    func fileDidChangedSize(_ value: Bool) {}
}
final class Output {
    func setSampleBufferDelegate(_ delegate: Int?, queue: Int?) {}
}
var nextPaths = ["/b.mp4", "/c.mp4", "/d.mp4"]
func temporaryMediaPath(_ name: String, _ ext: String) -> String { nextPaths.removeFirst() }

final class VideoRecorderPipeline {
    static let queue = ManualQueue()
    let config = (audioBitrate: 64, videoBitrate: 300)
    let path = "/a.mp4"
    let url = URL(fileURLWithPath: "/a.mp4")
    var currentURL = URL(fileURLWithPath: "/a.mp4")
    var recorder: TGVideoCameraMovieRecorder!
    var outputAudioFormatDescription: Int? = 1
    var outputVideoFormatDescription: Int? = 1
    let videoOutput = Output()
    let audioOutput = Output()
    var status: VideoCameraRecordingStatus = .idle
    var segments: [URL] = []
    var derivedFiles: [String] = []
    var composedFile: String?
    var compositionRequestId = UUID()
    let composeDisposable = MetaDisposable()
    var sentPath: String?
    var isDiscarded = false
    var completedDuration: Double = 0
    var lastSegmentDuration: Double = 0
    var isPaused = false
    var renderingEnabled = false
    var recorderPreparing = false
    var finishAfterPrepare = false
    var finishPending = false
    var resultDuration = 0
    var liveUploading: Upload? = Upload()
    var thumbnail: Int?

    init() {
        recorder = TGVideoCameraMovieRecorder(url: url, delegate: self, callbackQueue: VideoRecorderPipeline.queue.queue)
    }

__METHODS__
}

final class PauseStopTests: XCTestCase {
    override func setUp() {
        super.setUp()
        assets = [:]
        exports = []
        exportAssets = []
        nextPaths = ["/b.mp4", "/c.mp4", "/d.mp4"]
        VideoRecorderPipeline.queue.pending = []
    }

    func drain() { VideoRecorderPipeline.queue.drain() }

    func recordingPipeline(frames: Double) -> VideoRecorderPipeline {
        let pipeline = VideoRecorderPipeline()
        pipeline.configureRecorderTracks()
        pipeline.recorder.finishPreparing()
        drain()
        pipeline.renderingEnabled = true
        pipeline.status = .recording
        pipeline.recorder.frames = frames
        return pipeline
    }

    func pausedPipeline(frames: Double) -> VideoRecorderPipeline {
        let pipeline = recordingPipeline(frames: frames)
        pipeline.pause()
        drain()
        pipeline.recorder.completeFinish()
        drain()
        guard case .paused = pipeline.status else {
            XCTFail("not paused: \(pipeline.status)")
            return pipeline
        }
        return pipeline
    }

    func testSendRightAfterPauseKeepsTheFirstSegment() {
        let pipeline = recordingPipeline(frames: 3)
        let recorder = pipeline.recorder!
        pipeline.pause()
        drain()
        XCTAssertEqual(recorder.state, .finishing)
        pipeline.stop()
        drain()
        recorder.completeFinish()
        drain()
        guard case let .finishRecording(path, duration, _, _) = pipeline.status else {
            return XCTFail("\(pipeline.status)")
        }
        XCTAssertEqual(path, "/a.mp4")
        XCTAssertEqual(duration, 3)
    }

    func testSendRightAfterPauseKeepsTheLastSegment() {
        let pipeline = pausedPipeline(frames: 2)
        pipeline.resume()
        drain()
        pipeline.recorder.finishPreparing()
        drain()
        pipeline.recorder.frames = 3
        pipeline.pause()
        drain()
        pipeline.stop()
        drain()
        pipeline.recorder.completeFinish()
        drain()
        XCTAssertEqual((exportAssets.last as? AVMutableComposition)?.inserted.map { $0.duration.seconds }, [2, 3])
        assets["/joined.mp4"] = AVAsset(5)
        exports.last?.send("/joined.mp4")
        drain()
        guard case let .finishRecording(path, duration, _, _) = pipeline.status else {
            return XCTFail("\(pipeline.status)")
        }
        XCTAssertEqual(path, "/joined.mp4")
        XCTAssertEqual(duration, 5)
    }

    func testSendRightAfterPauseOfATooShortRecordingDiscardsIt() {
        let pipeline = recordingPipeline(frames: 0.2)
        pipeline.pause()
        drain()
        pipeline.stop()
        drain()
        pipeline.recorder.completeFinish()
        drain()
        guard case .stopped = pipeline.status else {
            return XCTFail("\(pipeline.status)")
        }
    }

    func testPauseWhilePreparingAfterResumePausesOncePrepared() {
        let pipeline = pausedPipeline(frames: 2)
        pipeline.resume()
        drain()
        let recorder = pipeline.recorder!
        XCTAssertEqual(recorder.state, .preparing)
        pipeline.pause()
        drain()
        recorder.finishPreparing()
        drain()
        XCTAssertEqual(recorder.state, .finishing)
        recorder.completeFinish()
        drain()
        guard case let .paused(info) = pipeline.status else {
            return XCTFail("\(pipeline.status)")
        }
        XCTAssertEqual(info.path, "/a.mp4")
        XCTAssertEqual(info.duration, 2)
        XCTAssertEqual(pipeline.segments.map(\.path), ["/a.mp4"])
    }

    func testStopWhilePreparingAfterResumeSendsTheEarlierSegments() {
        let pipeline = pausedPipeline(frames: 2)
        pipeline.resume()
        drain()
        let recorder = pipeline.recorder!
        pipeline.stop()
        drain()
        recorder.finishPreparing()
        drain()
        recorder.completeFinish()
        drain()
        guard case let .finishRecording(path, duration, _, _) = pipeline.status else {
            return XCTFail("\(pipeline.status)")
        }
        XCTAssertEqual(path, "/a.mp4")
        XCTAssertEqual(duration, 2)
    }

    func testPauseWhilePreparingTheFirstSegmentIsIgnored() {
        let pipeline = VideoRecorderPipeline()
        pipeline.configureRecorderTracks()
        pipeline.renderingEnabled = true
        pipeline.status = .recording
        pipeline.pause()
        drain()
        XCTAssertFalse(pipeline.isPaused)
        pipeline.recorder.finishPreparing()
        drain()
        XCTAssertEqual(pipeline.recorder.state, .recording)
        pipeline.recorder.frames = 2
        pipeline.pause()
        drain()
        XCTAssertEqual(pipeline.recorder.state, .finishing)
    }

    func testResumeWaitsForThePendingFinish() {
        let pipeline = recordingPipeline(frames: 2)
        let recorder = pipeline.recorder!
        pipeline.pause()
        drain()
        pipeline.resume()
        drain()
        XCTAssertTrue(pipeline.recorder === recorder)
        recorder.completeFinish()
        drain()
        XCTAssertEqual(pipeline.segments.map(\.path), ["/a.mp4"])
    }

    func testDuplicateStopAndLateFinishOnlyComposeOnce() {
        let pipeline = recordingPipeline(frames: 3)
        let recorder = pipeline.recorder!
        pipeline.pause()
        drain()
        pipeline.stop()
        pipeline.stop()
        drain()
        recorder.completeFinish()
        drain()
        pipeline.movieRecorderDidFinishRecording(recorder)
        drain()
        XCTAssertEqual(pipeline.segments, [recorder.url])
        guard case let .finishRecording(_, duration, _, _) = pipeline.status else {
            return XCTFail("Expected the current recording to finish")
        }
        XCTAssertEqual(duration, 3)
    }

    func testDiscardBeforeRecorderFailureRemainsStopped() {
        let pipeline = recordingPipeline(frames: 2)
        pipeline.pause()
        drain()
        pipeline.dispose()
        drain()
        pipeline.movieRecorder(pipeline.recorder, didFailWithError: NSError(domain: "test", code: 1))
        guard case .stopped = pipeline.status else {
            return XCTFail("A discarded recording must remain stopped")
        }
    }
}
