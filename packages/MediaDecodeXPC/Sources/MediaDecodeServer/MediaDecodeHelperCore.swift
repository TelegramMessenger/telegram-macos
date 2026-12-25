import Foundation
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC
import PlatformServices

public enum MediaDecodeService {
    public static func run() -> Never { MediaDecodeHelperCore().run() }
}

struct MediaDecodeAnswer {
    var reply: MediaDecodeReply
    var surface: MediaDecodeSurface?

    init(_ reply: MediaDecodeReply, surface: MediaDecodeSurface? = nil) { (self.reply, self.surface) = (reply, surface) }
    init(_ status: MediaDecodeReply.Status) { self.init(MediaDecodeReply(status)) }
    init(facts values: [Int64]?) { self = values.map { MediaDecodeAnswer(MediaDecodeReply(.facts, values: $0)) } ?? MediaDecodeAnswer(.rejected) }

    init(_ step: MediaDecodeParkingLane<MediaDecodeAnswer>.Step?) {
        switch step {
        case let .finished(answer): self = answer
        case let .parked(need, partial):
            self = partial ?? MediaDecodeAnswer(.waiting)
            reply.need = need
        case nil: self.init(.rejected)
        }
    }
}

extension MDMediaInfo {
    var words: [Int64] {
        [Int64(width), Int64(height), Int64(sampleRate), Int64(channels), duration, Int64(durationTimescale)]
            + [rotationRadians, sampleAspectRatio, transformA, transformB, transformC, transformD, transformTX, transformTY].map(MediaDecodeWire.word)
            + [1, MediaDecodeWire.word(frameRate)]
    }
}

enum MediaDecodeStreamKind {
    case playback(audio: Bool)
    case picture(Int, Int)
    case probe(MediaDecodeCommand)

    var isAudio: Bool {
        guard case .playback(audio: true) = self else { return false }
        return true
    }
}

final class MediaDecodeHelperCore {
    private let playbacks: MediaDecodeStreamBudget
    private let previews = MediaDecodeStreamBudget(maximum: 8)
    private let video: MediaDecodeSurfaceBudget
    private let audio = MediaDecodeSurfaceBudget(maximumBytes: 128 << 20, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes)
    private let lock = NSLock()
    private var streams: [Int64: MediaDecodeHelperStream] = [:]
    private let encoders = MediaEncodeHelperStreams()

    init(maximum: Int = MediaDecodeLimits.maximumStreams, reservedForAudio: Int = MediaDecodeLimits.audioReservedStreams, residentBytes: @escaping () -> Int = MediaDecodeHelperCore.residentBytes) {
        playbacks = MediaDecodeStreamBudget(maximum: maximum, reservedForAudio: reservedForAudio)
        video = MediaDecodeSurfaceBudget(maximumBytes: 432 << 20, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes, maximumResidentBytes: 448 << 20, residentBytes: residentBytes)
    }

    deinit { streams.values.forEach { $0.close() } }

    func perform(_ command: MediaDecodeCommand, file: FileHandle? = nil) -> MediaDecodeAnswer {
        switch command {
        case .warmUp: return MediaDecodeAnswer(.done)
        case let .open(id, size, sound, hardware, ignoreEditList):
            return start(id, size: size, .playback(audio: sound), hardware: hardware, ignoreEditList: ignoreEditList)
        case let .firstFrame(id, size, width, height): return start(id, size: size, .picture(Int(width), Int(height)))
        case let .read(id, released):
            return with(id) {
                $0.release(released)
                return $0.read()
            }
        case let .supply(id, offset, bytes): return with(id) { settle(id, $0, $0.supply(offset: offset, bytes: bytes)) }
        case let .seek(id, value, timescale, released):
            return with(id) {
                $0.release(released)
                return $0.seek(value, timescale: timescale)
            }
        case let .release(id, frames):
            lock.withLock { streams[id] }?.release(frames)
            return MediaDecodeAnswer(.done)
        case let .close(id):
            close(id)
            return MediaDecodeAnswer(.done)
        case let .encode(id, format): return encoders.open(id, format, budget: video)
        case let .write(id, time, bytes): return encoders.with(id) { $0.write(bytes, time: time) }
        case let .finish(id): return encoders.with(id) { $0.finish() }
        case .artwork, .timing, .metadata: return file.flatMap { facts(command, file: $0) } ?? MediaDecodeAnswer(.rejected)
        }
    }

    func start(_ id: Int64, size: Int64, _ kind: MediaDecodeStreamKind, hardware: Bool = false, ignoreEditList: Bool = false) -> MediaDecodeAnswer {
        guard admit(kind) else { return MediaDecodeAnswer(.busy) }
        let stream = MediaDecodeHelperStream(size: size, kind: kind, budget: kind.isAudio ? audio : video)
        let isNew = lock.withLock { () -> Bool in
            guard streams[id] == nil else { return false }
            streams[id] = stream
            return true
        }
        guard isNew else {
            releaseAdmission(of: kind)
            return MediaDecodeAnswer(.rejected)
        }
        return settle(id, stream, stream.open(hardware: hardware, ignoreEditList: ignoreEditList))
    }

    private func admit(_ kind: MediaDecodeStreamKind) -> Bool {
        guard case let .playback(audio) = kind else { return previews.reserve() }
        return playbacks.reserve(audio: audio)
    }

    private func releaseAdmission(of kind: MediaDecodeStreamKind) {
        if case let .playback(audio) = kind { playbacks.release(audio: audio) } else { previews.release() }
    }

    private func with(_ id: Int64, _ body: (MediaDecodeHelperStream) -> MediaDecodeAnswer) -> MediaDecodeAnswer {
        lock.withLock { streams[id] }.map(body) ?? MediaDecodeAnswer(.unknownStream)
    }

    private func settle(_ id: Int64, _ stream: MediaDecodeHelperStream, _ answer: MediaDecodeAnswer) -> MediaDecodeAnswer {
        if answer.reply.need == nil, !stream.isOpen { close(id) }
        return answer
    }

    private func close(_ id: Int64) {
        encoders.close(id)
        guard let stream = lock.withLock({ streams.removeValue(forKey: id) }) else { return }
        stream.close()
        releaseAdmission(of: stream.kind)
        if video.reservedBytes == 0, audio.reservedBytes == 0 { reclaimMemory() }
    }
}
