import Foundation

struct CaptionWireWriter {
    private(set) var data = Data()

    mutating func put<T: FixedWidthInteger>(_ value: T) {
        for shift in stride(from: T.bitWidth - 8, through: 0, by: -8) {
            data.append(UInt8(truncatingIfNeeded: value >> shift))
        }
    }

    mutating func put(_ value: Float) { put(value.bitPattern) }

    mutating func put(_ value: Data) {
        put(UInt32(value.count))
        data.append(value)
    }

    mutating func put(_ value: String) { put(Data(value.utf8)) }
}

struct CaptionWireReader {
    private let data: Data
    private var offset: Int

    init(_ data: Data) {
        self.data = data
        offset = data.startIndex
    }

    var isAtEnd: Bool { offset == data.endIndex }

    mutating func take<T: FixedWidthInteger>(_ type: T.Type = T.self) -> T? {
        let end = offset + T.bitWidth / 8
        guard end <= data.endIndex else { return nil }
        defer { offset = end }
        return T(truncatingIfNeeded: data[offset ..< end].reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
    }

    mutating func takeFloat() -> Float? {
        take(UInt32.self).map(Float.init(bitPattern:)).flatMap { $0.isFinite ? $0 : nil }
    }

    mutating func takeCount(limit: Int, minimumBytes: Int) -> Int? {
        guard let count = take(UInt32.self), count <= limit, Int(count) * minimumBytes <= data.endIndex - offset else { return nil }
        return Int(count)
    }

    mutating func takeData(limit: Int) -> Data? {
        guard let count = takeCount(limit: limit, minimumBytes: 1) else { return nil }
        defer { offset += count }
        return Data(data[offset ..< offset + count])
    }

    mutating func takeString(limit: Int) -> String? {
        takeData(limit: limit).flatMap { String(data: $0, encoding: .utf8) }
    }
}

public enum CaptionEventWire {
    public static let maximumBytes = 1024 * 1024
    public static let maximumEvents = 1024
    public static let maximumWords = 16 * 1024
    public static let maximumTextBytes = 4 * 1024

    public static func encode(_ events: [CaptionEvent]) -> Data? {
        var writer = CaptionWireWriter()
        put(events, to: &writer)
        return decode(writer.data) == nil ? nil : writer.data
    }

    public static func decode(_ data: Data) -> [CaptionEvent]? {
        guard data.count <= maximumBytes else { return nil }
        var reader = CaptionWireReader(data)
        guard let events = take(from: &reader), reader.isAtEnd else { return nil }
        return events
    }

    private static func put(_ events: [CaptionEvent], to writer: inout CaptionWireWriter) {
        writer.put(UInt32(events.count))
        for event in events {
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

    private static func put(_ words: [CaptionWord], to writer: inout CaptionWireWriter) {
        writer.put(UInt32(words.count))
        for word in words {
            writer.put(word.text)
            writer.put(word.start)
            writer.put(word.end)
            writer.put(UInt8(word.join ? 1 : 0))
        }
    }

    private static func take(from reader: inout CaptionWireReader) -> [CaptionEvent]? {
        guard let count = reader.takeCount(limit: maximumEvents, minimumBytes: 5) else { return nil }
        var events: [CaptionEvent] = []
        var words = 0
        for _ in 0 ..< count {
            switch reader.take(UInt8.self) {
            case 1:
                guard let committed = takeWords(from: &reader, total: &words) else { return nil }
                events.append(.commit(committed))
            case 2:
                guard let open = takeWords(from: &reader, total: &words), let tail = takeWords(from: &reader, total: &words) else { return nil }
                events.append(.partial(open: open, tail: tail))
            case 3:
                guard let code = reader.takeString(limit: LiveCaptionsXPCInterface.maximumLanguagesLength) else { return nil }
                events.append(.language(code))
            case 4:
                guard let time = reader.takeFloat(), let probability = reader.takeFloat() else { return nil }
                events.append(.endOfTurn(at: time, probability: probability))
            default:
                return nil
            }
        }
        return events
    }

    private static func takeWords(from reader: inout CaptionWireReader, total: inout Int) -> [CaptionWord]? {
        guard let count = reader.takeCount(limit: maximumWords - total, minimumBytes: 13) else { return nil }
        total += count
        var words: [CaptionWord] = []
        for _ in 0 ..< count {
            guard let text = reader.takeString(limit: maximumTextBytes), let start = reader.takeFloat(), let end = reader.takeFloat(),
                  let join = reader.take(UInt8.self), join <= 1 else { return nil }
            words.append(CaptionWord(text: text, start: start, end: end, join: join == 1))
        }
        return words
    }
}
