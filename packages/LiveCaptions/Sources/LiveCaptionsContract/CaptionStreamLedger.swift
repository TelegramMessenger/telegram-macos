import Foundation

public struct CaptionStreamLedger {
    private struct Stream {
        var isOpen = false
        var isFinishing = false
        var hasFailed = false
        var sent: UInt32 = 0
        var received: UInt32 = 0
    }

    private var streams: [Int64: Stream] = [:]
    private var lastID: Int64 = 0

    public init() {}

    public var count: Int { streams.count }

    public mutating func open(languages: String) -> CaptionRequest? {
        let request = CaptionRequest.open(lastID + 1, languages: languages)
        guard streams.count < LiveCaptionsXPCInterface.maximumStreams, request.isValid else { return nil }
        lastID += 1
        streams[lastID] = Stream()
        return request
    }

    public mutating func append(_ id: Int64, samples: [Float]) -> CaptionRequest? {
        guard samples.count <= LiveCaptionsXPCInterface.maximumAppendSamples else { return nil }
        return send(id) { .append(id, sequence: $0, samples: LiveCaptionsXPCInterface.encode(samples)) }
    }

    public mutating func finish(_ id: Int64) -> CaptionRequest? {
        guard let request = send(id, { .finish(id, sequence: $0) }) else { return nil }
        streams[id]?.isFinishing = true
        return request
    }

    public mutating func close(_ id: Int64) -> CaptionRequest? {
        streams.removeValue(forKey: id) == nil ? nil : .close(id)
    }

    public func isOpen(_ id: Int64) -> Bool { streams[id].map { $0.isOpen && !$0.isFinishing && !$0.hasFailed } ?? false }

    public mutating func reset() { streams.removeAll() }

    public mutating func receive(_ data: Data?, answering request: CaptionRequest) -> [CaptionEvent]? {
        guard let id = request.stream, var stream = streams[id], !stream.hasFailed else { return nil }
        let reply = data.flatMap { CaptionReply($0, answering: request) }
        switch (request, reply) {
        case (.open, .accepted?) where !stream.isOpen:
            stream.isOpen = true
            streams[id] = stream
            return []
        case let (.append, .transcript(_, sequence, events)?) where sequence == stream.received:
            stream.received += 1
            streams[id] = stream
            return events
        case let (.finish, .transcript(_, sequence, events)?) where sequence == stream.received:
            streams.removeValue(forKey: id)
            return events
        default:
            stream.hasFailed = true
            streams[id] = stream
            return nil
        }
    }

    private mutating func send(_ id: Int64, _ make: (UInt32) -> CaptionRequest) -> CaptionRequest? {
        guard isOpen(id), let stream = streams[id], stream.sent < .max else { return nil }
        let request = make(stream.sent)
        guard request.isValid else { return nil }
        streams[id]?.sent += 1
        return request
    }
}

private extension CaptionRequest {
    var stream: Int64? {
        switch self {
        case let .open(stream, _), let .append(stream, _, _), let .finish(stream, _), let .close(stream): return stream
        case .beginLoad, .modelPart, .finishLoad, .release: return nil
        }
    }
}
