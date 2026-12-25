struct VP8Block {
    typealias Row = SIMD4<Int32>

    var first: Row
    var second: Row
    var third: Row
    var fourth: Row

    @inline(__always) init(_ first: Row, _ second: Row, _ third: Row, _ fourth: Row) {
        (self.first, self.second, self.third, self.fourth) = (first, second, third, fourth)
    }

    @inline(__always) init(repeating value: Int32) {
        let row = Row(repeating: value)
        self.init(row, row, row, row)
    }

    init(_ value: (_ x: Int, _ y: Int) -> Int32) {
        func row(_ y: Int) -> Row { Row(value(0, y), value(1, y), value(2, y), value(3, y)) }
        self.init(row(0), row(1), row(2), row(3))
    }

    @inline(__always) var transposed: VP8Block {
        VP8Block(Row(first.x, second.x, third.x, fourth.x), Row(first.y, second.y, third.y, fourth.y),
                 Row(first.z, second.z, third.z, fourth.z), Row(first.w, second.w, third.w, fourth.w))
    }

    @inline(__always) func map(_ transform: (Row) -> Row) -> VP8Block {
        VP8Block(transform(first), transform(second), transform(third), transform(fourth))
    }

    @inline(__always) func zip(_ other: VP8Block, _ transform: (Row, Row) -> Row) -> VP8Block {
        VP8Block(transform(first, other.first), transform(second, other.second), transform(third, other.third), transform(fourth, other.fourth))
    }

    @inline(__always) var sum: Int {
        let total = first &+ second &+ third &+ fourth
        return Int(total.x &+ total.y &+ total.z &+ total.w)
    }

    @inline(__always) static func clamped(_ row: Row) -> Row {
        let positive = row & ~(row &>> 31), rest = 255 &- positive
        return positive &+ (rest & (rest &>> 31))
    }

    @inline(__always) func squaredDistance(to other: VP8Block) -> Int {
        zip(other) { ($0 &- $1) &* ($0 &- $1) }.sum
    }

    @inline(__always) func residual(from prediction: VP8Block) -> VP8Block {
        let columns = zip(prediction) { $0 &- $1 }.transposed
        let outer = columns.first &+ columns.fourth, inner = columns.second &+ columns.third
        let innerSlope = columns.second &- columns.third, outerSlope = columns.first &- columns.fourth
        let tilt: Row = innerSlope &* 2217 &+ outerSlope &* 5352, turn: Row = outerSlope &* 2217 &- innerSlope &* 5352
        let rows = VP8Block((outer &+ inner) &<< 3, (tilt &+ 1812) &>> 9, (outer &- inner) &<< 3, (turn &+ 937) &>> 9).transposed
        let sides = rows.first &+ rows.fourth, middle = rows.second &+ rows.third
        let middleSlope = rows.second &- rows.third, sideSlope = rows.first &- rows.fourth
        let isSloped = ((sideSlope | (0 &- sideSlope)) &>> 31) & 1
        let second: Row = (middleSlope &* 2217 &+ sideSlope &* 5352 &+ 12000) &>> 16, fourth: Row = (sideSlope &* 2217 &- middleSlope &* 5352 &+ 51000) &>> 16
        return VP8Block((sides &+ middle &+ 7) &>> 4, second &+ isSloped, (sides &- middle &+ 7) &>> 4, fourth)
    }

    @inline(__always) func reconstructed(over prediction: VP8Block) -> VP8Block {
        @inline(__always) func wide(_ row: Row) -> Row { ((row &* 20091) &>> 16) &+ row }
        @inline(__always) func narrow(_ row: Row) -> Row { (row &* 35468) &>> 16 }
        @inline(__always) func pass(_ block: VP8Block, rounding: Int32) -> VP8Block {
            let base = block.first &+ rounding, even = base &+ block.third, odd = base &- block.third
            let low = narrow(block.second) &- wide(block.fourth), high = wide(block.second) &+ narrow(block.fourth)
            return VP8Block(even &+ high, odd &+ low, odd &- low, even &- high).transposed
        }
        return pass(pass(self, rounding: 0), rounding: 4).zip(prediction) { Self.clamped($1 &+ ($0 &>> 3)) }
    }

    @inline(__always) var hadamard: VP8Block {
        @inline(__always) func pass(_ block: VP8Block) -> VP8Block {
            let even = block.first &+ block.third, odd = block.second &+ block.fourth
            let oddSlope = block.second &- block.fourth, evenSlope = block.first &- block.third
            return VP8Block(even &+ odd, evenSlope &+ oddSlope, evenSlope &- oddSlope, even &- odd)
        }
        return pass(pass(transposed).transposed)
    }

    @inline(__always) var isZero: Bool {
        let any = first | second | third | fourth
        return any.x | any.y | any.z | any.w == 0
    }

    @inline(__always) var averages: VP8Block { hadamard.map { $0 &>> 1 } }

    @inline(__always) var fromAverages: VP8Block {
        let outer = first &+ fourth, inner = second &+ third, innerSlope = second &- third, outerSlope = first &- fourth
        let columns = VP8Block(outer &+ inner, outerSlope &+ innerSlope, outer &- inner, outerSlope &- innerSlope).transposed
        let base = columns.first &+ 3, even = base &+ columns.fourth, odd = base &- columns.fourth
        let middle = columns.second &+ columns.third, slope = columns.second &- columns.third
        return VP8Block((even &+ middle) &>> 3, (odd &+ slope) &>> 3, (even &- middle) &>> 3, (odd &- slope) &>> 3).transposed
    }

    @inline(__always) var texture: Int {
        let weights = VP8Block(Row(38, 32, 20, 9), Row(32, 28, 17, 7), Row(20, 17, 10, 4), Row(9, 7, 4, 2))
        return hadamard.zip(weights) { Self.magnitude($0) &* $1 }.sum
    }

    @inline(__always) static func magnitude(_ row: Row) -> Row {
        let sign = row &>> 31
        return (row ^ sign) &- sign
    }
}

