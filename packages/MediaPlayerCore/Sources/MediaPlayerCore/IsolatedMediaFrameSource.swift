import LottiePlayer
import Foundation
import CoreMedia
import AudioToolbox
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramMediaPlayer
import MediaDecodeXPC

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
    private let buffer: DecodedFrameBuffer<MediaTrackFrame>
    private let consumed: () -> Void
    private var sinkIndex: Int?
    private let type: MediaTrackFrameType
    var hasFailed: Bool { buffer.hasFailed }
    var hasFrames: Bool { buffer.count > 0 }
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
        self.buffer = DecodedFrameBuffer(video: type == .video, capacity: maximumDecodedFrames)
        self.consumed = consumed
        sinkIndex = frameSource.addEventSink { [weak self] event in
            guard let self, !self.hasFailed else { return }
            switch event {
            case let .decodedFrame(frame, endTime):
                guard frame.type == type, self.buffer.append(frame, endTime: endTime) else { return }
            case let .decodedFrames(frames):
                let previousCount = self.buffer.count
                for frame in frames where frame.type == type {
                    if !self.buffer.append(frame, endTime: CMTimeAdd(frame.position, frame.duration).seconds) { break }
                }
                guard self.buffer.count != previousCount else { return }
            case .decodedFailure:
                self.buffer.fail()
            case let .decodedEndOfStream(track):
                guard track == type else { return }
                self.buffer.finish()
            }
            self.statusUpdated()
        }
    }

    deinit {
        if let sinkIndex { frameSource.removeEventSink(sinkIndex) }
    }

    func takeFrame() -> MediaTrackFrameResult {
        guard let frame = buffer.take() else { return buffer.ended ? .finished : .noFrames }
        consumed()
        return .frame(frame)
    }

    func status(at timestamp: Double) -> MediaTrackFrameBufferStatus {
        let status = buffer.status(at: timestamp, duration: duration.seconds, frameDuration: { $0.duration.seconds }) { target in
            frameSource.generateFrames(until: target, types: [type])
        }
        switch status {
        case let .buffering(progress): return .buffering(progress: progress)
        case let .full(until): return .full(until: until)
        case let .finished(end): return .finished(at: end)
        }
    }
}

final class IsolatedMediaFrameSource: DecodedMediaFrameSource {
    private final class Track {
        let stream: MediaDecodeStream
        let type: MediaTrackFrameType
        let capacity: Int
        var credits: Int
        var pending = false
        var ended = false
        var requestedUntil: Double = 0
        var decodedUntil: Double = 0
        var first = true
        var busyAttempts = 0
        var initialFrame: MediaTrackFrame?

        init(stream: MediaDecodeStream, type: MediaTrackFrameType) {
            self.stream = stream; self.type = type
            capacity = type == .video ? 4 : 256
            credits = capacity
        }

        deinit { stream.close() }
    }

    private let queue: Queue
    private let postbox: Postbox
    private let location: MediaResourceUserLocation
    private let contentType: MediaResourceUserContentType
    private let reference: MediaResourceReference
    private let resourceSize: Int64?
    private let videoEnabled: Bool
    private let audioEnabled: Bool
    private let streamable: Bool
    private let preferSoftwareDecoding: Bool
    private let fetchAutomatically: Bool
    private let dataDisposable = MetaDisposable()
    private let fetchDisposable = MetaDisposable()
    private let sinks = Bag<(DecodedMediaTrackEvent) -> Void>()
    private var audio: Track?
    private var video: Track?
    private var input: IsolatedMediaResourceInput?
    private var generation: UInt64 = 0
    private var target = CMTime.zero
    private var opening = 0
    private var failed = false
    private var seekCompletion: ((Bool) -> Void)?

    private let filterFrames: ContentFilterVideoFrames?

    init(queue: Queue, postbox: Postbox, userLocation: MediaResourceUserLocation, userContentType: MediaResourceUserContentType, resourceReference: MediaResourceReference, streamable: Bool, video: Bool, audio: Bool = true, preferSoftwareDecoding: Bool, fetchAutomatically: Bool, resourceSize: Int64? = nil, appliesContentFilter: Bool = true) {
        self.filterFrames = appliesContentFilter ? ContentFilterVideoFrames() : nil
        self.queue = queue; self.postbox = postbox; self.location = userLocation
        self.contentType = userContentType; self.reference = resourceReference
        self.videoEnabled = video; self.audioEnabled = audio || !video; self.fetchAutomatically = fetchAutomatically
        self.streamable = streamable
        self.preferSoftwareDecoding = preferSoftwareDecoding
        self.resourceSize = resourceSize.flatMap { $0 > 0 ? $0 : nil }
    }

