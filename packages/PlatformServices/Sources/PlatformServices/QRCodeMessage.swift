import Foundation

struct QRCodeMessage {
    private static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:".utf8)
    private static let encodings: [Int: String.Encoding] = [
        1: .isoLatin1, 3: .isoLatin1, 4: .isoLatin2, 20: .shiftJIS, 21: .windowsCP1250, 22: .windowsCP1251, 23: .windowsCP1252, 26: .utf8, 27: .ascii,
    ]

    let text: String
    let bytes: [UInt8]

    init?(_ data: [UInt8], version: Int) {
        let lengths = version < 10 ? [10, 9, 8, 8] : version < 27 ? [12, 11, 16, 10] : [14, 13, 16, 12]
        var bits = QRCodeBits(data), encoding: String.Encoding?, isMarked = false
        var runs: [(encoding: String.Encoding?, bytes: [UInt8])] = []
        while bits.left >= 4, let mode = bits.next(4), mode != 0 {
            var part: [UInt8]?
            switch mode {
            case 1: part = bits.next(lengths[0]).flatMap { bits.digits($0) }
            case 2: part = bits.next(lengths[1]).flatMap { bits.letters($0, Self.alphabet) }
            case 4: part = bits.next(lengths[2]).flatMap { bits.bytes($0) }
            case 8: part = bits.next(lengths[3]).flatMap { bits.characters($0) }
            case 3: part = bits.next(16).map { _ in [] }
            case 5, 9:
                isMarked = true
                part = mode == 5 ? [] : bits.next(8).map { _ in [] }
            case 7:
                guard let known = bits.designator().flatMap({ Self.encodings[$0] }) else { return nil }
                encoding = known
                part = []
            default: break
            }
            guard var part = part else { return nil }
            if mode == 2, isMarked { part = Self.separated(part) }
            let used = mode == 8 ? .shiftJIS : encoding
            if let last = runs.last, last.encoding == used { runs[runs.count - 1].bytes += part } else { runs.append((used, part)) }
        }
        var text = ""
        for run in runs {
            let encodings = run.encoding.map { [$0] } ?? [.utf8, .isoLatin1]
            guard let part = encodings.lazy.compactMap({ String(bytes: run.bytes, encoding: $0) }).first else { return nil }
            text += part
        }
        (self.text, bytes) = (text, runs.flatMap(\.bytes))
    }

    private static func separated(_ letters: [UInt8]) -> [UInt8] {
        let percent = UInt8(ascii: "%")
        var result: [UInt8] = [], index = 0
        while index < letters.count {
            let isPair = letters[index] == percent && index + 1 < letters.count && letters[index + 1] == percent
            result.append(letters[index] == percent && !isPair ? 0x1D : letters[index])
            index += isPair ? 2 : 1
        }
        return result
    }
}

private struct QRCodeBits {
    private let data: [UInt8]
    private var position = 0

    init(_ data: [UInt8]) { self.data = data }

    var left: Int { data.count * 8 - position }

    mutating func next(_ count: Int) -> Int? {
        guard count <= left else { return nil }
        var result = 0
        for place in position ..< position + count { result = result << 1 | Int(data[place >> 3] >> (7 - UInt8(place & 7)) & 1) }
        position += count
        return result
    }

    mutating func digits(_ count: Int) -> [UInt8]? {
        var result: [UInt8] = []
        for start in stride(from: 0, to: count, by: 3) {
            let length = min(3, count - start), limit = [10, 100, 1000][length - 1]
            guard let value = next(length * 3 + 1), value < limit else { return nil }
            result += String(limit + value).utf8.dropFirst()
        }
        return result
    }

    mutating func letters(_ count: Int, _ alphabet: [UInt8]) -> [UInt8]? {
        var result: [UInt8] = []
        for start in stride(from: 0, to: count, by: 2) {
            let isPair = start + 1 < count
            guard let value = next(isPair ? 11 : 6), value < (isPair ? 45 * 45 : 45) else { return nil }
            result += isPair ? [alphabet[value / 45], alphabet[value % 45]] : [alphabet[value]]
        }
        return result
    }

    mutating func bytes(_ count: Int) -> [UInt8]? {
        guard count * 8 <= left else { return nil }
        return (0 ..< count).compactMap { _ in next(8).map { UInt8($0) } }
    }

    mutating func characters(_ count: Int) -> [UInt8]? {
        guard count * 13 <= left else { return nil }
        return (0 ..< count).compactMap { _ in next(13) }.flatMap { value -> [UInt8] in
            let joined = (value / 0xC0) << 8 | value % 0xC0, code = joined + (joined < 0x1F00 ? 0x8140 : 0xC140)
            return [UInt8(code >> 8), UInt8(code & 0xFF)]
        }
    }

    mutating func designator() -> Int? {
        guard let first = next(8) else { return nil }
        if first < 0x80 { return first }
        if first < 0xC0 { return next(8).map { (first & 0x3F) << 8 | $0 } }
        return first < 0xE0 ? next(16).map { (first & 0x1F) << 16 | $0 } : nil
    }
}
