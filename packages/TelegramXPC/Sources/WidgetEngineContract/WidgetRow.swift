import Foundation
import TelegramRust

enum WidgetRule: UInt8 {
    case input = 16, event, reply, request, validatorReply, validatorOpen
}

struct WidgetRow {
    private let body: Data
    private var words: TelegramRustReader
    private var broken = false

    static func read<T>(_ rule: WidgetRule, _ body: Data, prefix: [UInt8] = [], _ value: (inout WidgetRow) -> T?) -> T? {
        var input = [UInt8]()
        input.reserveCapacity(1 + prefix.count + body.count)
        input.append(rule.rawValue)
        input += prefix
        input += body
        guard let bytes = telegram_helper_rules(0, input, input.count).bytes else { return nil }
        var row = WidgetRow(body: body, words: TelegramRustReader(bytes))
        let result = value(&row)
        return row.broken ? nil : result
    }

    private mutating func take<Word: FixedWidthInteger>(_: Word.Type) -> Word {
        guard let word = words.word(Word.self) else {
            broken = true
            return 0
        }
        return word
    }

    mutating func word() -> UInt32 { take(UInt32.self) }
    mutating func flag() -> Bool { word() != 0 }
    mutating func number() -> Int { Int(truncatingIfNeeded: take(UInt64.self)) }
    mutating func double() -> Double { Double(bitPattern: take(UInt64.self)) }

    mutating func slice() -> Data {
        guard let start = Int(exactly: word()), let length = Int(exactly: word()), start <= body.count, length <= body.count - start else {
            broken = true
            return Data()
        }
        let first = body.startIndex + start
        return body[first ..< first + length]
    }

    mutating func data() -> Data { Data(slice()) }
    mutating func text() -> String { String(decoding: slice(), as: UTF8.self) }
    mutating func optional<T>(_ read: (inout WidgetRow) -> T) -> T? { flag() ? read(&self) : nil }

    mutating func list<T>(_ read: (inout WidgetRow) -> T) -> [T] {
        guard let count = words.items(of: 4) else {
            broken = true
            return []
        }
        return (0 ..< count).map { _ in read(&self) }
    }
}
