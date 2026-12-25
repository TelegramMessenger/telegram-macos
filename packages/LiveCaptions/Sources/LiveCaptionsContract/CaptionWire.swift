import Foundation
import PlatformServices

public enum CaptionEventWire {
    public static let maximumBytes = 1024 * 1024
    public static let maximumEvents = 1024
    public static let maximumWords = 16 * 1024
    public static let maximumTextBytes = 4 * 1024

    public static func encode(_ events: [CaptionEvent]) -> Data? {
        let data = IsolatedWriter.write { put(events, to: &$0) }
        return decode(data) == nil ? nil : data
    }

    public static func decode(_ data: Data) -> [CaptionEvent]? {
        guard data.count <= maximumBytes else { return nil }
        return IsolatedReader.read(data) { try read(from: &$0) }
    }

    private static func put(_ events: [CaptionEvent], to writer: inout IsolatedWriter) {
        writer.put(events) { writer, event in
            switch event {
            case let .commit(words):
                writer.put(UInt8(1))
                put(words, to: &writer)
            case let .partial(open, tail):
                writer.put(UInt8(2))
                put(open, to: &writer)
                put(tail, to: &writer)
            case let .language(code):
                writer.put(UInt8(3))
                writer.put(code)
            case let .endOfTurn(time, probability):
                writer.put(UInt8(4))
                writer.put(time)
                writer.put(probability)
            }
        }
    }

    private static func put(_ words: [CaptionWord], to writer: inout IsolatedWriter) {
        writer.put(words) { writer, word in
            writer.put(word.text)
            writer.put(word.start)
            writer.put(word.end)
            writer.put(word.join)
        }
    }

    private static func read(from reader: inout IsolatedReader) throws -> [CaptionEvent] {
        var words = 0
        return try reader.array(maximum: maximumEvents, minimumBytes: 5) { reader in
            switch try reader.integer(UInt8.self) {
            case 1: return .commit(try readWords(from: &reader, total: &words))
            case 2:
                let open = try readWords(from: &reader, total: &words)
                return .partial(open: open, tail: try readWords(from: &reader, total: &words))
            case 3: return .language(try reader.string(maximum: LiveCaptionsXPCInterface.maximumLanguagesLength))
            case 4: return .endOfTurn(at: try reader.float(), probability: try reader.float())
            default: throw IsolatedFailureCode.malformedInput
            }
        }
    }

    private static func readWords(from reader: inout IsolatedReader, total: inout Int) throws -> [CaptionWord] {
        let words = try reader.array(maximum: maximumWords - total, minimumBytes: 13) { reader in
            CaptionWord(text: try reader.string(maximum: maximumTextBytes), start: try reader.float(), end: try reader.float(), join: try reader.bool())
        }
        total += words.count
        return words
    }
}
