import Foundation
import IsolatedProcess
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC
import PlatformServices

public final class PortableMediaDecodeService {
    private let streams: MediaDecodeStreamBudget
    private let previews = MediaDecodeStreamBudget(maximum: 8)
    private let video = MediaDecodeSurfaceBudget(maximumBytes: 432 << 20, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes)
    private let audio = MediaDecodeSurfaceBudget(maximumBytes: 128 << 20, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes)
    private var active: [Int64: PortableMediaStream] = [:]

    init(maximum: Int = MediaDecodeLimits.maximumStreams, reservedForAudio: Int = MediaDecodeLimits.audioReservedStreams) {
        streams = MediaDecodeStreamBudget(maximum: maximum, reservedForAudio: reservedForAudio)
    }

    deinit {
        for stream in active.values { stream.close() }
    }

    public static func run() -> Never {
        ProcessIsolatedHelper.run(.portableMediaDecode, work: PortableMediaDecodeService().answer)
    }

    func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool) -> Result<Data, IsolatedFailureCode> {
        guard let kind = MediaDecodeCommand.Kind(request.operation), let command = MediaDecodePortableCommand(kind, request.payload) else {
            return .failure(.malformedInput)
        }
        return perform(command, isCancelled: isCancelled).map(\.data)
    }

    private func perform(_ command: MediaDecodePortableCommand, isCancelled: () -> Bool) -> Result<MediaDecodePortableReply, IsolatedFailureCode> {
        let id: Int64
        let step: MediaDecodePortableReply
        switch command {
        case .session(.warmUp): return .success(.init(.done))
        case let .session(.close(stream)):
            close(stream)
            return .success(.init(.done))
        case let .session(.open(stream, size, sound, _, ignoreEditList)):
            id = stream
            guard active[id] == nil else { return .success(.init(.rejected)) }
            guard streams.reserve(audio: sound) else { return .success(.init(.busy)) }
            let item = PortableMediaStream(size: size, kind: .playback(audio: sound), budget: sound ? audio : video)
            active[id] = item
            step = item.open(ignoreEditList: ignoreEditList)
        case let .session(.firstFrame(stream, size, _, _)), let .probe(stream, size, _):
            id = stream
            guard active[id] == nil else { return .success(.init(.rejected)) }
            guard previews.reserve() else { return .success(.init(.busy)) }
            let kind: PortableMediaStream.Kind
            if case let .session(.firstFrame(_, _, width, height)) = command {
                kind = .picture(Int(width), Int(height))
            } else {
                kind = .probe(timing: command.kind == .timing)
            }
            let item = PortableMediaStream(size: size, kind: kind, budget: video)
            active[id] = item
            step = item.open(ignoreEditList: false)
        case let .session(.supply(stream, offset, bytes)):
            id = stream
            guard let item = active[id] else { return .success(.init(.unknownStream)) }
            step = item.supply(offset: offset, bytes: bytes)
        case let .session(.read(stream, frames)), let .session(.seek(stream, _, _, frames)), let .session(.release(stream, frames)):
            id = stream
            guard let item = active[id], item.release(frames) else { return .failure(.malformedInput) }
            switch command {
            case .session(.release): return .success(.init(.done))
            case let .session(.seek(_, value, timescale, _)): step = item.seek(value, timescale: timescale)
            default: step = item.read()
            }
        case .session(.timing), .session(.metadata): return .failure(.unsupportedInput)
        }
        if isCancelled() {
            close(id)
            return .failure(.cancelled)
        }
        if step.reply.need == nil && (active[id]?.isOpen != true || step.reply.status == .rejected) { close(id) }
        return .success(step)
    }

    private func close(_ id: Int64) {
        guard let item = active.removeValue(forKey: id) else { return }
        item.close()
        if case let .playback(sound) = item.kind { streams.release(audio: sound) } else { previews.release() }
    }
}

extension MediaDecodePortableReply {
    init(_ status: MediaDecodeReply.Status) { self.init(MediaDecodeReply(status)) }
}
