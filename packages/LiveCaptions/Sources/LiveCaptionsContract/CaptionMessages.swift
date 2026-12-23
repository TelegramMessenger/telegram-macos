import Foundation

public enum CaptionOperation: UInt16, CaseIterable, Sendable {
    case beginLoad = 1, modelPart, finishLoad, open, append, finish, close, release

    public var maximumRequestBytes: Int {
        switch self {
        case .beginLoad: return 12
        case .modelPart: return 9 + CaptionRequest.maximumPartBytes
        case .finishLoad, .release: return 0
        case .open: return 12 + LiveCaptionsXPCInterface.maximumLanguagesLength
        case .append: return 16 + LiveCaptionsXPCInterface.maximumAppendSamples * MemoryLayout<Float>.size
        case .finish: return 12
        case .close: return 8
        }
    }

    public var maximumReplyBytes: Int {
        switch self {
        case .beginLoad, .modelPart, .open, .close, .release: return 2
        case .finishLoad: return 5 + max(CaptionReply.maximumReasonBytes, CaptionReply.maximumLanguages * (4 + CaptionReply.maximumLanguageBytes))
        case .append, .finish: return 17 + CaptionEventWire.maximumBytes
        }
    }
}

public enum CaptionRequest: Equatable, Sendable {
    public enum ModelPart: UInt8, Sendable { case recognizer = 1, voiceDetector }

    public static let maximumPartBytes = 4 * 1024 * 1024

    case beginLoad(recognizerBytes: Int, voiceDetectorBytes: Int, threads: Int32)
    case modelPart(ModelPart, offset: Int, bytes: Data)
    case finishLoad
    case open(Int64, languages: String)
    case append(Int64, sequence: UInt32, samples: Data)
    case finish(Int64, sequence: UInt32)
    case close(Int64)
    case release

    public var operation: CaptionOperation {
        switch self {
        case .beginLoad: return .beginLoad
        case .modelPart: return .modelPart
        case .finishLoad: return .finishLoad
        case .open: return .open
        case .append: return .append
        case .finish: return .finish
        case .close: return .close
        case .release: return .release
        }
    }

    public var isValid: Bool {
        switch self {
        case let .beginLoad(recognizerBytes, voiceDetectorBytes, threads):
            return (1 ... LiveCaptionsXPCInterface.maximumModelBytes).contains(recognizerBytes)
                && (1 ... LiveCaptionsXPCInterface.maximumVoiceDetectorBytes).contains(voiceDetectorBytes)
                && (1 ... LiveCaptionsXPCInterface.maximumThreads).contains(threads)
        case let .modelPart(_, offset, bytes):
            return (0 ... LiveCaptionsXPCInterface.maximumModelBytes).contains(offset) && (1 ... Self.maximumPartBytes).contains(bytes.count)
        case .finishLoad, .release: return true
        case let .open(stream, languages):
            return stream > 0 && (1 ... LiveCaptionsXPCInterface.maximumLanguagesLength).contains(languages.utf8.count)
        case let .append(stream, _, samples):
            let size = MemoryLayout<Float>.size
            return stream > 0 && samples.count % size == 0 && (1 ... LiveCaptionsXPCInterface.maximumAppendSamples).contains(samples.count / size)
        case let .finish(stream, _), let .close(stream): return stream > 0
        }
    }

    public func encode() -> Data? {
        guard isValid else { return nil }
        var writer = CaptionWireWriter()
        switch self {
        case let .beginLoad(recognizerBytes, voiceDetectorBytes, threads):
            writer.put(UInt32(recognizerBytes))
            writer.put(UInt32(voiceDetectorBytes))
            writer.put(threads)
        case let .modelPart(part, offset, bytes):
            writer.put(part.rawValue)
            writer.put(UInt32(offset))
            writer.put(bytes)
        case .finishLoad, .release: break
        case let .open(stream, languages):
            writer.put(stream)
            writer.put(languages)
        case let .append(stream, sequence, samples):
            writer.put(stream)
            writer.put(sequence)
            writer.put(samples)
        case let .finish(stream, sequence):
            writer.put(stream)
            writer.put(sequence)
        case let .close(stream): writer.put(stream)
        }
        return writer.data
    }

    public init?(_ operation: CaptionOperation, _ data: Data) {
        guard data.count <= operation.maximumRequestBytes else { return nil }
        var reader = CaptionWireReader(data)
        guard let request = Self.take(operation, from: &reader), reader.isAtEnd, request.isValid else { return nil }
        self = request
    }

