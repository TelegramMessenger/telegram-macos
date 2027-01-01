import LottiePlayer
import Foundation
import MediaPlayerAudio
import SwiftSignalKit
import TelegramCore
import MediaDecodeXPC
import TelegramRust

final class IsolatedMediaFrameSource {
    private typealias Open = (Bool, @escaping (Result<MediaDecodeStream, MediaDecodeError>) -> Void) -> Void

    private weak var player: MediaPlayerContext?
    private let queue: Queue
    private let generation: UInt64
    private let filterFrames: ContentFilterVideoFrames?
    private let dataDisposable = MetaDisposable()
    private let fetchDisposable = MetaDisposable()
    private var input: IsolatedMediaResourceInput?
    private var open: Open?
    private var audio: MediaDecodeStream?
    private(set) var video: MediaDecodeStream?
    private var samples: [PCMAudioChunk?]
    private var pictures: [MediaTrackFrame?]

    init(player: MediaPlayerContext, order: TelegramPlayerOrder, queue: Queue, decoder: MediaDecodeClient, engine: TelegramEngine, location: MediaResourceUserLocation,
         contentType: MediaResourceUserContentType, reference: MediaResourceReference, hardware: Bool, fetch: Bool,
         resourceSize: Int64?, appliesContentFilter: Bool) {
        self.player = player
        self.queue = queue
        generation = order.generation
        filterFrames = appliesContentFilter ? ContentFilterVideoFrames() : nil
        samples = Array(repeating: nil, count: order.audio == TelegramPlayerOpenStream ? Int(order.audio_slots) : 0)
        pictures = Array(repeating: nil, count: order.video == TelegramPlayerOpenStream ? Int(order.video_slots) : 0)

        if let size = resourceSize.flatMap({ $0 > 0 ? $0 : nil }) ?? reference.resource.size, size > 0 {
            let input = IsolatedMediaResourceInput(engine: engine, reference: reference, size: size, location: location,
                                                  contentType: contentType, fetchAutomatically: fetch)
            self.input = input
            open = { audio, completion in
                decoder.open(input: input, size: size, identity: input.identity, audio: audio, hardware: hardware, completion: completion)
            }
            perform(order)
        } else {
            if fetch {
                fetchDisposable.set(engine.resources.fetch(reference: reference, userLocation: location, userContentType: contentType).start())
            }
            dataDisposable.set((engine.resources.data(resource: EngineMediaResource(reference.resource))
                |> filter { $0.isComplete }
                |> take(1)
                |> deliverOn(queue)).start(next: { [weak self] data in
                    guard let self else { return }
                    self.open = { audio, completion in
                        openIsolatedMedia(path: data.storagePath, audio: audio, hardware: hardware, completion: completion)
                    }
                    self.perform(order)
                }))
        }
    }

    deinit {
        dataDisposable.dispose()
        fetchDisposable.dispose()
        input?.cancel()
    }

    func perform(_ order: TelegramPlayerOrder) {
        guard order.generation == generation else { return }
        if order.audio == TelegramPlayerOpenStream { request(order.audio, TelegramPlayerAudio, order) }
        if order.video != TelegramPlayerNoRequest { request(order.video, TelegramPlayerVideo, order) }
        if order.audio != TelegramPlayerNoRequest && order.audio != TelegramPlayerOpenStream { request(order.audio, TelegramPlayerAudio, order) }
    }

    private func request(_ action: TelegramPlayerRequest, _ track: TelegramPlayerTrack, _ order: TelegramPlayerOrder) {
        if order.delay > 0 {
            let jitter = action == TelegramPlayerRead ? Double.random(in: 0.75 ... 1.25) : 1
            queue.after(order.delay * jitter) { [weak self] in self?.run(action, track, order.position) }
        } else {
            run(action, track, order.position)
        }
    }

