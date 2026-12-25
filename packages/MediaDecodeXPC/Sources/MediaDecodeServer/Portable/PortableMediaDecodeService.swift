import Foundation
import IsolatedProcess
import MediaDecodeValidation
import MediaDecodeXPC
import PlatformServices

public final class PortableMediaDecodeService {
    private let budget: MediaDecodeStreamBudget
    private let previews = MediaDecodeStreamBudget(maximum: 8)
    private let video = MediaDecodeSurfaceBudget(maximumBytes: 432 << 20, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes)
    private let audio = MediaDecodeSurfaceBudget(maximumBytes: 128 << 20, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes)
    private let lock = NSLock()
    private var streams: [Int64: PortableMediaStream] = [:]

    init(maximum: Int = MediaDecodeLimits.maximumStreams, reservedForAudio: Int = MediaDecodeLimits.audioReservedStreams) {
        budget = MediaDecodeStreamBudget(maximum: maximum, reservedForAudio: reservedForAudio)
    }

    deinit { streams.values.forEach { $0.close() } }

    public static func run() -> Never {
        ProcessIsolatedHelper.run(.mediaDecode, work: PortableMediaDecodeService().answer)
    }

    func answer(_ request: IsolatedHelperRequest, isCancelled _: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        guard let kind = MediaDecodeCommand.Kind(request.operation), let command = MediaDecodePortableCommand(kind, request.payload) else { return .failure(.malformedInput) }
        let answer = perform(command)
        return .success(MediaDecodeFrames.message(answer.reply, answer.surface).data)
    }

    private func perform(_ command: MediaDecodePortableCommand) -> MediaDecodeAnswer {
        switch command {
        case .session(.warmUp): return MediaDecodeAnswer(.done)
        case let .session(.open(id, size, sound, hardware, ignoreEditList)):
            return start(id, PortableMediaStream(size: size, kind: .playback(audio: sound), budget: sound ? audio : video), hardware: hardware, ignoreEditList: ignoreEditList)
        case let .session(.firstFrame(id, size, width, height)):
            return start(id, PortableMediaStream(size: size, kind: .picture(Int(width), Int(height)), budget: video))
        case let .probe(id, size, command): return start(id, PortableMediaStream(size: size, kind: .probe(command), budget: video))
        case let .session(.read(id, released)):
            return with(id) {
                $0.release(released)
                return $0.read()
            }
        case let .session(.supply(id, offset, bytes)): return with(id) { settle(id, $0, $0.supply(offset: offset, bytes: bytes)) }
        case let .session(.seek(id, value, timescale, released)):
            return with(id) {
                $0.release(released)
                return $0.seek(value, timescale: timescale)
            }
        case let .session(.release(id, frames)):
            lock.withLock { streams[id] }?.release(frames)
            return MediaDecodeAnswer(.done)
        case let .session(.close(id)):
            close(id)
            return MediaDecodeAnswer(.done)
        case .session(.timing), .session(.metadata), .session(.artwork): return MediaDecodeAnswer(.rejected)
        }
    }

    private func start(_ id: Int64, _ stream: PortableMediaStream, hardware: Bool = false, ignoreEditList: Bool = false) -> MediaDecodeAnswer {
        guard admit(stream.kind) else { return MediaDecodeAnswer(.busy) }
        let isNew = lock.withLock { () -> Bool in
            guard streams[id] == nil else { return false }
            streams[id] = stream
            return true
        }
        guard isNew else {
            releaseAdmission(of: stream.kind)
            return MediaDecodeAnswer(.rejected)
        }
        return settle(id, stream, stream.open(hardware: hardware, ignoreEditList: ignoreEditList))
    }

    private func admit(_ kind: PortableMediaStream.Kind) -> Bool {
        if case let .playback(audio) = kind { return budget.reserve(audio: audio) }
        return previews.reserve()
    }

    private func releaseAdmission(of kind: PortableMediaStream.Kind) {
        if case let .playback(audio) = kind { budget.release(audio: audio) } else { previews.release() }
    }

    private func with(_ id: Int64, _ body: (PortableMediaStream) -> MediaDecodeAnswer) -> MediaDecodeAnswer {
        lock.withLock { streams[id] }.map(body) ?? MediaDecodeAnswer(.unknownStream)
    }

    private func settle(_ id: Int64, _ stream: PortableMediaStream, _ answer: MediaDecodeAnswer) -> MediaDecodeAnswer {
        if answer.reply.need == nil, !stream.isOpen { close(id) }
        return answer
    }

    private func close(_ id: Int64) {
        guard let stream = lock.withLock({ streams.removeValue(forKey: id) }) else { return }
        stream.close()
        releaseAdmission(of: stream.kind)
    }
}
