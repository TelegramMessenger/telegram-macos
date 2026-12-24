enum DocumentMarkdownTable {
    private static let pipe = UInt8(ascii: "|"), colon = UInt8(ascii: ":")

    static func lastLine(_ content: [UInt8]) -> Range<Int> {
        let start = content.dropLast().lastIndex(of: 0x0a).map { $0 + 1 } ?? 0
        return start ..< content.count
    }

    static func cells(_ bytes: [UInt8], _ range: Range<Int>) -> [[UInt8]] {
        let row = range.lowerBound ..< bytes.markdownTrimmed(range).upperBound
        var cells: [[UInt8]] = [], cell: [UInt8] = []
        var index = row.lowerBound + (row.isEmpty || bytes[row.lowerBound] != pipe ? 0 : 1)
        func trimmed() -> [UInt8] { Array(cell[cell.markdownTrimmed(0 ..< cell.count)]) }
        while index < row.upperBound {
            if bytes[index] == pipe {
                cells.append(trimmed())
                cell = []
            } else if bytes[index] == UInt8(ascii: "\\"), index + 1 < row.upperBound, bytes[index + 1] == pipe {
                cell.append(pipe)
                index += 1
            } else {
                cell.append(bytes[index])
            }
            index += 1
        }
        let last = trimmed()
        return last.isEmpty ? cells : cells + [last]
    }

    static func unescaped(_ content: ArraySlice<UInt8>) -> [UInt8] {
        content.indices.filter { content[$0] != UInt8(ascii: "\\") || $0 + 1 == content.endIndex || content[$0 + 1] != pipe }.map { content[$0] }
    }

    static func alignments(_ bytes: [UInt8], _ range: Range<Int>) -> [Int]? {
        let row = bytes.markdownTrimmed(range)
        guard !row.isEmpty, bytes[row].allSatisfy({ $0 == pipe || $0 == colon || $0 == UInt8(ascii: "-") || $0.isMarkdownSpace }) else { return nil }
        var parts = bytes[row].split(separator: pipe, omittingEmptySubsequences: false)
        if parts.count > 1, parts[0].isEmpty { parts.removeFirst() }
        if parts.count > 1, parts[parts.count - 1].isEmpty { parts.removeLast() }
        var columns: [Int] = []
        for part in parts {
            var mark = bytes[bytes.markdownTrimmed(part.startIndex ..< part.endIndex)]
            let left = mark.first == colon, right = mark.count > 1 && mark.last == colon
            if left { mark.removeFirst() }
            if right { mark.removeLast() }
            guard !mark.isEmpty, mark.allSatisfy({ $0 == UInt8(ascii: "-") }) else { return nil }
            columns.append(right ? left ? 1 : 2 : 0)
        }
        return columns
    }
}