struct VP8Levels {
    let values: SIMD16<Int16>
    private let used: UInt32

    static let zero = VP8Levels(VP8Block(repeating: 0))

    @inline(__always) init(_ block: VP8Block) {
        @inline(__always) func short(_ value: Int32) -> Int16 { Int16(truncatingIfNeeded: value) }
        @inline(__always) func places(_ row: VP8Block.Row, _ bits: VP8Block.Row) -> VP8Block.Row { ((row | (0 &- row)) &>> 31) & bits }
        let (a, b, c, d) = (block.first, block.second, block.third, block.fourth)
        values = SIMD16(short(a.x), short(a.y), short(b.x), short(c.x), short(b.y), short(a.z), short(a.w), short(b.z),
                        short(c.y), short(d.x), short(d.y), short(c.z), short(b.w), short(c.w), short(d.z), short(d.w))
        let bits = places(a, VP8Block.Row(1 << 0, 1 << 1, 1 << 5, 1 << 6)) | places(b, VP8Block.Row(1 << 2, 1 << 4, 1 << 7, 1 << 12))
            | places(c, VP8Block.Row(1 << 3, 1 << 8, 1 << 11, 1 << 13)) | places(d, VP8Block.Row(1 << 9, 1 << 10, 1 << 14, 1 << 15))
        used = UInt32(truncatingIfNeeded: bits.x | bits.y | bits.z | bits.w)
    }

    @inline(__always) var last: Int { 31 - used.leadingZeroBitCount }

    @inline(__always) var hasValues: Bool { used != 0 }

    @inline(__always) var detailCount: Int { (used & ~1).nonzeroBitCount }
}

struct VP8Quantizer {
    enum Kind { case luma, lumaAverages, chroma }

    let steps: VP8Block
    let firstStep: Int32
    let average: Int
    private let inverse: VP8Block
    private let bias: VP8Block
    private let threshold: VP8Block
    private let sharpening: VP8Block

    init(_ kind: Kind, first: Int, others: Int) {
        let biases: (Int32, Int32)
        switch kind {
        case .luma: biases = (96, 110)
        case .lumaAverages: biases = (96, 108)
        case .chroma: biases = (110, 115)
        }
        let steps = (Int32(first), Int32(others))
        func block(_ value: (Int32, Int32) -> Int32) -> VP8Block {
            let first = value(steps.0, biases.0), others = value(steps.1, biases.1)
            return VP8Block { x, y in x + y == 0 ? first : others }
        }
        firstStep = steps.0
        average = (first + 15 * others + 8) >> 4
        self.steps = block { step, _ in step }
        inverse = block { step, _ in (1 << 17) / step }
        bias = block { _, bias in bias << 9 }
        threshold = block { step, bias in ((1 << 17) - 1 - bias << 9) / ((1 << 17) / step) }
        let sharpness = VP8Block { x, y in Int32(min(3, x + y)) * 30 }
        sharpening = kind == .luma ? sharpness.zip(self.steps) { ($0 &* $1) &>> 11 } : VP8Block(repeating: 0)
    }

    @inline(__always) func quantize(_ block: VP8Block) -> (levels: VP8Block, restored: VP8Block) {
        @inline(__always) func row(_ row: VP8Block.Row, _ steps: VP8Block.Row, _ inverse: VP8Block.Row, _ bias: VP8Block.Row,
                                   _ threshold: VP8Block.Row, _ sharpening: VP8Block.Row) -> VP8Block.Row {
            let sign = row &>> 31, magnitude = ((row ^ sign) &- sign) &+ sharpening
            let scaled: VP8Block.Row = (magnitude &* inverse &+ bias) &>> 17, isKept: VP8Block.Row = (threshold &- magnitude) &>> 31
            return ((scaled & isKept) ^ sign) &- sign
        }
        let levels = VP8Block(row(block.first, steps.first, inverse.first, bias.first, threshold.first, sharpening.first),
                              row(block.second, steps.second, inverse.second, bias.second, threshold.second, sharpening.second),
                              row(block.third, steps.third, inverse.third, bias.third, threshold.third, sharpening.third),
                              row(block.fourth, steps.fourth, inverse.fourth, bias.fourth, threshold.fourth, sharpening.fourth))
        return (levels, levels.zip(steps) { $0 &* $1 })
    }

    @inline(__always) func diffuse(_ value: inout Int32) -> Int32 {
        let magnitude = abs(value), isNegative = value < 0
        var error = magnitude
        if magnitude > threshold.first.x {
            let restored = ((magnitude &* inverse.first.x &+ bias.first.x) >> 17) &* firstStep
            error -= restored
            value = isNegative ? -restored : restored
        } else {
            value = 0
        }
        return (isNegative ? -error : error) >> 1
    }
}
