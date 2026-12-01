import Foundation

public enum ChatAgentMarkupCodec {
    public static func encode(_ text: String, ranges: [Range<Int>]) -> String? {
        let string = text as NSString
        guard !ranges.isEmpty else {
            return text
        }
        for range in ranges where range.lowerBound < 0 || range.upperBound > string.length || range.isEmpty {
            return nil
        }
        for i in ranges.indices {
            for j in ranges.indices where i < j {
                let a = ranges[i], b = ranges[j]
                let disjoint = a.upperBound <= b.lowerBound || b.upperBound <= a.lowerBound
                let nested = (a.lowerBound <= b.lowerBound && b.upperBound <= a.upperBound) || (b.lowerBound <= a.lowerBound && a.upperBound <= b.upperBound)
                if !disjoint && !nested {
                    return nil
                }
            }
        }
        var opens: [Int: [Int]] = [:]
        var closes: [Int: [Int]] = [:]
        for (index, range) in ranges.enumerated() {
            opens[range.lowerBound, default: []].append(index)
            closes[range.upperBound, default: []].append(index)
        }
        func length(_ index: Int) -> Int {
            return ranges[index].count
        }
        let boundaries = Set(opens.keys).union(closes.keys).union([0, string.length]).sorted()
        var result = ""
        var previous = 0
        for position in boundaries {
            if position > previous {
                result += string.substring(with: NSRange(location: previous, length: position - previous))
                previous = position
            }
            for index in (closes[position] ?? []).sorted(by: { length($0) != length($1) ? length($0) < length($1) : $0 > $1 }) {
                result += "</f\(index)>"
            }
            for index in (opens[position] ?? []).sorted(by: { length($0) != length($1) ? length($0) > length($1) : $0 < $1 }) {
                result += "<f\(index)>"
            }
        }
        return result
    }

    public static func decode(_ marked: String, count: Int) -> (text: String, ranges: [Range<Int>])? {
        let source = marked as NSString
        let pattern = try! NSRegularExpression(pattern: "</?f([0-9]{1,3})>")
        var text = ""
        var length = 0
        var cursor = 0
        var starts: [Int: Int] = [:]
        var stack: [Int] = []
        var ranges: [Int: Range<Int>] = [:]
        for match in pattern.matches(in: marked, range: NSRange(location: 0, length: source.length)) {
            let chunk = source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            text += chunk
            length += (chunk as NSString).length
            cursor = match.range.location + match.range.length
            guard let index = Int(source.substring(with: match.range(at: 1))), index < count else {
                return nil
            }
            if source.substring(with: match.range).hasPrefix("</") {
                guard stack.last == index, let start = starts[index] else {
                    return nil
                }
                stack.removeLast()
                guard length > start else {
                    return nil
                }
                ranges[index] = start ..< length
            } else {
                guard starts[index] == nil else {
                    return nil
                }
                starts[index] = length
                stack.append(index)
            }
        }
        guard stack.isEmpty, ranges.count == count else {
            return nil
        }
        text += source.substring(from: cursor)
        return (text, (0 ..< count).map { ranges[$0]! })
    }
}
