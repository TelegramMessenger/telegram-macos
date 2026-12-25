struct DocumentMarkdownLine {
    struct Marker {
        let character: UInt8
        let number: Int
        let length: Int
    }

    static let tab = 4

    let bytes: [UInt8]
    let end: Int
    private(set) var offset: Int
    private(set) var text: Int
    private var column = 0
    private var textColumn = 0
    private var isInsideTab = false

    init(_ bytes: [UInt8], from start: Int, to end: Int) {
        self.bytes = bytes
        self.end = end
        offset = start
        text = start
        findText()
    }

    var indent: Int { textColumn - column }
    var isIndented: Bool { indent >= Self.tab }
    var isBlank: Bool { text == end }
    var first: UInt8 { text < end ? bytes[text] : 0 }

    func isBlank(from index: Int) -> Bool { bytes[index ..< end].allSatisfy(\.isMarkdownBlank) }

    private func run(_ byte: UInt8, from index: Int) -> Int {
        bytes[index ..< end].firstIndex { $0 != byte } ?? end
    }

    private mutating func findText() {
        text = offset
        textColumn = column
        while text < end, bytes[text].isMarkdownBlank {
            textColumn += bytes[text] == 0x09 ? Self.tab - textColumn % Self.tab : 1
            text += 1
        }
    }

    mutating func skip(columns: Int) {
        var left = columns
        while left > 0, offset < end {
            let width = bytes[offset] == 0x09 ? Self.tab - column % Self.tab : 1
            isInsideTab = width > left
            column += min(width, left)
            left -= width
            if !isInsideTab { offset += 1 }
        }
        if offset > text { findText() }
    }

    mutating func skipIndent() {
        offset = text
        column = textColumn
        isInsideTab = false
    }

    mutating func skipQuoteMark() {
        skipIndent()
        skip(columns: 1)
        if offset < end, bytes[offset].isMarkdownBlank { skip(columns: 1) }
    }

    mutating func skipMarker(_ marker: Marker) -> Int {
        let width = indent + marker.length
        skipIndent()
        skip(columns: marker.length)
        let padding = isBlank || indent > Self.tab ? 1 : indent
        skip(columns: padding)
        return width + padding
    }

    func appendRest(to content: inout [UInt8]) {
        if isInsideTab { content.append(contentsOf: repeatElement(0x20, count: Self.tab - column % Self.tab)) }
        content.append(contentsOf: bytes[min(offset + (isInsideTab ? 1 : 0), end) ..< end])
        content.append(0x0a)
    }

    func appendText(to content: inout [UInt8]) {
        content.append(contentsOf: bytes[text ..< end])
        content.append(0x0a)
    }

    static func withoutBlankEnd(_ content: [UInt8]) -> ArraySlice<UInt8> {
        let last = content.lastIndex { !$0.isMarkdownSpace } ?? 0
        return content[...(content[last...].firstIndex(of: 0x0a) ?? last)]
    }

    func fence(minimum: Int) -> (mark: UInt8, end: Int)? {
        guard first == UInt8(ascii: "`") || first == UInt8(ascii: "~") else { return nil }
        let end = run(first, from: text)
        return end - text >= minimum ? (first, end) : nil
    }

    var headingLevel: Int? {
        guard first == UInt8(ascii: "#") else { return nil }
        let end = run(first, from: text)
        return end - text <= 6 && (end == self.end || bytes[end].isMarkdownBlank) ? end - text : nil
    }

    func headingText(level: Int) -> [UInt8] {
        var range = bytes.markdownTrimmed(text + level ..< end)
        let marks = bytes[range].reversed().prefix { $0 == UInt8(ascii: "#") }.count
        if marks == range.count || marks > 0 && bytes[range.upperBound - marks - 1].isMarkdownBlank {
            range = bytes.markdownTrimmed(range.lowerBound ..< range.upperBound - marks)
        }
        return Array(bytes[range])
    }

    var setextLevel: Int? {
        guard first == UInt8(ascii: "=") || first == UInt8(ascii: "-"), isBlank(from: run(first, from: text)) else { return nil }
        return first == UInt8(ascii: "=") ? 1 : 2
    }

    var isThematicBreak: Bool {
        guard first == UInt8(ascii: "*") || first == UInt8(ascii: "-") || first == UInt8(ascii: "_") else { return false }
        var count = 0
        for byte in bytes[text ..< end] where !byte.isMarkdownBlank {
            guard byte == first else { return false }
            count += 1
        }
        return count >= 3
    }

    func marker(interruptsParagraph: Bool) -> Marker? {
        var next = text, number = 1
        if first == UInt8(ascii: "-") || first == UInt8(ascii: "+") || first == UInt8(ascii: "*") {
            next += 1
        } else {
            while next < end, next - text < 9, bytes[next].isMarkdownDigit { next += 1 }
            guard next > text, next < end, bytes[next] == UInt8(ascii: ".") || bytes[next] == UInt8(ascii: ")") else { return nil }
            number = bytes[text ..< next].reduce(0) { $0 * 10 + Int($1 - 0x30) }
            next += 1
        }
        guard next == end || bytes[next].isMarkdownBlank else { return nil }
        if interruptsParagraph, number != 1 || isBlank(from: next) { return nil }
        return Marker(character: bytes[next - 1], number: number, length: next - text)
    }
}
