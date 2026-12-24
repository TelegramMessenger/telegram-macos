import Foundation

typealias SvgText = ArraySlice<UInt8>

func svgIsSpace(_ byte: UInt8) -> Bool { byte == 32 || (byte >= 9 && byte <= 13) }
func svgIsDigit(_ byte: UInt8) -> Bool { byte >= 48 && byte <= 57 }

extension ArraySlice where Element == UInt8 {
    func byte(_ index: Int) -> UInt8 { index < endIndex ? self[index] : 0 }

    func skippingSpaces(_ index: inout Int, and extra: UInt8 = 32) {
        while index < endIndex, svgIsSpace(self[index]) || self[index] == extra { index += 1 }
    }

    func starts(_ prefix: [UInt8], at index: Int, ignoresCase: Bool = false) -> Bool {
        guard endIndex - index >= prefix.count else { return false }
        for offset in prefix.indices {
            let byte = self[index + offset]
            if (ignoresCase && byte >= 65 && byte <= 90 ? byte | 32 : byte) != prefix[offset] { return false }
        }
        return true
    }

    func range(of word: String) -> Range<Int>? {
        let word = Array(word.utf8)
        return indices.first { self[$0] | 32 == word[0] | 32 && starts(word, at: $0, ignoresCase: true) }.map { $0 ..< $0 + word.count }
    }

    func contains(_ word: String) -> Bool {
        let word = Array(word.utf8)
        return indices.contains { starts(word, at: $0) }
    }

    private func digits(_ index: inout Int) -> Int64 {
        var value: Int64 = 0, isFull = false
        while svgIsDigit(byte(index)) {
            let (tens, first) = value.multipliedReportingOverflow(by: 10)
            let (sum, second) = tens.addingReportingOverflow(Int64(self[index] - 48))
            if first || second { isFull = true } else if !isFull { value = sum }
            index += 1
        }
        return isFull ? .max : value
    }

    var number: Double {
        var index = startIndex, result = 0.0, isNumber = false
        let isNegative = byte(index) == UInt8(ascii: "-")
        if isNegative || byte(index) == UInt8(ascii: "+") { index += 1 }
        if svgIsDigit(byte(index)) {
            result = Double(digits(&index))
            isNumber = true
        }
        if byte(index) == UInt8(ascii: ".") {
            index += 1
            if svgIsDigit(byte(index)) {
                let start = index, fraction = digits(&index)
                result += Double(fraction) / pow(10, Double(index - start))
                isNumber = true
            }
        }
        guard isNumber else { return 0 }
        if byte(index) | 32 == UInt8(ascii: "e") {
            index += 1
            skippingSpaces(&index)
            let isSmall = byte(index) == UInt8(ascii: "-")
            if isSmall || byte(index) == UInt8(ascii: "+") { index += 1 }
            if svgIsDigit(byte(index)) {
                let power = Double(digits(&index))
                result *= pow(10, isSmall ? -power : power)
            }
        }
        return isNegative ? -result : result
    }

    func nextNumber(_ index: inout Int) -> SvgText {
        let start = index
        func sign() { if byte(index) == UInt8(ascii: "-") || byte(index) == UInt8(ascii: "+") { index += 1 } }
        func digits() { while svgIsDigit(byte(index)) { index += 1 } }
        sign()
        digits()
        if byte(index) == UInt8(ascii: ".") {
            index += 1
            digits()
        }
        if byte(index) | 32 == UInt8(ascii: "e"), byte(index + 1) != UInt8(ascii: "m"), byte(index + 1) != UInt8(ascii: "x") {
            index += 1
            sign()
            digits()
        }
        return self[start ..< index].prefix(63)
    }

    func nextValue(_ index: inout Int) -> Double {
        var place = index, value: Int64 = 0, power = 1.0, count = 0
        let isNegative = byte(place) == UInt8(ascii: "-")
        if isNegative || byte(place) == UInt8(ascii: "+") { place += 1 }
        while count < 18, svgIsDigit(byte(place)) { (value, place, count) = (value * 10 + Int64(self[place] - 48), place + 1, count + 1) }
        var result = Double(value)
        if byte(place) == UInt8(ascii: ".") {
            (value, place) = (0, place + 1)
            while count < 18, svgIsDigit(byte(place)) { (value, place, count, power) = (value * 10 + Int64(self[place] - 48), place + 1, count + 1, power * 10) }
            result += Double(value) / power
        }
        guard count > 0, count < 18, byte(place) | 32 != UInt8(ascii: "e") else { return nextNumber(&index).number }
        index = place
        return isNegative ? -result : result
    }

    func startsNumber(at index: Int) -> Bool {
        let byte = byte(index)
        return byte == UInt8(ascii: "-") || byte == UInt8(ascii: "+") || byte == UInt8(ascii: ".") || svgIsDigit(byte)
    }

    func nextPathItem(_ index: inout Int) -> SvgText {
        skippingSpaces(&index, and: UInt8(ascii: ","))
        guard index < endIndex else { return self[index ..< index] }
        if startsNumber(at: index) { return nextNumber(&index) }
        index += 1
        return self[index - 1 ..< index]
    }
}

