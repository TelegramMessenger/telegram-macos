import Foundation
import TelegramRust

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

    public var isValid: Bool { encodeHeader(session: nil) != nil }

    public func encode() -> Data? { encode(session: nil) }

    func encode(session: UInt64?) -> Data? {
        guard let (head, payload) = encodeHeader(session: session) else { return nil }
        guard let payload else { return Data(head) }
        var result = Data(capacity: head.count + payload.count)
        result.append(contentsOf: head)
        result.append(payload)
        return result
    }

    private func encodeHeader(session: UInt64?) -> (ArraySlice<UInt8>, Data?)? {
        var stream: Int64 = 0, a: UInt64 = 0, b: UInt64 = 0, c: Int32 = 0
        var payload: Data?, text: String?
        switch self {
        case let .beginLoad(r, v, t): (a, b, c) = (UInt64(bitPattern: Int64(r)), UInt64(bitPattern: Int64(v)), t)
        case let .modelPart(part, offset, bytes): (stream, a, b, payload) = (Int64(bytes.count), UInt64(part.rawValue), UInt64(bitPattern: Int64(offset)), bytes)
        case .finishLoad, .release: break
        case let .open(s, languages): (stream, text) = (s, languages)
        case let .append(s, sequence, samples): (stream, a, b, payload) = (s, UInt64(sequence), UInt64(samples.count), samples)
        case let .finish(s, sequence): (stream, a) = (s, UInt64(sequence))
        case let .close(s): stream = s
        }
        var input: [UInt8] = []
        input.reserveCapacity(36 + (text?.utf8.count ?? 0))
        input.append(littleEndian: session ?? 0)
        input.append(littleEndian: stream)
        input.append(littleEndian: a)
        input.append(littleEndian: b)
        input.append(littleEndian: c)
        if let text { input.append(contentsOf: text.utf8) }
        let id = ((session != nil ? UInt64(1) : 0) << 56) | (UInt64(operation.rawValue) << 48)
        let capacity = 4 + (session != nil ? 8 : 0) + (text.map { 12 + $0.utf8.count } ?? 16)
        guard let head = CaptionEventWire.framed(capacity, { telegram_caption_wire_encode_request(id, input, input.count, &$0, $0.count) }) else { return nil }
        return (head, payload)
    }

    public init?(_ operation: CaptionOperation, _ data: Data) {
        guard let (_, request) = Self.decode(operation, data, hasSession: false) else { return nil }
        self = request
    }

    static func decode(_ operation: CaptionOperation, _ data: Data, hasSession: Bool) -> (UInt64, CaptionRequest)? {
        guard data.count <= (hasSession ? operation.maximumCallBytes : operation.maximumRequestBytes) else { return nil }
        let extra = hasSession ? 8 : 0
        let raw = [UInt8](operation == .modelPart ? data.prefix(extra + 9) : operation == .append ? data.prefix(extra + 16) : data)
        var packet = TelegramCaptionWireRequestPacket()
        let id = ((hasSession ? UInt64(1) : 0) << 56) | (UInt64(operation.rawValue) << 48) | UInt64(data.count)
        guard telegram_caption_wire_decode_request(id, raw, raw.count, &packet, MemoryLayout<TelegramCaptionWireRequestPacket>.size) == TELEGRAM_RUST_DONE else { return nil }
        let off = Int(packet.payload_offset), len = Int(packet.payload_length), start = data.startIndex + off
        let request: CaptionRequest
        switch operation {
        case .beginLoad: request = .beginLoad(recognizerBytes: Int(packet.a), voiceDetectorBytes: Int(packet.b), threads: Int32(bitPattern: packet.c))
        case .modelPart:
            guard let part = ModelPart(rawValue: UInt8(packet.a)) else { return nil }
            request = .modelPart(part, offset: Int(packet.b), bytes: data[start ..< start + len])
        case .finishLoad: request = .finishLoad
        case .open: request = .open(packet.stream, languages: String(decoding: raw[off ..< off + len], as: UTF8.self))
        case .append: request = .append(packet.stream, sequence: packet.a, samples: data[start ..< start + len])
        case .finish: request = .finish(packet.stream, sequence: packet.a)
        case .close: request = .close(packet.stream)
        case .release: request = .release
        }
        return (packet.session, request)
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

    public func encode() -> Data? {
        if case let .transcript(stream, sequence, events) = self {
            return CaptionEventWire.encode(events, transcript: (stream, sequence))
        }
        var input: [UInt8] = []
        switch self {
        case .accepted: input = [0]
        case let .languages(codes):
            input.append(1)
            input.append(littleEndian: UInt32(clamping: codes.count))
            for code in codes {
                input.append(littleEndian: UInt32(clamping: code.utf8.count))
                input.append(contentsOf: code.utf8)
            }
        case let .loadFailed(reason):
            input.reserveCapacity(1 + reason.utf8.count)
            input.append(3)
            input.append(contentsOf: reason.utf8)
        case let .refused(refusal): input = [4, refusal.rawValue]
        case .transcript: return nil
        }
        return CaptionEventWire.framed(8 + input.count) { telegram_caption_wire_encode_reply(0, input, input.count, &$0, $0.count) }.map { Data($0) }
    }

    public init?(_ data: Data, answering request: CaptionRequest) {
        guard data.count <= request.operation.maximumReplyBytes else { return nil }
        var stream: Int64 = 0, sequence: UInt32 = 0
        switch request {
        case let .append(s, seq, _), let .finish(s, seq): (stream, sequence) = (s, seq)
        default: break
        }
        var raw: [UInt8] = []
        raw.reserveCapacity(8 + data.count)
        raw.append(littleEndian: stream)
        raw.append(contentsOf: data)
        var quads = [TelegramCaptionWireQuad](repeating: .init(), count: min(max(2, 2 + data.count / 5), 128))
        let id = (UInt64(request.operation.rawValue) << 32) | UInt64(sequence)
        guard telegram_caption_wire_decode_reply(id, raw, raw.count, &quads, quads.count * 16) == TELEGRAM_RUST_DONE else { return nil }
        let h0 = quads[0], h1 = quads[1], handle = UInt64(h0.d) | (UInt64(h1.a) << 32)
        switch h0.a {
        case 0: self = .accepted
        case 1:
            guard let (items, base) = CaptionEventWire.takeQuads(quads, offset: 2, count: Int(h0.b), handle: handle) else { return nil }
            self = .languages(items[base ..< base + Int(h0.b)].map { String(decoding: raw[Int($0.a) ..< Int($0.a + $0.b)], as: UTF8.self) })
        case 2:
            guard let events = CaptionEventWire.unpack(raw, quads: quads, offset: 2, eventCount: Int(h0.b), wordCount: Int(h0.c), handle: handle) else { return nil }
            self = .transcript(Int64(bitPattern: UInt64(h1.b) | (UInt64(h1.c) << 32)), sequence: h1.d, events: events)
        case 3: self = .loadFailed(String(decoding: raw[Int(h1.b) ..< Int(h1.b + h1.c)], as: UTF8.self))
        case 4:
            guard let refusal = CaptionRefusal(rawValue: UInt8(h1.b)) else { return nil }
            self = .refused(refusal)
        default: return nil
        }
    }
}