    deinit {
        dataDisposable.dispose()
        fetchDisposable.dispose()
        input?.cancel()
    }

    func addEventSink(_ f: @escaping (DecodedMediaTrackEvent) -> Void) -> Int {
        let index = sinks.add(f)
        if failed { f(.decodedFailure); return index }
        if audio?.ended == true { f(.decodedEndOfStream(.audio)) }
        if video?.ended == true { f(.decodedEndOfStream(.video)) }
        return index
    }
    func removeEventSink(_ index: Int) { sinks.remove(index) }

    private func emit(_ event: DecodedMediaTrackEvent) {
        for sink in sinks.copyItems() { sink(event) }
    }

    func generateFrames(until timestamp: Double, types: [MediaTrackFrameType]) {
        guard opening == 0 else { return }
        for type in types {
            guard let track = type == .audio ? audio : video else { continue }
            track.requestedUntil = max(track.requestedUntil, timestamp)
            pump(track)
        }
    }

    func seek(timestamp: Double) -> Signal<QueueLocalObject<DecodedMediaFrameSourceSeekResult>, MediaFrameSourceSeekError> {
        Signal { [weak self] subscriber in
            guard let self else { subscriber.putError(.generic); return EmptyDisposable }
            self.generation &+= 1
            self.failed = false
            self.dataDisposable.set(nil)
            self.fetchDisposable.set(nil)
            self.input?.cancel()
            self.input = nil
            let generation = self.generation
            let hardware = !self.preferSoftwareDecoding
            self.audio = nil; self.video = nil
            self.target = CMTime(seconds: max(0, timestamp), preferredTimescale: 1_000_000)
            self.seekCompletion = { [weak self] success in
                guard success else { subscriber.putError(.generic); return }
                guard let self, self.generation == generation else { return }
                let result = QueueLocalObject(queue: self.queue, generate: { [weak self] in
                    guard let self else { return DecodedMediaFrameSourceSeekResult(buffers: DecodedMediaPlaybackBuffers(audioBuffer: nil, videoBuffer: nil), extraDecodedVideoFrames: [], timestamp: .zero) }
                    let buffers = DecodedMediaPlaybackBuffers(audioBuffer: self.audio.map(self.makeBuffer), videoBuffer: self.video.map(self.makeBuffer))
                    let videoStart = self.video?.initialFrame.flatMap { Self.videoSeekTime(for: $0, target: self.target) }
                    let starts = [self.audio?.initialFrame?.position, videoStart].compactMap { $0 }
                    let timestamp = self.target > .zero ? videoStart ?? starts.min() ?? self.target : starts.min() ?? self.target
                    return DecodedMediaFrameSourceSeekResult(buffers: buffers, extraDecodedVideoFrames: [], timestamp: timestamp)
                })
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            if let size = self.resourceSize ?? self.reference.resource.size, size > 0 {
                let input = IsolatedMediaResourceInput(postbox: self.postbox, reference: self.reference, size: size, location: self.location, contentType: self.contentType, fetchAutomatically: self.fetchAutomatically || self.streamable)
                self.input = input
                self.open(generation: generation) { audio, completion in
                    MediaDecodeClient.shared.open(input: input, size: size, identity: input.identity, audio: audio, hardware: hardware, completion: completion)
                }
            } else {
                if self.fetchAutomatically || self.streamable {
                    self.fetchDisposable.set(fetchedMediaResource(mediaBox: self.postbox.mediaBox, userLocation: self.location, userContentType: self.contentType, reference: self.reference, statsCategory: .generic).start())
                }
                self.dataDisposable.set((self.postbox.mediaBox.resourceData(self.reference.resource)
                    |> filter { $0.complete }
                    |> take(1)
                    |> deliverOn(self.queue)).start(next: { [weak self] data in
                        guard let self, self.generation == generation else { return }
                        self.open(generation: generation) { audio, completion in
                            openIsolatedMedia(path: data.storagePath, audio: audio, hardware: hardware, completion: completion)
                        }
                    }))
            }
            return ActionDisposable { [weak self] in
                self?.queue.async { [weak self] in
                    guard let self, self.generation == generation, self.seekCompletion != nil else { return }
                    self.generation &+= 1
                    self.seekCompletion = nil
                    self.audio = nil; self.video = nil
                    self.dataDisposable.set(nil); self.fetchDisposable.set(nil)
                    self.input?.cancel()
                    self.input = nil
                }
            }
        }
    }

    private typealias Open = (Bool, @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) -> Void

    private func open(generation: UInt64, using open: @escaping Open) {
        let types: [MediaTrackFrameType] = videoEnabled ? (audioEnabled ? [.audio, .video] : [.video]) : [.audio]
        opening = types.count
        for type in types { openTrack(type, generation: generation, attempt: 0, using: open) }
    }

    private func openTrack(_ type: MediaTrackFrameType, generation: UInt64, attempt: Int, using open: @escaping Open) {
        guard generation == self.generation else { return }
        open(type == .audio) { [weak self] result in
            guard let self else {
                if case let .success(stream) = result { stream.close() }
                return
            }
            self.queue.async { [weak self] in
                guard let self, generation == self.generation else {
                    if case let .success(stream) = result { stream.close() }
                    return
                }
                switch result {
                case .failure(.missingTrack): self.opened(nil, generation: generation)
                case .failure(.busy), .failure(.interrupted), .failure(.unavailable):
                    guard attempt < 100 else { self.fail(); return }
                    self.queue.after(min(0.1, 0.002 * pow(2, Double(min(attempt, 6))))) { [weak self] in
                        self?.openTrack(type, generation: generation, attempt: attempt + 1, using: open)
                    }
                case .failure: self.fail()
                case let .success(stream):
                    let track = Track(stream: stream, type: type)
                    if type == .audio { self.audio = track } else { self.video = track }
                    if CMTimeCompare(self.target, .zero) > 0 {
                        stream.seek(to: self.target) { [weak self, weak track] accepted in
                            self?.queue.async { [weak self, weak track] in
                                guard let self, let track, self.generation == generation else { return }
                                if accepted { self.prepare(track, generation: generation) }
                                else { self.fail() }
                            }
                        }
                    } else {
                        self.prepare(track, generation: generation)
                    }
                }
            }
        }
    }

    static func videoSeekTime(for frame: MediaTrackFrame, target: CMTime) -> CMTime? {
        let start = frame.position
        if target <= .zero || start >= target { return start }
        let end = CMTimeAdd(start, frame.duration)
        return end.isNumeric && end > target ? target : nil
    }

    private func prepare(_ track: Track, generation: UInt64, busyAttempt: Int = 0) {
        track.stream.read { [weak self, weak track] result in
            self?.queue.justDispatch { [weak self, weak track] in
                guard let self, let track, self.generation == generation else { return }
                switch result {
                case .failure(.busy):
                    self.queue.after(isolatedReadBusyDelay(busyAttempt)) { [weak self, weak track] in
                        guard let self, let track, self.generation == generation else { return }
                        self.prepare(track, generation: generation, busyAttempt: busyAttempt + 1)
                    }
                case let .success(output?):
                    let frame: MediaTrackFrame?
                    switch output {
                    case let .video(value): frame = isolatedMediaTrackFrame(value, filterFrames: self.filterFrames)
                    case let .audio(value): frame = isolatedMediaAudioTrackFrame(value, reset: true)
                    }
                    guard let frame, frame.type == track.type else { self.fail(); return }
                    let expired = track.type == .video
                        ? Self.videoSeekTime(for: frame, target: self.target) == nil
                        : self.target > .zero && CMTimeAdd(frame.position, frame.duration) <= self.target
                    if expired {
                        self.prepare(track, generation: generation)
                        return
                    }
                    track.initialFrame = frame
                    self.opened(track, generation: generation)
                case .success(nil):
                    track.ended = true
                    self.opened(track, generation: generation)
                case .failure:
                    self.fail()
                }
            }
        }
    }

    private func opened(_ track: Track?, generation: UInt64) {
        guard self.generation == generation else { return }
        if let track {
            track.requestedUntil = target.seconds
            track.decodedUntil = target.seconds
            track.stream.setStateHandler { [weak self, weak track] state in
                self?.queue.async { [weak self, weak track] in
                    guard let self, let track, self.generation == generation else { return }
                    if case .failed = state { self.fail() }
                }
            }
        }
        opening -= 1
        guard opening == 0 else { return }
        let completion = seekCompletion
        seekCompletion = nil
        completion?(audio != nil || video != nil)
    }

    private func makeBuffer(_ track: Track) -> DecodedMediaTrackFrameBuffer {
        let info = track.stream.info
        let aspect = track.type == .video && info.height > 0 ? Double(info.width) / Double(info.height) : 1
        return DecodedMediaTrackFrameBuffer(decodedFrameSource: self, type: track.type, duration: info.duration, rotationAngle: info.rotationRadians, aspect: aspect, maximumDecodedFrames: track.capacity, consumed: { [weak self, weak track] in
            guard let self, let track else { return }
            track.credits = min(track.capacity, track.credits + 1)
            self.pump(track)
        })
    }

    private func fail() {
        guard !failed else { return }
        failed = true
        generation &+= 1
        audio?.stream.close()
        video?.stream.close()
        audio = nil
        video = nil
        dataDisposable.set(nil)
        fetchDisposable.set(nil)
        input?.cancel()
        input = nil
        let completion = seekCompletion
        seekCompletion = nil
        emit(.decodedFailure)
        completion?(false)
    }

    private func finish(_ track: Track) {
        guard !track.ended else { return }
        track.ended = true
        emit(.decodedEndOfStream(track.type))
    }

    private func deliver(_ frame: MediaTrackFrame, endTime: Double, to track: Track) {
        track.first = false
        track.decodedUntil = max(track.decodedUntil, endTime)
        track.credits -= 1
        emit(.decodedFrame(frame, endTime: endTime))
    }

    private func pump(_ track: Track) {
        guard !track.pending, !track.ended, track.credits > 0, track.decodedUntil < track.requestedUntil else { return }
        if let frame = track.initialFrame {
            track.initialFrame = nil
            deliver(frame, endTime: CMTimeAdd(frame.position, frame.duration).seconds, to: track)
            pump(track)
            return
        }
        track.pending = true
        let generation = self.generation
        track.stream.read { [weak self, weak track] result in
            guard let self else { return }
            self.queue.justDispatch { [weak self, weak track] in
                guard let self, let track, self.generation == generation else { return }
                switch result {
                case .success(nil):
                    track.pending = false
                    self.finish(track)
                case .failure(.busy):
                    let delay = isolatedReadBusyDelay(track.busyAttempts)
                    track.busyAttempts += 1
                    self.queue.after(delay) { [weak self, weak track] in
                        guard let self, let track, self.generation == generation else { return }
                        track.pending = false
                        self.pump(track)
                    }
                case .failure: self.fail()
                case let .success(output?):
                    track.pending = false
                    track.busyAttempts = 0
                    let frame: MediaTrackFrame?
                    switch output {
                    case let .video(value): frame = isolatedMediaTrackFrame(value, filterFrames: self.filterFrames)
                    case let .audio(value): frame = isolatedMediaAudioTrackFrame(value, reset: track.first)
                    }
                    guard let frame, frame.type == track.type else { self.fail(); return }
                    let end = CMTimeAdd(frame.position, frame.duration)
                    if CMTimeCompare(end, self.target) > 0 {
                        self.deliver(frame, endTime: end.seconds, to: track)
                    }
                    self.pump(track)
                }
            }
        }
    }
}

private func isolatedReadBusyDelay(_ attempt: Int) -> Double {
    min(0.032, 0.002 * pow(2, Double(min(max(0, attempt), 4)))) * Double.random(in: 0.75 ... 1.25)
}

private let isolatedAudioFormat = makeIsolatedAudioFormat()

private func makeIsolatedAudioFormat() -> CMAudioFormatDescription? {
    var description = AudioStreamBasicDescription(mSampleRate: 44100, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr else { return nil }
    return format
}

public func isolatedMediaAudioTrackFrame(_ frame: MediaDecodeAudioFrame, reset: Bool) -> MediaTrackFrame? {
    guard !frame.data.isEmpty, frame.sampleCount > 0, frame.sampleRate == 44100, frame.channels == 2, let format = isolatedAudioFormat ?? makeIsolatedAudioFormat() else { return nil }
    var block: CMBlockBuffer?
    guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: frame.data.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: frame.data.count, flags: 0, blockBufferOut: &block) == noErr, let block else { return nil }
    let status = frame.data.withUnsafeBytes { bytes in
        CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count)
    }
    var sample: CMSampleBuffer?
    guard status == noErr, CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frame.sampleCount, presentationTimeStamp: frame.pts, packetDescriptions: nil, sampleBufferOut: &sample) == noErr, let sample else { return nil }
    return MediaTrackFrame(type: .audio, sampleBuffer: sample, resetDecoder: reset, decoded: true)
}
