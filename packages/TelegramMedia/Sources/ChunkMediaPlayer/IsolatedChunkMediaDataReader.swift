import LottiePlayer
import Foundation
import SwiftSignalKit
import protocol TelegramMediaPlayer.MediaDataReader
import enum TelegramMediaPlayer.MediaDataReaderReadSampleBufferResult
import MediaPlayerCore
import MediaDecodeXPC

protocol IsolatedMediaReaderStream: AnyObject {
    var info: MediaDecodeInfo { get }
    func read(completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void)
    func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void)
    func setStateHandler(_ handler: @escaping (MediaDecodeStreamState) -> Void)
    func close()
}

extension MediaDecodeStream: IsolatedMediaReaderStream {}

final class IsolatedChunkMediaDataReader: MediaDataReader {
    private let queue: Queue
    private let isVideo: Bool
    private let updated: () -> Void
    private var stream: IsolatedMediaReaderStream?
    private var prefetch: MediaDecodePrefetch<MediaTrackFrame, Double>?
    private var failure: MediaDecodeError?
    private var waiting = false
    private var openInterruptions = 0
    private var openBusyAttempts = 0
    private var readBusy = MediaDecodeBackoff(initial: 0.002, maximum: 0.032)
    private(set) var isOpening = true

    var hasVideo: Bool { isVideo && failure == nil }
    var hasAudio: Bool { !isVideo && failure == nil }
    private(set) var videoRotationAngle: Double = 0

    private let filterFrames: ContentFilterVideoFrames?

    init(queue: Queue, isVideo: Bool, startAt: Double, appliesContentFilter: Bool = true, updated: @escaping () -> Void, open: @escaping (@escaping (Result<IsolatedMediaReaderStream, MediaDecodeError>) -> Void) -> Void) {
        self.filterFrames = appliesContentFilter ? ContentFilterVideoFrames() : nil
        self.queue = queue
        self.isVideo = isVideo
        self.updated = updated
        openStream(startAt: startAt, open: open)
    }

    private func openStream(startAt: Double, open: @escaping (@escaping (Result<IsolatedMediaReaderStream, MediaDecodeError>) -> Void) -> Void) {
        let queue = self.queue
        open { [weak self] result in
            queue.async { [weak self] in
                guard let self else {
                    if case let .success(stream) = result { stream.close() }
                    return
                }
                switch result {
                case let .failure(error):
                    let delay: Double
                    switch error {
                    case .busy:
                        delay = min(0.1, 0.01 * pow(2.0, Double(min(self.openBusyAttempts, 4))))
                        self.openBusyAttempts += 1
                    case .interrupted, .unavailable:
                        guard self.openInterruptions < 3 else { self.fail(error); return }
                        self.openInterruptions += 1
                        delay = 0.05 * Double(self.openInterruptions)
                    default: self.fail(error); return
                    }
                    queue.after(delay) { [weak self] in self?.openStream(startAt: startAt, open: open) }
                case let .success(stream):
                    self.stream = stream
                    self.videoRotationAngle = stream.info.rotationRadians
                    stream.setStateHandler { [weak self, weak stream] state in
                        queue.async { [weak self, weak stream] in
                            guard let self, let stream, self.stream === stream else { return }
                            if case let .failed(error) = state { self.fail(error) }
                        }
                    }
                    let ready = { [weak self, weak stream] (accepted: Bool) in
                        queue.async { [weak self, weak stream] in
                            guard let self, let stream, self.failure == nil else { return }
                            guard accepted else { self.fail(.rejected); return }
                            self.isOpening = false
                            let prefetch = MediaDecodePrefetch<MediaTrackFrame, Double>(capacity: self.isVideo ? 4 : 32, read: { [weak self] completion in
                                self?.read(completion)
                            }, seek: { [weak stream] seconds, completion in
                                guard let stream else { completion(false); return }
                                stream.seek(toSeconds: seconds, preferredTimescale: 1_000_000, completion: completion)
                            })
                            self.prefetch = prefetch
                            prefetch.start()
                            self.updated()
                        }
                    }
                    if startAt.isFinite && startAt > 0 {
                        stream.seek(toSeconds: startAt, preferredTimescale: 1_000_000, completion: ready)
                    } else {
                        ready(true)
                    }
                }
            }
        }
    }

    deinit {
        prefetch?.close()
        stream?.close()
    }

    private func fail(_ error: MediaDecodeError) {
        guard failure == nil else { return }
        failure = error
        isOpening = false
        prefetch?.close()
        stream?.close()
        stream = nil
        updated()
    }

    private func read(_ completion: @escaping (Result<MediaTrackFrame?, MediaDecodeError>) -> Void) {
        guard failure == nil, let stream else { completion(.failure(failure ?? .closed)); return }
        stream.read { [weak self] result in
            guard let self else { completion(.failure(.closed)); return }
            self.queue.justDispatch { [weak self] in
                guard let self, self.failure == nil else { completion(.failure(.closed)); return }
                if case .failure(.busy) = result {
                    self.queue.after(self.readBusy.next()) { [weak self] in
                        guard let self else { completion(.failure(.closed)); return }
                        self.read(completion)
                    }
                    return
                }
                self.readBusy.reset()
                switch result {
                case let .failure(error):
                    self.stream = nil
                    stream.close()
                    completion(.failure(error))
                case .success(nil):
                    self.stream = nil
                    stream.close()
                    completion(.success(nil))
                case let .success(output?):
                    let frame: MediaTrackFrame?
                    switch output {
                    case let .video(value): frame = self.isVideo ? isolatedMediaTrackFrame(value, filterFrames: self.filterFrames) : nil
                    case let .audio(value): frame = self.isVideo ? nil : isolatedMediaAudioTrackFrame(value, reset: false)
                    }
                    if let frame {
                        completion(.success(frame))
                    } else {
                        self.stream = nil
                        stream.close()
                        completion(.failure(.invalidReply))
                    }
                }
                if self.waiting {
                    self.waiting = false
                    self.updated()
                }
            }
        }
    }

    func readSampleBuffer() -> MediaDataReaderReadSampleBufferResult {
        if failure == .missingTrack { return .endOfStream }
        if failure != nil { return .error }
        guard let prefetch else { waiting = true; return .waitingForMoreData }
        switch prefetch.take() {
        case let .value(frame): return .frame(frame.sampleBuffer)
        case .waiting: waiting = true; return .waitingForMoreData
        case .end: return .endOfStream
        case let .failed(error):
            failure = error
            return error == .missingTrack ? .endOfStream : .error
        }
    }
}
