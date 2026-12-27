import Foundation

func text(_ word: Substring) -> String {
    let digits = Array(word.dropFirst())
    var units: [UInt16] = []
    for start in stride(from: 0, to: digits.count, by: 4) { units.append(UInt16(String(digits[start..<start + 4]), radix: 16)!) }
    return String(decoding: units, as: UTF16.self)
}
func hex<S: Sequence>(_ units: S) -> String where S.Element == UInt16 {
    units.map { String(format: "%04x", $0) }.joined()
}
func show(_ ranges: [Range<Int>]) -> String { ranges.map { " \($0.lowerBound)-\($0.upperBound)" }.joined() }

while let line = readLine() {
    var words = line.split(separator: " ")[...]
    func next() -> Substring { words.removeFirst() }
    func number() -> Int { Int(next())! }
    let kind = next()
    let source = text(next())
    var list: [(range: Range<Int>, text: String)] = []
    for _ in 0..<number() {
        let location = number(), length = number()
        list.append((PreviewEdits.offsets(location: location, length: length), text(next())))
    }
    var marks: [Range<Int>] = []
    for _ in 0..<number() {
        let location = number(), length = number()
        marks.append(PreviewEdits.offsets(location: location, length: length))
    }
    let edits: PreviewEdits?
    var out: String
    if kind == "r" {
        var result = source
        edits = PreviewEdits.remove(list.map(\.range), from: &result)
        out = "t" + hex(result.utf16)
    } else {
        var units = Array(source.utf16)
        edits = PreviewEdits(backToFront: list, in: &units)
        out = "t" + hex(units)
    }
    for mark in marks { out += " |" + show(PreviewEdits.pieces(of: mark, outside: list.map(\.range))) }
    guard let edits else {
        print(out + " none")
        continue
    }
    out += " :" + show(edits.ranges) + " i" + edits.indices.description
    for range in edits.ranges { out += " o" + hex(edits.original(range).utf16) }
    for mark in marks {
        let moved = edits.remap(mark).map { show([$0]) } ?? "nil"
        out += " [\(moved);\(show(edits.remaining(mark)))]"
    }
    print(out)
}
