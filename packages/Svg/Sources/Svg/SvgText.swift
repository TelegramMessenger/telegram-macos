import Foundation

typealias SvgText = ArraySlice<UInt8>

func svgIsSpace(_ byte: UInt8) -> Bool { byte == 32 || (byte >= 9 && byte <= 13) }
func svgIsDigit(_ byte: UInt8) -> Bool { byte >= 48 && byte <= 57 }

@inline(__always)
func svgPowerOfTen(_ count: Int) -> Double {
    switch count {
    case 1: 1e1; case 2: 1e2; case 3: 1e3; case 4: 1e4; case 5: 1e5; case 6: 1e6
    case 7: 1e7; case 8: 1e8; case 9: 1e9; case 10: 1e10; case 11: 1e11; case 12: 1e12
    case 13: 1e13; case 14: 1e14; case 15: 1e15; case 16: 1e16; case 17: 1e17; case 18: 1e18
    default: 1e0
    }
}

@inline(__always)
func svgBytesEqual(_ bytes: [UInt8], _ range: Range<Int>, _ word: String) -> Bool {
    let utf8 = word.utf8
    guard range.count == utf8.count else { return false }
    var i = range.lowerBound
    for b in utf8 {
        if bytes[i] != b { return false }
        i &+= 1
    }
    return true
}

extension ArraySlice where Element == UInt8 {
    @inline(__always)
    func byte(_ index: Int) -> UInt8 { index < endIndex ? self[index] : 0 }

    @inline(__always)
    func skippingSpaces(_ index: inout Int, and extra: UInt8 = 32) {
        let end = endIndex
        while index < end {
            let b = self[index]
            if b == 32 || b == extra || (b >= 9 && b <= 13) { index &+= 1 } else { break }
        }
    }

    @inline(__always)
    func starts<S: Collection>(_ prefix: S, at index: Int, ignoresCase: Bool = false) -> Bool where S.Element == UInt8 {
        guard endIndex - index >= prefix.count else { return false }
        var place = index
        if ignoresCase {
            for target in prefix {
                let byte = self[place]
                if (byte >= 65 && byte <= 90 ? byte | 32 : byte) != target { return false }
                place &+= 1
            }
        } else {
            for target in prefix {
                if self[place] != target { return false }
                place &+= 1
            }
        }
        return true
    }

    @inline(__always)
    func equals(_ word: String) -> Bool {
        let utf8 = word.utf8
        guard count == utf8.count else { return false }
        return starts(utf8, at: startIndex)
    }

    func range(of word: String) -> Range<Int>? {
        let utf8 = word.utf8
        guard let first = utf8.first, count >= utf8.count else { return nil }
        let limit = endIndex - utf8.count, head = first | 32
        var index = startIndex
        while index <= limit {
            if self[index] | 32 == head, starts(utf8, at: index, ignoresCase: true) { return index ..< index + utf8.count }
            index += 1
        }
        return nil
    }

    func contains(_ word: String) -> Bool {
        let utf8 = word.utf8
        guard let first = utf8.first, count >= utf8.count else { return false }
        let limit = endIndex - utf8.count
        var index = startIndex
        while index <= limit {
            if self[index] == first, starts(utf8, at: index) { return true }
            index += 1
        }
        return false
    }

    private func digits(_ index: inout Int) -> Int64 {
        var value: Int64 = 0, isFull = false
        let end = endIndex
        while index < end {
            let digit = self[index] &- 48
            guard digit <= 9 else { break }
            let (tens, first) = value.multipliedReportingOverflow(by: 10)
            let (sum, second) = tens.addingReportingOverflow(Int64(digit))
            if first || second { isFull = true } else if !isFull { value = sum }
            index += 1
        }
        return isFull ? .max : value
    }

    var number: Double {
        var index = startIndex, result = 0.0, isNumber = false
        let end = endIndex
        let isNegative = index < end && self[index] == UInt8(ascii: "-")
        if isNegative || (index < end && self[index] == UInt8(ascii: "+")) { index += 1 }
        if index < end, svgIsDigit(self[index]) {
            result = Double(digits(&index))
            isNumber = true
        }
        if index < end, self[index] == UInt8(ascii: ".") {
            index += 1
            if index < end, svgIsDigit(self[index]) {
                let start = index, fraction = digits(&index), span = index - start
                result += Double(fraction) / (span <= 18 ? svgPowerOfTen(span) : pow(10, Double(span)))
                isNumber = true
            }
        }
        guard isNumber else { return 0 }
        if index < end, self[index] | 32 == UInt8(ascii: "e") {
            index += 1
            skippingSpaces(&index)
            let isSmall = index < end && self[index] == UInt8(ascii: "-")
            if isSmall || (index < end && self[index] == UInt8(ascii: "+")) { index += 1 }
            if index < end, svgIsDigit(self[index]) {
                let power = Double(digits(&index))
                result *= pow(10, isSmall ? -power : power)
            }
        }
        return isNegative ? -result : result
    }

