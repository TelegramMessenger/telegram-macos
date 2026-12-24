import Foundation
import IsolatedXPC
import MediaDecodeFFmpeg
import MediaDecodeXPC
import PlatformMediaMac
import PlatformServices

public enum MediaDecodeService {
    public static func run() -> Never {
        XPCIsolatedHelper.run(.mediaDecode, holdsTransaction: true, messageWork: MediaDecodeHelperCore().answer)
    }
}

final class MediaDecodeHelperCore {
    private static let maximumPictures = 8
    private static let isWarm: Bool = {
        guard let frame = MDDecoderPrewarm()?.takeRetainedValue(), let surface = MacMediaFrames.surfaceInfo(of: frame)?.surface else { return false }
        return MediaDecodeLimits.pixelBuffer(surface) != nil
    }()

    private let audioBudget = MediaDecodeSurfaceBudget(maximumBytes: 128 << 20, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes)
    private let surfaceBudget: MediaDecodeSurfaceBudget
    private let streamBudget = MediaDecodeStreamBudget(maximum: MediaDecodeLimits.maximumStreams, reservedForAudio: MediaDecodeLimits.audioReservedStreams)
    private let pictureBudget = MediaDecodeStreamBudget(maximum: maximumPictures)
    private let lock = NSLock()
    private var streams: [Int64: MediaDecodeHelperStream] = [:]

    init(residentBytes: @escaping () -> Int = { Int(clamping: MDDecoderResidentBytes()) }) {
        surfaceBudget = MediaDecodeSurfaceBudget(maximumBytes: 432 << 20, maximumSurfaceBytes: MediaDecodeLimits.maximumSurfaceBytes, maximumResidentBytes: 448 << 20, residentBytes: residentBytes)
    }

    func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool) -> Result<IsolatedMessage, IsolatedFailureCode> {
        guard let kind = MediaDecodeCommand.Kind(request.operation), let command = MediaDecodeCommand(kind, request.payload) else { return .failure(.malformedInput) }
        guard command != .warmUp || Self.isWarm else { return .failure(.internalError) }
        let answer = autoreleasepool { perform(command, file: request.attachments.files.first) }
        return .success(IsolatedMessage(answer.reply.data, attachments: IsolatedAttachments(surfaces: answer.surface.map { [$0] } ?? [])))
    }

    func perform(_ command: MediaDecodeCommand, file: FileHandle?) -> MediaDecodeAnswer {
        switch command {
        case .warmUp: return MediaDecodeAnswer(.done)
        case let .open(id, size, audio, hardware, ignoreEditList):
            return start(id, MediaDecodeHelperStream(audio ? .audio : .video, size: size, budget: audio ? audioBudget : surfaceBudget)) {
                $0.open(hardware: hardware, ignoreEditList: ignoreEditList)
            }
        case let .firstFrame(id, size, width, height):
            return start(id, MediaDecodeHelperStream(.picture, size: size, budget: surfaceBudget)) { $0.picture(width: width, height: height) }
        case let .read(id, released):
            return with(id) {
                $0.release(released)
                return $0.read()
            }
        case let .supply(id, offset, bytes): return with(id) { settle(id, $0, $0.supply(offset: offset, bytes: bytes)) }
        case let .seek(id, value, timescale, released):
            return with(id) {
                $0.release(released)
                return $0.seek(value: value, timescale: timescale)
            }
        case let .release(id, frames):
            lock.withLock { streams[id] }?.release(frames)
            return MediaDecodeAnswer(.done)
        case let .close(id):
            close(id)
            return MediaDecodeAnswer(.done)
        case let .timing(fragment): return facts(file.flatMap { MediaDecodeTimingProbe.read(file: $0, fragment: fragment) })
        case let .metadata(fileExtension):
            guard let metadata = file.flatMap({ MediaDecodeMetadataProbe.read(file: $0, fileExtension: fileExtension) }) else {
                return MediaDecodeAnswer(.rejected)
            }
            return MediaDecodeAnswer(MediaDecodeReply(.facts, values: metadata.values, title: metadata.title, performer: metadata.performer))
        }
    }

    private func facts(_ values: [Int64]?) -> MediaDecodeAnswer {
        values.map { MediaDecodeAnswer(MediaDecodeReply(.facts, values: $0)) } ?? MediaDecodeAnswer(.rejected)
    }

    private func start(_ id: Int64, _ stream: MediaDecodeHelperStream, _ body: (MediaDecodeHelperStream) -> MediaDecodeAnswer) -> MediaDecodeAnswer {
        guard stream.kind == .picture ? pictureBudget.reserve() : streamBudget.reserve(audio: stream.kind == .audio) else { return MediaDecodeAnswer(.busy) }
        let isNew = lock.withLock { () -> Bool in
            guard streams[id] == nil else { return false }
            streams[id] = stream
            return true
        }
        guard isNew else {
            releaseAdmission(of: stream)
            return MediaDecodeAnswer(.rejected)
        }
        return settle(id, stream, body(stream))
    }

    private func releaseAdmission(of stream: MediaDecodeHelperStream) {
        stream.kind == .picture ? pictureBudget.release() : streamBudget.release(audio: stream.kind == .audio)
    }

    private func with(_ id: Int64, _ body: (MediaDecodeHelperStream) -> MediaDecodeAnswer) -> MediaDecodeAnswer {
        lock.withLock { streams[id] }.map(body) ?? MediaDecodeAnswer(.unknownStream)
    }

    private func settle(_ id: Int64, _ stream: MediaDecodeHelperStream, _ answer: MediaDecodeAnswer) -> MediaDecodeAnswer {
        if answer.reply.need == nil, !stream.isOpen { close(id) }
        return answer
    }

    private func close(_ id: Int64) {
        guard let stream = lock.withLock({ streams.removeValue(forKey: id) }) else { return }
        stream.close()
        releaseAdmission(of: stream)
        if surfaceBudget.reservedBytes == 0, audioBudget.reservedBytes == 0 { MDDecoderReclaimMemory() }
    }
}
