import Foundation

public func messageParts(_ text: String, limit: Int) -> [String] {
    let units = Array(text.utf16)
    guard units.count >= limit, limit > 1 else { return [text] }
    func isIn(_ set: CharacterSet) -> (UInt16) -> Bool { { Unicode.Scalar($0).map(set.contains) == true } }
    var parts: [String] = [], start = 0
    while start < units.count {
        var end = min(start + limit, units.count)
        if end - start == limit {
            let chunk = units[start ..< end]
            if let cut = chunk.indices.dropFirst().last(where: { chunk[$0] == 10 && chunk[$0 - 1] == 10 }) ?? chunk.lastIndex(where: isIn(.newlines)) ?? chunk.lastIndex(where: isIn(.whitespaces)) {
                end = cut + 1
            } else if end < units.count, UTF16.isLeadSurrogate(units[end - 1]), UTF16.isTrailSurrogate(units[end]) {
                end -= 1
            }
        }
        parts.append(String(decoding: units[start ..< end], as: UTF16.self))
        start = end
    }
    return parts
}