    func nextNumber(_ index: inout Int) -> SvgText {
        let start = index, end = endIndex
        if index < end, self[index] == UInt8(ascii: "-") || self[index] == UInt8(ascii: "+") { index += 1 }
        while index < end, svgIsDigit(self[index]) { index += 1 }
        if index < end, self[index] == UInt8(ascii: ".") {
            index += 1
            while index < end, svgIsDigit(self[index]) { index += 1 }
        }
        if index < end, self[index] | 32 == UInt8(ascii: "e"), byte(index + 1) != UInt8(ascii: "m"), byte(index + 1) != UInt8(ascii: "x") {
            index += 1
            if index < end, self[index] == UInt8(ascii: "-") || self[index] == UInt8(ascii: "+") { index += 1 }
            while index < end, svgIsDigit(self[index]) { index += 1 }
        }
        return self[start ..< index].prefix(63)
    }

    @inline(never)
    func nextSlowValue(_ index: inout Int) -> Double {
        nextNumber(&index).number
    }

    @inline(__always)
    func nextValue(_ index: inout Int) -> Double {
        let end = endIndex
        var place = index, value: Int64 = 0
        guard place < end else { return nextSlowValue(&index) }
        let first = self[place]
        let isNegative = first == UInt8(ascii: "-")
        if isNegative || first == UInt8(ascii: "+") { place &+= 1 }
        let intStart = place, intLimit = Swift.min(end, place &+ 18)
        while place < intLimit {
            let digit = self[place] &- 48
            guard digit <= 9 else { break }
            value = value &* 10 &+ Int64(digit)
            place &+= 1
        }
        var count = place &- intStart
        var result = Double(value)
        if place < end, self[place] == UInt8(ascii: ".") {
            place &+= 1
            var fraction: Int64 = 0
            let fracStart = place, fracLimit = Swift.min(end, place &+ (18 &- count))
            while place < fracLimit {
                let digit = self[place] &- 48
                guard digit <= 9 else { break }
                fraction = fraction &* 10 &+ Int64(digit)
                place &+= 1
            }
            let fracCount = place &- fracStart
            if fracCount > 0 {
                count &+= fracCount
                result += Double(fraction) / svgPowerOfTen(fracCount)
            }
        }
        guard count > 0, count < 18 else { return nextSlowValue(&index) }
        if place < end, self[place] | 32 == UInt8(ascii: "e") {
            if place &+ 1 >= end || (self[place &+ 1] != UInt8(ascii: "m") && self[place &+ 1] != UInt8(ascii: "x")) {
                return nextSlowValue(&index)
            }
        }
        index = place
        return isNegative ? -result : result
    }

    @inline(__always)
    func startsNumber(at index: Int) -> Bool {
        guard index < endIndex else { return false }
        let byte = self[index]
        return (byte &- 48) <= 9 || byte == UInt8(ascii: "-") || byte == UInt8(ascii: ".") || byte == UInt8(ascii: "+")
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
        let value = Float(nextValue(&index)), inch: Float = 96
        guard index < endIndex else { return value }
        switch (self[index], byte(index + 1)) {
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
        let end = text.endIndex
        while index < end {
            let kind: Int, limit: Int
            switch text[index] {
            case UInt8(ascii: "m") where text.starts("matrix".utf8, at: index): (kind, limit) = (0, 6)
            case UInt8(ascii: "t") where text.starts("translate".utf8, at: index): (kind, limit) = (1, 2)
            case UInt8(ascii: "s") where text.starts("scale".utf8, at: index): (kind, limit) = (2, 2)
            case UInt8(ascii: "r") where text.starts("rotate".utf8, at: index): (kind, limit) = (3, 3)
            case UInt8(ascii: "s") where text.starts("skewX".utf8, at: index): (kind, limit) = (4, 1)
            case UInt8(ascii: "s") where text.starts("skewY".utf8, at: index): (kind, limit) = (5, 1)
            default: index &+= 1; continue
            }
            guard let open = text[index...].firstIndex(of: UInt8(ascii: "(")), let close = text[open...].firstIndex(of: UInt8(ascii: ")")) else { return }
            var v = SIMD8<Float>.zero, count = 0, place = open &+ 1
            while place < close {
                guard text.startsNumber(at: place) else { place &+= 1; continue }
                let value = Float(text.nextValue(&place))
                if count < limit { v[count] = value; count &+= 1 }
            }
            index = close
            let step: SvgMatrix? = switch kind {
            case 0: count == 6 ? SvgMatrix(a: v[0], b: v[1], c: v[2], d: v[3], x: v[4], y: v[5]) : nil
            case 1: count > 0 ? .moved(v[0], count > 1 ? v[1] : 0) : nil
            case 2: count > 0 ? SvgMatrix(a: v[0], b: 0, c: 0, d: count > 1 ? v[1] : v[0], x: 0, y: 0) : nil
            case 3:
                count == 0 ? nil : count == 1 ? SvgMatrix.identity.followed(by: .rotation(v[0]))
                    : SvgMatrix.identity.followed(by: .moved(-v[1], -(count > 2 ? v[2] : 0))).followed(by: .rotation(v[0])).followed(by: .moved(v[1], count > 2 ? v[2] : 0))
            case 4: count > 0 ? SvgMatrix(a: 1, b: 0, c: tan(v[0] / 180 * svgPi), d: 1, x: 0, y: 0) : nil
            default: count > 0 ? SvgMatrix(a: 1, b: tan(v[0] / 180 * svgPi), c: 0, d: 1, x: 0, y: 0) : nil
            }
            if let step { self = step.followed(by: self) }
        }
    }
}

let svgPi: Float = 3.14159265358979323846264338327
