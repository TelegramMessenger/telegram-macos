#if !os(macOS)
import Foundation
import MediaDecodeValidation
import PlatformServices

public actor MediaDecodePortableClient {
    public enum Frame {
        case video(id: Int64, pts: MediaDecodeTimestamp, duration: MediaDecodeTimestamp, pixels: MediaDecodePlanes)
        case audio([MediaDecodeAudioBatch.Packet])
    }

    public typealias Input = (MediaDecodeNeed) async throws -> Data

    private let service: IsolatedService
    private let size: Int64
    private let input: Input
    private let stream = Int64.random(in: 1 ... Int64.max)
    private let lost = MediaDecodeOpenCancellation()
    private var lease: IsolatedLease?
    private var request: IsolatedRequestHandle?
    private var reading: Task<Void, Never>?
    private var waiter: CheckedContinuation<Data, Error>?
    private var busy = false
    private var closed = false
    private var info: MediaDecodeInfo?
    private var frames = Set<Int64>()

    public init(service: IsolatedService, size: Int64, input: @escaping Input) {
        self.service = service
        self.size = size
        self.input = input
    }

    deinit {
        if lease != nil && !lost.isCancelled { Self.end(service, stream) }
    }

    private static func end(_ service: IsolatedService, _ stream: Int64) {
        let command = MediaDecodeCommand.close(stream: stream)
        service.submit(command.kind.id, payload: command.data, timeout: MediaDecodeLimits.timeout) { _ in }
    }

    public func close() {
        guard !closed else { return }
        closed = true
        request?.cancel()
        request = nil
        reading?.cancel()
        finishInput(.failure(lost.isCancelled ? MediaDecodeError.interrupted : CancellationError()))
        if lease != nil && !lost.isCancelled { Self.end(service, stream) }
        lease = nil
        frames.removeAll()
    }

    public func open(audio: Bool = false, ignoreEditList: Bool = false) async throws -> MediaDecodeInfo {
        guard info == nil else { throw MediaDecodeError.busy }
        let result = try await perform(.open(stream: stream, size: size, audio: audio, hardware: false, ignoreEditList: ignoreEditList))
        guard let metadata = MediaDecodeInfo(wire: MediaDecodeWire.encode(result.reply.info)), (metadata.channels > 0) == audio else { throw invalidReply() }
        info = metadata
        return metadata
    }

    public func metadata() async throws -> MediaDecodeMetadata {
        guard info == nil else { throw MediaDecodeError.busy }
        let result = try await perform(.probe(stream: stream, size: size, timing: false)).reply
        defer { close() }
        guard let metadata = MediaDecodeMetadata(values: result.values, title: result.title, performer: result.performer) else { throw invalidReply() }
        return metadata
    }

    public func timing() async throws -> MediaDecodeTiming {
        guard info == nil else { throw MediaDecodeError.busy }
        let result = try await perform(.probe(stream: stream, size: size, timing: true)).reply
        defer { close() }
        guard let timing = MediaDecodeTiming(values: result.values) else { throw invalidReply() }
        return timing
    }

    public func thumbnail(width: Int32, height: Int32) async throws -> MediaDecodePlanes {
        guard info == nil else { throw MediaDecodeError.busy }
        let result = try await perform(.firstFrame(stream: stream, size: size, width: width, height: height))
        defer { close() }
        guard let pixels = result.pixels, pixels.layout[0].width <= width, pixels.layout[0].height <= height else { throw invalidReply() }
        return pixels
    }

    public func read(releasing ids: [Int64] = []) async throws -> Frame? {
        guard let info else { throw MediaDecodeError.closed }
        let result = try await perform(.read(stream: stream, released: ids), releasing: ids)
        let reply = result.reply
        let words = reply.values
        switch reply.status {
        case .ended: return nil
        case .audio:
            guard let packets = MediaDecodeAudioBatch.decode(reply.bytes, count: Int(words[0]), sampleRate: info.sampleRate, channels: info.channels, makeFrame: { $0 }) else { throw invalidReply() }
            return .audio(packets)
        case .frame:
            guard info.channels == 0, let pixels = result.pixels,
                  let pts = MediaDecodeTimestamp(value: words[0], timescale: Int32(words[2])),
                  let duration = MediaDecodeTimestamp(value: words[1], timescale: Int32(words[2])),
                  frames.count < MediaDecodeCommand.maximumReleasedFrames, frames.insert(words[3]).inserted else { throw invalidReply() }
            return .video(id: words[3], pts: pts, duration: duration, pixels: pixels)
        default: throw invalidReply()
        }
    }

    public func seek(to time: MediaDecodeTimestamp, releasing ids: [Int64] = []) async throws {
        guard info != nil else { throw MediaDecodeError.closed }
        guard time.epoch == 0 else { throw MediaDecodeError.rejected }
        _ = try await perform(.seek(stream: stream, value: time.value, timescale: time.timescale, released: ids), releasing: ids)
    }

    public func release(_ ids: [Int64]) async throws {
        guard info != nil else { throw MediaDecodeError.closed }
        _ = try await perform(.release(stream: stream, frames: ids), releasing: ids)
    }

    private func invalidReply() -> MediaDecodeError {
        close()
        return .invalidReply
    }

    private func check() throws {
        try Task.checkCancellation()
        guard !lost.isCancelled else { throw MediaDecodeError.interrupted }
        guard !closed else { throw MediaDecodeError.closed }
    }

    private func perform(_ command: MediaDecodeCommand, releasing ids: [Int64] = []) async throws -> MediaDecodePortableReply {
        try await perform(.session(command), releasing: ids)
    }

    private func perform(_ command: MediaDecodePortableCommand, releasing ids: [Int64] = []) async throws -> MediaDecodePortableReply {
        try check()
        guard !busy else { throw MediaDecodeError.busy }
        guard ids.count <= MediaDecodeCommand.maximumReleasedFrames, Set(ids).count == ids.count, ids.allSatisfy(frames.contains),
              MediaDecodePortableCommand(command.kind, command.data) != nil else { throw MediaDecodeError.rejected }
        if lease == nil {
            lease = service.lease { [lost, weak self] in
                lost.cancel()
                Task { await self?.close() }
            }
        }
        busy = true
        defer { busy = false }
        let answer: MediaDecodePortableReply
        do {
            answer = try await withTaskCancellationHandler(operation: {
                try await self.run(command)
            }, onCancel: { Task { await self.close() } })
            try check()
        } catch {
            close()
            throw error
        }
        frames.subtract(ids)
        switch answer.reply.status {
        case .busy: throw MediaDecodeError.busy
        case .missingTrack: close(); throw MediaDecodeError.missingTrack
        case .rejected: close(); throw MediaDecodeError.rejected
        case .unknownStream: close(); throw MediaDecodeError.interrupted
        default: return answer
        }
    }

    private func run(_ command: MediaDecodePortableCommand) async throws -> MediaDecodePortableReply {
        var next = command
        while true {
            try check()
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                request = service.submit(next.kind.id, payload: next.data, timeout: MediaDecodeLimits.timeout) { continuation.resume(with: $0) }
            }
            request = nil
            try check()
            guard let answer = MediaDecodePortableReply(data, for: command.kind) else { throw invalidReply() }
            guard let need = answer.reply.need else { return answer }
            guard need.fits(size) else { throw invalidReply() }
            let bytes: Data = try await withCheckedThrowingContinuation { continuation in
                waiter = continuation
                reading = Task { [weak self, input] in
                    do {
                        try Task.checkCancellation()
                        let bytes = try await input(need)
                        await self?.finishInput(.success(bytes))
                    } catch {
                        await self?.finishInput(.failure(error))
                    }
                }
            }
            try check()
            guard !bytes.isEmpty, bytes.count <= need.count else { throw MediaDecodeError.rejected }
            next = .session(.supply(stream: stream, offset: need.offset, bytes: bytes))
        }
    }

    private func finishInput(_ result: Result<Data, Error>) {
        reading = nil
        let continuation = waiter
        waiter = nil
        continuation?.resume(with: result)
    }
}
#endif