extension ArraySlice where Element == UInt8 {
    func pixels(fontSize: Float, from origin: Float = 0, of length: Float = 0) -> Float {
        var index = startIndex
        let value = Float(nextNumber(&index).number), inch: Float = 96
        switch (byte(index), byte(index + 1)) {
        case (UInt8(ascii: "p"), UInt8(ascii: "t")): return value / 72 * inch
        case (UInt8(ascii: "p"), UInt8(ascii: "c")): return value / 6 * inch
        case (UInt8(ascii: "m"), UInt8(ascii: "m")): return value / 25.4 * inch
        case (UInt8(ascii: "c"), UInt8(ascii: "m")): return value / 2.54 * inch
        case (UInt8(ascii: "i"), UInt8(ascii: "n")): return value * inch
        case (UInt8(ascii: "%"), _): return origin + value / 100 * length
        case (UInt8(ascii: "e"), UInt8(ascii: "m")): return value * fontSize
        case (UInt8(ascii: "e"), UInt8(ascii: "x")): return value * fontSize * 0.52
        default: return value
        }
    }
}

struct SvgMatrix: Equatable {
    static let identity = SvgMatrix(a: 1, b: 0, c: 0, d: 1, x: 0, y: 0)

    var a: Float, b: Float, c: Float, d: Float, x: Float, y: Float

    func followed(by s: SvgMatrix) -> SvgMatrix {
        SvgMatrix(a: a * s.a + b * s.c, b: a * s.b + b * s.d, c: c * s.a + d * s.c, d: c * s.b + d * s.d, x: x * s.a + y * s.c + s.x, y: x * s.b + y * s.d + s.y)
    }

    func point(_ px: Float, _ py: Float) -> (Float, Float) { (px * a + py * c + x, px * b + py * d + y) }
    func vector(_ px: Float, _ py: Float) -> (Float, Float) { (px * a + py * c, px * b + py * d) }

    var averageScale: Float { ((a * a + c * c).squareRoot() + (b * b + d * d).squareRoot()) * 0.5 }

    static func rotation(_ degrees: Float) -> SvgMatrix {
        let angle = degrees / 180 * svgPi, cosine = cos(angle), sine = sin(angle)
        return SvgMatrix(a: cosine, b: sine, c: -sine, d: cosine, x: 0, y: 0)
    }

    static func moved(_ x: Float, _ y: Float) -> SvgMatrix { SvgMatrix(a: 1, b: 0, c: 0, d: 1, x: x, y: y) }

    init(a: Float, b: Float, c: Float, d: Float, x: Float, y: Float) { (self.a, self.b, self.c, self.d, self.x, self.y) = (a, b, c, d, x, y) }

    init(_ text: SvgText) {
        self = .identity
        var index = text.startIndex
        while index < text.endIndex {
            guard let kind = Self.kinds.first(where: { text.starts($0.name, at: index) }) else {
                index += 1
                continue
            }
            guard let values = Self.arguments(text, &index, limit: kind.limit) else { return }
            if let step = kind.make(values) { self = step.followed(by: self) }
        }
    }

    private static func arguments(_ text: SvgText, _ index: inout Int, limit: Int) -> [Float]? {
        guard let open = text[index...].firstIndex(of: UInt8(ascii: "(")), let end = text[open...].firstIndex(of: UInt8(ascii: ")")) else { return nil }
        var values: [Float] = [], place = open
        while place < end {
            guard text.startsNumber(at: place) else {
                place += 1
                continue
            }
            let value = Float(text.nextNumber(&place).number)
            if values.count < limit { values.append(value) }
        }
        index = end
        return values
    }

    private static let kinds: [(name: [UInt8], limit: Int, make: ([Float]) -> SvgMatrix?)] = [
        (Array("matrix".utf8), 6, { $0.count == 6 ? SvgMatrix(a: $0[0], b: $0[1], c: $0[2], d: $0[3], x: $0[4], y: $0[5]) : nil }),
        (Array("translate".utf8), 2, { $0.isEmpty ? nil : .moved($0[0], $0.count > 1 ? $0[1] : 0) }),
        (Array("scale".utf8), 2, { $0.isEmpty ? nil : SvgMatrix(a: $0[0], b: 0, c: 0, d: $0.count > 1 ? $0[1] : $0[0], x: 0, y: 0) }),
        (Array("rotate".utf8), 3, { values in
            guard let angle = values.first else { return nil }
            guard values.count > 1 else { return SvgMatrix.identity.followed(by: .rotation(angle)) }
            let x = values[1], y = values.count > 2 ? values[2] : 0
            return SvgMatrix.identity.followed(by: .moved(-x, -y)).followed(by: .rotation(angle)).followed(by: .moved(x, y))
        }),
        (Array("skewX".utf8), 1, { $0.isEmpty ? nil : SvgMatrix(a: 1, b: 0, c: tan($0[0] / 180 * svgPi), d: 1, x: 0, y: 0) }),
        (Array("skewY".utf8), 1, { $0.isEmpty ? nil : SvgMatrix(a: 1, b: tan($0[0] / 180 * svgPi), c: 0, d: 1, x: 0, y: 0) }),
    ]
}

let svgPi: Float = 3.14159265358979323846264338327
