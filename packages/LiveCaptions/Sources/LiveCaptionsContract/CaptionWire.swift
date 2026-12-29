import Foundation
import TelegramRust

public enum CaptionEventWire {
    public static let maximumBytes = 1024 * 1024
    public static let maximumEvents = 1024
    public static let maximumWords = 16 * 1024
    public static let maximumTextBytes = 4 * 1024

    public static func encode(_ events: [CaptionEvent]) -> Data? { encode(events, transcript: nil) }

    static func encode(_ events: [CaptionEvent], transcript: (Int64, UInt32)?) -> Data? {
        var raw: [UInt8] = []
        raw.reserveCapacity(min(16 + events.count * 32, 12 + maximumBytes))
        if let (stream, sequence) = transcript {
            raw.append(littleEndian: stream)
            raw.append(littleEndian: sequence)
        }
        raw.append(littleEndian: UInt32(clamping: events.count))
        for event in events {
            switch event {
            case let .commit(words):
                raw.append(1)
                append(words, to: &raw)
            case let .partial(open, tail):
                raw.append(2)
                append(open, to: &raw)
                append(tail, to: &raw)
            case let .language(code):
                raw.append(3)
                raw.append(littleEndian: UInt32(clamping: code.utf8.count))
                raw.append(contentsOf: code.utf8)
            case let .endOfTurn(time, probability):
                raw.append(4)
                raw.append(littleEndian: time.bitPattern)
                raw.append(littleEndian: probability.bitPattern)
            }
        }
        let header = transcript == nil ? 0 : 12
        guard raw.count <= header + maximumBytes else { return nil }
        var out = [UInt8](repeating: 0, count: raw.count + (transcript == nil ? 0 : 5))
        guard telegram_caption_wire_encode_events(transcript == nil ? 0 : 1, raw, raw.count, &out, out.count) == TELEGRAM_RUST_DONE else { return nil }
        return Data(out)
    }

    public static func decode(_ data: Data) -> [CaptionEvent]? {
        guard data.count <= maximumBytes else { return nil }
        let raw = [UInt8](data)
        var quads = [TelegramCaptionWireQuad](repeating: .init(), count: min(max(1, 1 + raw.count / 5), 128))
        guard telegram_caption_wire_decode_events(0, raw, raw.count, &quads, quads.count * 16) == TELEGRAM_RUST_DONE else { return nil }
        let head = quads[0], handle = UInt64(head.c) | (UInt64(head.d) << 32)
        return unpack(raw, quads: quads, offset: 1, eventCount: Int(head.a), wordCount: Int(head.b), handle: handle)
    }

    static func framed(_ capacity: Int, _ fill: (inout [UInt8]) -> UInt32) -> ArraySlice<UInt8>? {
        var out = [UInt8](repeating: 0, count: capacity)
        guard fill(&out) == TELEGRAM_RUST_DONE else { return nil }
        let length = Int(UInt32(out[0]) | (UInt32(out[1]) << 8) | (UInt32(out[2]) << 16) | (UInt32(out[3]) << 24))
        return out[4 ..< 4 + length]
    }

    private static func append(_ words: [CaptionWord], to out: inout [UInt8]) {
        out.append(littleEndian: UInt32(clamping: words.count))
        for word in words {
            out.append(littleEndian: UInt32(clamping: word.text.utf8.count))
            out.append(contentsOf: word.text.utf8)
            out.append(littleEndian: word.start.bitPattern)
            out.append(littleEndian: word.end.bitPattern)
            out.append(word.join ? 1 : 0)
        }
    }

    static func takeQuads(_ quads: [TelegramCaptionWireQuad], offset: Int, count: Int, handle: UInt64) -> ([TelegramCaptionWireQuad], Int)? {
        defer { if handle != 0 { _ = loom_bridge_free(handle) } }
        guard handle != 0 else { return (quads, offset) }
        var fetched = [TelegramCaptionWireQuad](repeating: .init(), count: count)
        guard telegram_caption_wire_take_quads(handle, [] as [UInt8], 0, &fetched, fetched.count * 16) == TELEGRAM_RUST_DONE else { return nil }
        return (fetched, 0)
    }

    static func unpack(_ raw: [UInt8], quads: [TelegramCaptionWireQuad], offset: Int, eventCount: Int, wordCount: Int, handle: UInt64) -> [CaptionEvent]? {
        guard let (items, base) = takeQuads(quads, offset: offset, count: eventCount + wordCount, handle: handle) else { return nil }
        var wordIndex = base + eventCount
        func words(_ count: Int) -> [CaptionWord] {
            defer { wordIndex += count }
            return items[wordIndex ..< wordIndex + count].map {
                CaptionWord(text: String(decoding: raw[Int($0.a) ..< Int($0.a + ($0.b >> 1))], as: UTF8.self), start: Float(bitPattern: $0.c), end: Float(bitPattern: $0.d), join: ($0.b & 1) != 0)
            }
        }
        return items[base ..< base + eventCount].map {
            switch $0.a {
            case 1: return .commit(words(Int($0.b)))
            case 2: return .partial(open: words(Int($0.b)), tail: words(Int($0.c)))
            case 3: return .language(String(decoding: raw[Int($0.b) ..< Int($0.b + $0.c)], as: UTF8.self))
            default: return .endOfTurn(at: Float(bitPattern: $0.b), probability: Float(bitPattern: $0.c))
            }
        }
    }
}
