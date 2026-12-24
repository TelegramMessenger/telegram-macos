import CoreMedia
import LottiePlayer
import SwiftSignalKit

enum MediaTrackFrameBufferStatus {
    case buffering(progress: Double)
    case full(until: Double)
    case finished(at: Double)
}

enum MediaTrackFrameResult {
    case noFrames
    case skipFrame
    case restoreState(frames: [MediaTrackFrame], atTimestamp: CMTime, soft: Bool)
    case frame(MediaTrackFrame)
    case finished
}

enum MediaFrameSourceSeekError {
    case generic
}

extension MediaTrackFrame {
    var position: CMTime { CMSampleBufferGetPresentationTimeStamp(sampleBuffer) }
    var duration: CMTime { CMSampleBufferGetDuration(sampleBuffer) }
}

enum DecodedMediaTrackEvent {
    case decodedFrame(MediaTrackFrame, endTime: Double)
    case decodedFrames([MediaTrackFrame])
    case decodedEndOfStream(MediaTrackFrameType)
    case decodedFailure
}

protocol DecodedMediaFrameSource: AnyObject {
    func addEventSink(_ f: @escaping (DecodedMediaTrackEvent) -> Void) -> Int
    func removeEventSink(_ index: Int)
    func generateFrames(until timestamp: Double, types: [MediaTrackFrameType])
    func seek(timestamp: Double) -> Signal<QueueLocalObject<DecodedMediaFrameSourceSeekResult>, MediaFrameSourceSeekError>
}

final class DecodedMediaFrameSourceSeekResult {
    let buffers: DecodedMediaPlaybackBuffers
    private let extraDecodedVideoFrames: [MediaTrackFrame]
    let timestamp: CMTime

    func videoPreroll(isInitial: Bool) -> ([MediaTrackFrame], CMTime)? {
        isInitial && extraDecodedVideoFrames.isEmpty ? nil : (extraDecodedVideoFrames, timestamp)
    }

    init(buffers: DecodedMediaPlaybackBuffers, extraDecodedVideoFrames: [MediaTrackFrame], timestamp: CMTime) {
        self.buffers = buffers
        self.extraDecodedVideoFrames = extraDecodedVideoFrames
        self.timestamp = timestamp
    }
}

protocol MediaPlayerTrackFrameBuffer: AnyObject {
    var duration: CMTime { get }
    var rotationAngle: Double { get }
    var aspect: Double { get }
    var statusUpdated: () -> Void { get set }
    var hasFrames: Bool { get }
    var hasFailed: Bool { get }
    func takeFrame() -> MediaTrackFrameResult
    func status(at timestamp: Double) -> MediaTrackFrameBufferStatus
}

final class DecodedMediaPlaybackBuffers {
    let audioBuffer: MediaPlayerTrackFrameBuffer?
    let videoBuffer: MediaPlayerTrackFrameBuffer?

    init(audioBuffer: MediaPlayerTrackFrameBuffer?, videoBuffer: MediaPlayerTrackFrameBuffer?) {
        self.audioBuffer = audioBuffer
        self.videoBuffer = videoBuffer
    }
}

final class DecodedMediaTrackFrameBuffer: MediaPlayerTrackFrameBuffer {
    private let frameSource: DecodedMediaFrameSource
    private let maximumDecodedFrames: Int
    private let lowWaterFrameCount: Double
    private let consumed: () -> Void
    private var frames: [MediaTrackFrame] = []
    private var sinkIndex: Int?
    private var bufferedUntil: Double?
    private let type: MediaTrackFrameType
    private var ended = false
    private(set) var hasFailed = false
    private var waiting = false
    let duration: CMTime
    let rotationAngle: Double
    let aspect: Double
    var statusUpdated: () -> Void = {}

    init(decodedFrameSource: DecodedMediaFrameSource, type: MediaTrackFrameType, duration: CMTime, rotationAngle: Double, aspect: Double, maximumDecodedFrames: Int, consumed: @escaping () -> Void) {
        self.frameSource = decodedFrameSource
        self.type = type
        self.duration = duration
        self.rotationAngle = rotationAngle
        self.aspect = aspect
        self.maximumDecodedFrames = max(1, min(256, maximumDecodedFrames))
        self.lowWaterFrameCount = Double(max(1, self.maximumDecodedFrames / 2))
        self.consumed = consumed
        sinkIndex = frameSource.addEventSink { [weak self] event in
            guard let self, !self.hasFailed else { return }
            switch event {
            case let .decodedFrame(frame, endTime):
                guard frame.type == self.type, self.frames.count < self.maximumDecodedFrames else { return }
                self.append(frame, endTime: endTime)
            case let .decodedFrames(frames):
                let previousCount = self.frames.count
                for frame in frames where frame.type == self.type {
                    guard self.frames.count < self.maximumDecodedFrames else { break }
                    self.append(frame, endTime: CMTimeAdd(frame.position, frame.duration).seconds)
                }
                guard self.frames.count != previousCount else { return }
            case .decodedFailure:
                self.hasFailed = true
                self.frames.removeAll()
                self.bufferedUntil = nil
                self.ended = false
                self.waiting = false
            case let .decodedEndOfStream(type):
                guard type == self.type else { return }
                self.ended = true
                self.waiting = false
            }
            self.statusUpdated()
        }
    }

    deinit {
        if let sinkIndex { frameSource.removeEventSink(sinkIndex) }
    }

    private func append(_ frame: MediaTrackFrame, endTime: Double) {
        frames.append(frame)
        bufferedUntil = max(bufferedUntil ?? 0, endTime)
    }

    var hasFrames: Bool { !frames.isEmpty }

    func takeFrame() -> MediaTrackFrameResult {
        guard !frames.isEmpty else { return ended ? .finished : .noFrames }
        let frame = frames.remove(at: 0)
        consumed()
        return .frame(frame)
    }

    @inline(__always) private func requestFrames(at timestamp: Double) {
        let highWater = type == .video ? 0.15 : 3.0
        frameSource.generateFrames(until: timestamp + highWater, types: [type])
    }

    func status(at timestamp: Double) -> MediaTrackFrameBufferStatus {
        let needsPriming = bufferedUntil == nil && !ended && !hasFailed
        if needsPriming {
            requestFrames(at: timestamp)
        }
        guard !hasFailed else { return .buffering(progress: 0) }
        if ended {
            return .finished(at: bufferedUntil ?? duration.seconds)
        }
        let decodedEnd = bufferedUntil ?? timestamp
        var lowWater = type == .video ? 0.03 : 2.0
        if let duration = frames.first?.duration.seconds, duration.isFinite, duration > 0 {
            lowWater = min(lowWater, duration * lowWaterFrameCount)
        }
        let buffered = decodedEnd - timestamp
        let refillAt = timestamp + max(0, buffered - lowWater)
        if refillAt <= timestamp && !needsPriming {
            requestFrames(at: timestamp)
        }
        if buffered < lowWater {
            let stall = min(type == .video ? 0.01 : 1.0, lowWater / 2)
            if buffered > stall && !waiting { return .full(until: decodedEnd) }
            waiting = true
            return .buffering(progress: max(0, buffered / lowWater))
        }
        waiting = false
        return .full(until: refillAt > timestamp ? refillAt : decodedEnd)
    }
}
