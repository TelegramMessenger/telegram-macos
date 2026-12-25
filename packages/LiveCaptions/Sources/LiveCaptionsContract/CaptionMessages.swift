import Foundation
import PlatformServices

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
        return IsolatedWriter.write { write(to: &$0) }
    }

    func write(to writer: inout IsolatedWriter) {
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
    }

    public init?(_ operation: CaptionOperation, _ data: Data) {
        guard data.count <= operation.maximumRequestBytes,
              let request = IsolatedReader.read(data, { try Self.read(operation, from: &$0) }),
              request.isValid else { return nil }
        self = request
    }

    static func read(_ operation: CaptionOperation, from reader: inout IsolatedReader) throws -> CaptionRequest {
        switch operation {
        case .beginLoad:
            return .beginLoad(recognizerBytes: Int(try reader.integer(UInt32.self)), voiceDetectorBytes: Int(try reader.integer(UInt32.self)), threads: try reader.integer())
        case .modelPart:
            return .modelPart(try reader.raw(), offset: Int(try reader.integer(UInt32.self)), bytes: try reader.bytes(maximum: maximumPartBytes))
        case .finishLoad: return .finishLoad
        case .open:
            return .open(try reader.integer(), languages: try reader.string(maximum: LiveCaptionsXPCInterface.maximumLanguagesLength))
        case .append:
            return .append(try reader.integer(), sequence: try reader.integer(), samples: try reader.bytes(maximum: LiveCaptionsXPCInterface.maximumAppendSamples * MemoryLayout<Float>.size))
        case .finish:
            return .finish(try reader.integer(), sequence: try reader.integer())
        case .close: return .close(try reader.integer())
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
        if case let .transcript(stream, sequence, events) = self {
            guard let body = CaptionEventWire.encode(events) else { return nil }
            return IsolatedWriter.write { $0.put(UInt8(2)); $0.put(stream); $0.put(sequence); $0.put(body) }
        }
        return IsolatedWriter.write { writer in
            switch self {
            case .accepted: writer.put(UInt8(0))
            case let .languages(codes):
                writer.put(UInt8(1))
                writer.put(codes) { $0.put($1) }
            case let .loadFailed(reason):
                writer.put(UInt8(3))
                writer.put(Self.shortened(reason))
            case let .refused(refusal):
                writer.put(UInt8(4))
                writer.put(refusal.rawValue)
            case .transcript: break
            }
        }
    }

    public init?(_ data: Data, answering request: CaptionRequest) {
        guard data.count <= request.operation.maximumReplyBytes,
              let reply = IsolatedReader.read(data, { try Self.read(from: &$0) }),
              reply.answers(request) else { return nil }
        self = reply
    }

    private static func read(from reader: inout IsolatedReader) throws -> CaptionReply {
        switch try reader.integer(UInt8.self) {
        case 0: return .accepted
        case 1: return .languages(try reader.array(maximum: maximumLanguages, minimumBytes: 4) { try $0.string(maximum: maximumLanguageBytes) })
        case 2:
            let stream: Int64 = try reader.integer(), sequence: UInt32 = try reader.integer()
            guard let events = CaptionEventWire.decode(try reader.slice(maximum: CaptionEventWire.maximumBytes)) else {
                throw IsolatedFailureCode.malformedInput
            }
            return .transcript(stream, sequence: sequence, events: events)
        case 3: return .loadFailed(try reader.string(maximum: maximumReasonBytes))
        case 4: return .refused(try reader.raw())
        default: throw IsolatedFailureCode.malformedInput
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
