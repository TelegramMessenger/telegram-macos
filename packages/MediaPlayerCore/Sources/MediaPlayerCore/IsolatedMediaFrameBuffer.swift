import Foundation
import CoreMedia
import SwiftSignalKit
import TelegramMediaPlayer

enum DecodedMediaTrackEvent {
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
    let extraDecodedVideoFrames: [MediaTrackFrame]
    let timestamp: CMTime

    init(buffers: DecodedMediaPlaybackBuffers, extraDecodedVideoFrames: [MediaTrackFrame], timestamp: CMTime) {
        self.buffers = buffers
        self.extraDecodedVideoFrames = extraDecodedVideoFrames
        self.timestamp = timestamp
    }
}

protocol MediaPlayerTrackFrameBuffer: AnyObject {
    var startTime: CMTime { get }
    var duration: CMTime { get }
    var rotationAngle: Double { get }
    var aspect: Double { get }
    var statusUpdated: () -> Void { get set }
    var hasFrames: Bool { get }
    var hasFailed: Bool { get }
    func takeFrame() -> MediaTrackFrameResult
    func status(at timestamp: Double) -> MediaTrackFrameBufferStatus
}

extension MediaTrackFrameBuffer: MediaPlayerTrackFrameBuffer {
    var hasFailed: Bool { false }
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
    private let type: MediaTrackFrameType
    private let maximumDecodedFrames: Int
    private let consumed: () -> Void
    private var frames: [MediaTrackFrame] = []
    private var sinkIndex: Int?
    private var bufferedUntil: Double?
    private var ended = false
    private(set) var hasFailed = false
    private var waiting = false
    let startTime: CMTime
    let duration: CMTime
    let rotationAngle: Double
    let aspect: Double
    var statusUpdated: () -> Void = {}

    init(decodedFrameSource: DecodedMediaFrameSource, type: MediaTrackFrameType, startTime: CMTime, duration: CMTime, rotationAngle: Double, aspect: Double, maximumDecodedFrames: Int, consumed: @escaping () -> Void) {
        self.frameSource = decodedFrameSource
        self.type = type
        self.startTime = startTime
        self.duration = duration
        self.rotationAngle = rotationAngle
        self.aspect = aspect
        self.maximumDecodedFrames = max(1, min(256, maximumDecodedFrames))
        self.consumed = consumed
        sinkIndex = frameSource.addEventSink { [weak self] event in
            guard let self, !self.hasFailed else { return }
            switch event {
            case let .decodedFrames(frames):
                for frame in frames where frame.type == self.type {
                    guard self.frames.count < self.maximumDecodedFrames else { break }
                    self.frames.append(frame)
                    self.bufferedUntil = max(self.bufferedUntil ?? 0, CMTimeAdd(frame.position, frame.duration).seconds)
                }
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

    var hasFrames: Bool { !frames.isEmpty }

    func takeFrame() -> MediaTrackFrameResult {
        guard !frames.isEmpty else { return ended ? .finished : .noFrames }
        let frame = frames.removeFirst()
        consumed()
        return .frame(frame)
    }

    func status(at timestamp: Double) -> MediaTrackFrameBufferStatus {
        guard !hasFailed else { return .buffering(progress: 0) }
        if ended {
            return .finished(at: bufferedUntil ?? duration.seconds)
        }
        var lowWater = type == .video ? 0.03 : 2.0
        var stall = type == .video ? 0.01 : 1.0
        let highWater = type == .video ? 0.15 : 3.0
        if let first = frames.first, first.duration.seconds.isFinite, first.duration.seconds > 0 {
            lowWater = min(lowWater, first.duration.seconds * Double(max(1, maximumDecodedFrames / 2)))
            stall = min(stall, lowWater / 2)
        }
        let buffered = (bufferedUntil ?? timestamp) - timestamp
        if buffered < lowWater {
            frameSource.generateFrames(until: timestamp + highWater, types: [type])
            if buffered > stall && !waiting { return .full(until: timestamp + highWater) }
            waiting = true
            return .buffering(progress: max(0, buffered / lowWater))
        }
        waiting = false
        return .full(until: timestamp + max(0, buffered - lowWater))
    }
}
