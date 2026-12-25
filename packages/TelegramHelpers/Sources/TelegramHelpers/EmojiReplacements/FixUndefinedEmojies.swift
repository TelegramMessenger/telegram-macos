import Foundation
import Strings
import TelegramCore

private let undefinedEmojiSymbols: [(from: String, to: String)] = [(from: "✌", to: "✌️"), (from: "☺", to: "☺️"), (from: "☝", to: "☝️"), (from: "1⃣", to: "1️⃣"), (from: "2⃣", to: "2️⃣"), (from: "3⃣", to: "3️⃣"), (from: "4⃣", to: "4️⃣"), (from: "5⃣", to: "5️⃣"), (from: "6⃣", to: "6️⃣"), (from: "7⃣", to: "7️⃣"), (from: "8⃣", to: "8️⃣"), (from: "9⃣", to: "9️⃣"), (from: "0⃣", to: "0️⃣"), (from: "❤", to: "❤️"), (from: "☁", to: "☁️"), (from: "ℹ", to: "ℹ️"), (from: "✍", to: "✍️"), (from: "♥", to: "❤️"), (from: "⁉", to: "⁉️"), (from: "❣", to: "❣️"), (from: "⬅", to: "⬅️"), (from: "◻", to: "◻️"), (from: "➡", to: "➡️"), (from: "◼", to: "◼️")]

public func fixingUndefinedEmojies(_ text: String, entities: [MessageTextEntity]) -> (text: String, entities: [MessageTextEntity]) {
    var string = text as NSString
    var ranges = entities.map { NSRange(location: $0.range.lowerBound, length: $0.range.upperBound - $0.range.lowerBound) }
    for symbol in undefinedEmojiSymbols {
        let replacement = symbol.to as NSString
        while true {
            let found = string.range(of: symbol.from)
            guard found.location != NSNotFound else { break }
            string = (string.substring(to: found.location) + symbol.to + string.substring(from: NSMaxRange(found))) as NSString
            let delta = replacement.length - found.length
            let end = NSMaxRange(found), replaced = found.location + replacement.length
            ranges = ranges.map { range in
                let lower = range.location, upper = NSMaxRange(range)
                if upper <= found.location { return range }
                if lower >= end { return NSRange(location: lower + delta, length: range.length) }
                let start = lower <= found.location ? lower : replaced
                let stop = upper >= end ? upper + delta : replaced
                return NSRange(location: start, length: max(0, stop - start))
            }
        }
    }
    let fixed = zip(entities, ranges).map { entity, range in MessageTextEntity(range: range.location ..< NSMaxRange(range), type: entity.type) }
    return (string as String, fixed)
}
