import Foundation
import LiveCaptionsContract

public final class CaptionHelperSession {
    private struct Load {
        let recognizerBytes: Int
        let voiceDetectorBytes: Int
        let threads: Int32
        var recognizer: [UInt8] = []
        var voiceDetector: [UInt8] = []

        mutating func add(_ part: CaptionRequest.ModelPart, offset: Int, bytes: Data) -> Bool {
            switch part {
            case .recognizer: return Self.add(bytes, at: offset, to: &recognizer, limit: recognizerBytes)
            case .voiceDetector: return Self.add(bytes, at: offset, to: &voiceDetector, limit: voiceDetectorBytes)
            }
        }

        var isComplete: Bool { recognizer.count == recognizerBytes && voiceDetector.count == voiceDetectorBytes }

        init(recognizerBytes: Int, voiceDetectorBytes: Int, threads: Int32) {
            self.recognizerBytes = recognizerBytes
            self.voiceDetectorBytes = voiceDetectorBytes
            self.threads = threads
            recognizer.reserveCapacity(recognizerBytes)
            voiceDetector.reserveCapacity(voiceDetectorBytes)
        }

        private static func add(_ bytes: Data, at offset: Int, to model: inout [UInt8], limit: Int) -> Bool {
            guard offset == model.count, bytes.count <= limit - offset else { return false }
            model.append(contentsOf: bytes)
            return true
        }
    }

    private enum State {
        case idle, receiving(Load), loading, ready, disconnected
    }

    private let streams: CaptionStreams
    private let loading: DispatchQueue
    private let lock = NSRecursiveLock()
    private var state = State.idle
    private var sequences: [Int64: UInt32] = [:]

    public init(streams: CaptionStreams, loading: DispatchQueue = DispatchQueue(label: "CaptionHelperSession.loading", qos: .userInitiated)) {
        self.streams = streams
        self.loading = loading
    }

    deinit { streams.closeAll() }

    public func receive(_ operation: UInt16, _ data: Data, reply: @escaping (Data) -> Void) {
        guard let request = CaptionOperation(rawValue: operation).flatMap({ CaptionRequest($0, data) }) else {
            CaptionReply.refused(.malformed).encode().map(reply)
            return
        }
        receive(request, reply: reply)
    }

    public func receive(_ request: CaptionRequest, reply: @escaping (Data) -> Void) {
        let send: (CaptionReply) -> Void = { answer in
            if let data = answer.encode() ?? CaptionReply.refused(.resultTooLarge).encode() { reply(data) }
        }
        lock.lock()
        defer { lock.unlock() }
        switch request {
        case let .beginLoad(recognizerBytes, voiceDetectorBytes, threads):
            send(begin(Load(recognizerBytes: recognizerBytes, voiceDetectorBytes: voiceDetectorBytes, threads: threads)))
        case let .modelPart(part, offset, bytes): send(add(part, offset: offset, bytes: bytes))
        case .finishLoad: load(send)
        case let .open(stream, languages): open(stream, languages: languages, send)
        case let .append(stream, sequence, samples):
            guard admit(stream, sequence, send) else { return }
            sequences[stream] = sequence + 1
            streams.decodeOrdered(stream, samples: samples) { Self.finish(stream, sequence, $0, send) }
        case let .finish(stream, sequence):
            guard admit(stream, sequence, send) else { return }
            sequences.removeValue(forKey: stream)
            streams.finishOrdered(stream) { Self.finish(stream, sequence, $0, send) }
        case let .close(stream):
            sequences.removeValue(forKey: stream)
            streams.close(stream) { send(.accepted) }
        case .release:
            disconnect()
            send(.accepted)
        }
    }

    public func disconnect() {
        lock.lock()
        defer { lock.unlock() }
        state = .disconnected
        sequences.removeAll()
        streams.closeAll()
    }

    private func begin(_ load: Load) -> CaptionReply {
        switch state {
        case .loading, .disconnected: return .refused(.busy)
        case .idle, .receiving, .ready:
            sequences.removeAll()
            streams.closeAll()
            state = .receiving(load)
            return .accepted
        }
    }

    private func add(_ part: CaptionRequest.ModelPart, offset: Int, bytes: Data) -> CaptionReply {
        guard case var .receiving(load) = state else { return .refused(.outOfOrder) }
        state = .idle
        guard load.add(part, offset: offset, bytes: bytes) else { return .refused(.outOfOrder) }
        state = .receiving(load)
        return .accepted
    }

    private func load(_ send: @escaping (CaptionReply) -> Void) {
        guard case let .receiving(load) = state, load.isComplete else {
            if case .receiving = state { state = .idle }
            send(.refused(.outOfOrder))
            return
        }
        state = .loading
        loading.async { [self] in
            streams.load(recognizer: load.recognizer, voiceDetector: load.voiceDetector, threads: load.threads) { failure, languages in
                lock.lock()
                defer { lock.unlock() }
                if case .disconnected = state {
                    streams.closeAll()
                    send(.refused(.busy))
                    return
                }
                state = failure == nil ? .ready : .idle
                send(failure.map { .loadFailed($0) } ?? .languages(languages))
            }
        }
    }

    private func open(_ stream: Int64, languages: String, _ send: (CaptionReply) -> Void) {
        guard case .ready = state else {
            send(.refused(.modelMissing))
            return
        }
        guard sequences[stream] == nil else {
            send(.refused(.streamUnavailable))
            return
        }
        streams.open(stream, languages: languages) { opened in
            if opened { sequences[stream] = 0 }
            send(opened ? .accepted : .refused(.streamUnavailable))
        }
    }

    private func admit(_ stream: Int64, _ sequence: UInt32, _ send: (CaptionReply) -> Void) -> Bool {
        guard let expected = sequences[stream] else {
            send(.refused(.streamUnavailable))
            return false
        }
        guard sequence == expected, sequence < .max else {
            send(.refused(.outOfOrder))
            return false
        }
        return true
    }

    private static func finish(_ stream: Int64, _ sequence: UInt32, _ json: Data?, _ send: (CaptionReply) -> Void) {
        send(json.map { .transcript(stream, sequence: sequence, events: CaptionEvent.decodeList($0)) } ?? .refused(.streamUnavailable))
    }
}