    private func run(_ action: TelegramPlayerRequest, _ track: TelegramPlayerTrack, _ target: Double) {
        let sound = track == TelegramPlayerAudio
        let stream = sound ? audio : video
        switch action {
        case TelegramPlayerOpenStream:
            open?(sound) { [weak self, queue] result in
                queue.async { [weak self] in
                    guard let self else {
                        if case let .success(stream) = result { stream.close() }
                        return
                    }
                    switch result {
                    case .failure(.missingTrack):
                        self.reply(TelegramPlayerMissing, track)
                    case .failure(.busy), .failure(.interrupted), .failure(.unavailable):
                        self.reply(TelegramPlayerBusy, track)
                    case .failure:
                        self.reply(TelegramPlayerError, track)
                    case let .success(stream):
                        if sound { self.audio = stream } else { self.video = stream }
                        stream.setStateHandler { [weak self] state in
                            if case .failed = state {
                                queue.async { [weak self] in self?.reply(TelegramPlayerError, track) }
                            }
                        }
                        self.reply(TelegramPlayerOpened, track, duration: stream.info.durationSeconds)
                    }
                }
            }
        case TelegramPlayerSeekStream:
            stream?.seek(toSeconds: target, preferredTimescale: 1_000_000) { [weak self, queue] accepted in
                queue.async { [weak self] in self?.reply(accepted ? TelegramPlayerSought : TelegramPlayerError, track) }
            }
        case TelegramPlayerRead:
            stream?.read { [weak self, queue] result in
                queue.justDispatch { [weak self] in self?.read(result, track) }
            }
        default:
            break
        }
    }

    private func read(_ result: Result<MediaDecodeOutput?, MediaDecodeError>, _ track: TelegramPlayerTrack) {
        switch result {
        case .failure(.busy):
            reply(TelegramPlayerBusy, track)
        case .success(nil):
            reply(TelegramPlayerEof, track)
        case let .success(.video(value)?) where track == TelegramPlayerVideo:
            guard let frame = isolatedMediaTrackFrame(value, filterFrames: filterFrames) else { return reply(TelegramPlayerError, track) }
            reply(TelegramPlayerFrame, track, start: frame.positionSeconds, end: frame.endSeconds, duration: frame.durationSeconds, picture: frame)
        case let .success(.audio(value)?) where track == TelegramPlayerAudio:
            guard let chunk = isolatedMediaAudioChunk(value) else { return reply(TelegramPlayerError, track) }
            reply(TelegramPlayerFrame, track, start: chunk.startSeconds, end: chunk.endSeconds, duration: chunk.endSeconds - chunk.startSeconds, sound: chunk)
        default:
            reply(TelegramPlayerError, track)
        }
    }

    func reply(_ event: TelegramPlayerEvent, _ track: TelegramPlayerTrack, start: Double = 0, end: Double = 0, duration: Double = 0,
               picture: MediaTrackFrame? = nil, sound: PCMAudioChunk? = nil) {
        guard let player else { return }
        let order = player.step(event, generation: generation, track: track, value: start, end: end, duration: duration)
        if order.transfer == TelegramPlayerSlot {
            if let picture { pictures[Int(order.slot)] = picture }
            if let sound { samples[Int(order.slot)] = sound }
        }
        player.apply(order)
    }

    func takeVideo() -> MediaTrackFrameResult {
        guard let player else { return .noFrames }
        let order = player.step(TelegramPlayerTake, generation: generation, track: TelegramPlayerVideo)
        switch order.transfer {
        case TelegramPlayerReset: return .restoreState(frames: [], atSeconds: 0, soft: false)
        case TelegramPlayerFinished: return .finished
        case TelegramPlayerSlot:
            let index = Int(order.slot)
            let frame = pictures[index]
            pictures[index] = nil
            perform(order)
            return frame.map(MediaTrackFrameResult.frame) ?? .skipFrame
        default: return .noFrames
        }
    }

    func takeAudio() -> PCMAudioResult {
        guard let player else { return .noFrames }
        let order = player.step(TelegramPlayerTake, generation: generation, track: TelegramPlayerAudio)
        switch order.transfer {
        case TelegramPlayerFinished: return .finished
        case TelegramPlayerSlot:
            let index = Int(order.slot)
            let chunk = samples[index]
            samples[index] = nil
            perform(order)
            return chunk.map(PCMAudioResult.frame) ?? .skipFrame
        default: return .noFrames
        }
    }
}

func isolatedMediaAudioChunk(_ frame: MediaDecodeAudioFrame) -> PCMAudioChunk? {
    guard !frame.data.isEmpty, frame.sampleCount > 0, frame.sampleRate == PCMAudioChunk.sampleRate, frame.channels == PCMAudioChunk.channels else { return nil }
    return PCMAudioChunk(samples: frame.data, sampleIndex: frame.presentationSampleIndex(rate: Int32(PCMAudioChunk.sampleRate)),
                         startSeconds: frame.presentationTimeSeconds, endSeconds: frame.endTimeSeconds)
}