    private static func take(_ operation: CaptionOperation, from reader: inout CaptionWireReader) -> CaptionRequest? {
        switch operation {
        case .beginLoad:
            guard let recognizer = reader.take(UInt32.self), let voiceDetector = reader.take(UInt32.self), let threads = reader.take(Int32.self) else { return nil }
            return .beginLoad(recognizerBytes: Int(recognizer), voiceDetectorBytes: Int(voiceDetector), threads: threads)
        case .modelPart:
            guard let part = reader.take(UInt8.self).flatMap(ModelPart.init), let offset = reader.take(UInt32.self),
                  let bytes = reader.takeData(limit: maximumPartBytes) else { return nil }
            return .modelPart(part, offset: Int(offset), bytes: bytes)
        case .finishLoad: return .finishLoad
        case .open:
            guard let stream = reader.take(Int64.self), let languages = reader.takeString(limit: LiveCaptionsXPCInterface.maximumLanguagesLength) else { return nil }
            return .open(stream, languages: languages)
        case .append:
            guard let stream = reader.take(Int64.self), let sequence = reader.take(UInt32.self),
                  let samples = reader.takeData(limit: LiveCaptionsXPCInterface.maximumAppendSamples * MemoryLayout<Float>.size) else { return nil }
            return .append(stream, sequence: sequence, samples: samples)
        case .finish:
            guard let stream = reader.take(Int64.self), let sequence = reader.take(UInt32.self) else { return nil }
            return .finish(stream, sequence: sequence)
        case .close: return reader.take(Int64.self).map { .close($0) }
        case .release: return .release
        }
    }
}

public enum CaptionRefusal: UInt8, CaseIterable, Sendable {
    case malformed = 1, busy, modelMissing, streamUnavailable, outOfOrder, resultTooLarge
}

public enum CaptionReply: Equatable, Sendable {
    public static let maximumLanguages = 256
    public static let maximumLanguageBytes = 64
    public static let maximumReasonBytes = 1024

    case accepted
    case languages([String])
    case transcript(Int64, sequence: UInt32, events: [CaptionEvent])
    case loadFailed(String)
    case refused(CaptionRefusal)

    public func answers(_ request: CaptionRequest) -> Bool {
        switch (self, request) {
        case (.refused, _), (.accepted, .beginLoad), (.accepted, .modelPart), (.accepted, .open), (.accepted, .close), (.accepted, .release), (.loadFailed, .finishLoad): return true
        case let (.languages(codes), .finishLoad):
            return codes.count <= Self.maximumLanguages && codes.allSatisfy { (1 ... Self.maximumLanguageBytes).contains($0.utf8.count) }
        case let (.transcript(stream, sequence, _), .append(requested, expected, _)), let (.transcript(stream, sequence, _), .finish(requested, expected)):
            return stream == requested && sequence == expected
        default: return false
        }
    }

    public func encode() -> Data? {
        var writer = CaptionWireWriter()
        switch self {
        case .accepted: writer.put(UInt8(0))
        case let .languages(codes):
            writer.put(UInt8(1))
            writer.put(UInt32(codes.count))
            codes.forEach { writer.put($0) }
        case let .transcript(stream, sequence, events):
            guard let body = CaptionEventWire.encode(events) else { return nil }
            writer.put(UInt8(2))
            writer.put(stream)
            writer.put(sequence)
            writer.put(body)
        case let .loadFailed(reason):
            writer.put(UInt8(3))
            writer.put(Self.shortened(reason))
        case let .refused(refusal):
            writer.put(UInt8(4))
            writer.put(refusal.rawValue)
        }
        return writer.data
    }

    public init?(_ data: Data, answering request: CaptionRequest) {
        guard data.count <= request.operation.maximumReplyBytes else { return nil }
        var reader = CaptionWireReader(data)
        guard let reply = Self.take(from: &reader), reader.isAtEnd, reply.answers(request) else { return nil }
        self = reply
    }

    private static func take(from reader: inout CaptionWireReader) -> CaptionReply? {
        switch reader.take(UInt8.self) {
        case 0: return .accepted
        case 1:
            guard let count = reader.takeCount(limit: maximumLanguages, minimumBytes: 4) else { return nil }
            var codes: [String] = []
            for _ in 0 ..< count {
                guard let code = reader.takeString(limit: maximumLanguageBytes) else { return nil }
                codes.append(code)
            }
            return .languages(codes)
        case 2:
            guard let stream = reader.take(Int64.self), let sequence = reader.take(UInt32.self),
                  let events = reader.takeData(limit: CaptionEventWire.maximumBytes).flatMap(CaptionEventWire.decode) else { return nil }
            return .transcript(stream, sequence: sequence, events: events)
        case 3: return reader.takeString(limit: maximumReasonBytes).map { .loadFailed($0) }
        case 4: return reader.take(UInt8.self).flatMap(CaptionRefusal.init).map { .refused($0) }
        default: return nil
        }
    }

    private static func shortened(_ reason: String) -> String {
        var result = "", size = 0
        for character in reason {
            size += character.utf8.count
            if size > maximumReasonBytes { break }
            result.append(character)
        }
        return result
    }
}
