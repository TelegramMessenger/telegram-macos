import Foundation

public func cut_long_message(_ message: String, _ limit: Int) -> [String] {
    let units = Array(message.utf16)
    guard units.count >= limit, limit > 0 else { return [message] }
    func isMember(_ set: CharacterSet, _ unit: UInt16) -> Bool { Unicode.Scalar(unit).map(set.contains) ?? false }
    var parts: [String] = [], start = 0
    while start < units.count {
        let rest = units[start ..< min(units.count, start + limit)]
        var end = rest.endIndex
        if rest.count == limit {
            let paragraph = rest.indices.dropFirst().last { units[$0] == 10 && units[$0 - 1] == 10 }
            if let last = paragraph ?? rest.lastIndex(where: { isMember(.newlines, $0) }) ?? rest.lastIndex(where: { isMember(.whitespaces, $0) }) {
                end = last + 1
            } else if end < units.count {
                let character = message.rangeOfComposedCharacterSequence(at: String.Index(utf16Offset: end, in: message)).lowerBound.utf16Offset(in: message)
                if character > start { end = character }
            }
        }
        parts.append(String(decoding: units[start ..< end], as: UTF16.self))
        start = end
    }
    return parts
}
