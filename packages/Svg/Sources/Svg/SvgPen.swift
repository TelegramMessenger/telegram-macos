import Foundation

struct SvgPen {
    enum Step {
        case none, move(Float, Float), line(Float, Float), curve(Float, Float, Float, Float, Float, Float), arc
    }

    private(set) var x: Float = 0, y: Float = 0
    private(set) var arcCurves: [Float] = []
    var expectsFlag: Bool { isStrict && command | 32 == UInt8(ascii: "a") && (valueCount == 3 || valueCount == 4) }
    private var controlX: Float = 0, controlY: Float = 0
    private var command: UInt8 = 0, needed = 0
    private var low = SIMD8<Float>.zero, v8: Float = 0, v9: Float = 0, valueCount = 0
    private let isStrict: Bool

    init(isStrict: Bool) { self.isStrict = isStrict }

    @inline(__always)
    private func value(at index: Int) -> Float { index < 8 ? low[index] : index == 8 ? v8 : v9 }

    @inline(__always)
    mutating func start(_ command: UInt8) {
        if isStrict, Self.family(command) != Self.family(self.command) { (controlX, controlY) = (x, y) }
        (self.command, needed) = (command, Self.count(command))
        if command | 32 == UInt8(ascii: "m") || command | 32 == UInt8(ascii: "z") { valueCount = 0 }
    }

    @inline(__always)
    mutating func jump(to point: (Float, Float)) {
        (x, y) = point
        (controlX, controlY) = point
    }

    @inline(__always)
    mutating func push(_ value: Float) -> Bool {
        if valueCount < 10 {
            if valueCount < 8 { low[valueCount] = value } else if valueCount == 8 { v8 = value } else { v9 = value }
            valueCount &+= 1
        }
        return valueCount >= needed
    }

    @inline(__always)
    mutating func emit() -> Step {
        let count = valueCount
        valueCount = 0
        let isRelative = command & 32 != 0
        @inline(__always) func point(_ index: Int) -> (Float, Float) { isRelative ? (x + self.value(at: index), y + self.value(at: index + 1)) : (self.value(at: index), self.value(at: index + 1)) }
        switch command | 32 {
        case UInt8(ascii: "m"):
            jump(to: point(0))
            command = isRelative ? UInt8(ascii: "l") : UInt8(ascii: "L")
            return .move(x, y)
        case UInt8(ascii: "l"):
            jump(to: point(0))
        case UInt8(ascii: "h"):
            jump(to: (isRelative ? x + low[0] : low[0], y))
        case UInt8(ascii: "v"):
            jump(to: (x, isRelative ? y + low[0] : low[0]))
        case UInt8(ascii: "c"):
            return curve(point(0), point(2), to: point(4))
        case UInt8(ascii: "s"):
            return curve((2 * x - controlX, 2 * y - controlY), point(0), to: point(2))
        case UInt8(ascii: "q"):
            return quadratic(point(0), to: point(2))
        case UInt8(ascii: "t"):
            return quadratic((2 * x - controlX, 2 * y - controlY), to: point(0))
        case UInt8(ascii: "a"):
            return arc(to: point(5))
        default:
            if count >= 2 { jump(to: (self.value(at: count - 2), self.value(at: count - 1))) }
            return .none
        }
        return .line(x, y)
    }

    private static func family(_ command: UInt8) -> Int {
        switch command | 32 {
        case UInt8(ascii: "c"), UInt8(ascii: "s"): return 1
        case UInt8(ascii: "q"), UInt8(ascii: "t"): return 2
        default: return 0
        }
    }

    private static func count(_ command: UInt8) -> Int {
        switch command | 32 {
        case UInt8(ascii: "h"), UInt8(ascii: "v"): return 1
        case UInt8(ascii: "m"), UInt8(ascii: "l"), UInt8(ascii: "t"): return 2
        case UInt8(ascii: "q"), UInt8(ascii: "s"): return 4
        case UInt8(ascii: "c"): return 6
        case UInt8(ascii: "a"): return 7
        default: return 0
        }
    }

    @inline(__always)
    private mutating func curve(_ a: (Float, Float), _ b: (Float, Float), to end: (Float, Float)) -> Step {
        (controlX, controlY) = b
        (x, y) = end
        return .curve(a.0, a.1, b.0, b.1, x, y)
    }

    @inline(__always)
    private mutating func quadratic(_ control: (Float, Float), to end: (Float, Float)) -> Step {
        let part: Float = 2 / 3
        let first = (x + part * (control.0 - x), y + part * (control.1 - y))
        let second = (end.0 + part * (control.0 - end.0), end.1 + part * (control.1 - end.1))
        (controlX, controlY) = control
        (x, y) = end
        return .curve(first.0, first.1, second.0, second.1, x, y)
    }

    @inline(never)
    private mutating func arc(to end: (Float, Float)) -> Step {
        let start = (x, y)
        var rx = abs(low[0]), ry = abs(low[1])
        let turn = low[2] / 180 * svgPi, isLarge = abs(Double(low[3])) > 1e-6, isClockwise = abs(Double(low[4])) > 1e-6
        jump(to: end)
        let dx = start.0 - end.0, dy = start.1 - end.1
        if (dx * dx + dy * dy).squareRoot() < 1e-6 || rx < 1e-6 || ry < 1e-6 { return .line(x, y) }
        let sine = sin(turn), cosine = cos(turn)
        let px = cosine * dx / 2 + sine * dy / 2, py = -sine * dx / 2 + cosine * dy / 2
        let reach = (px * px) / (rx * rx) + (py * py) / (ry * ry)
        if reach > 1 {
            rx *= reach.squareRoot()
            ry *= reach.squareRoot()
        }
        var top = (rx * rx) * (ry * ry) - (rx * rx) * (py * py) - (ry * ry) * (px * px)
        let below = (rx * rx) * (py * py) + (ry * ry) * (px * px)
        if top < 0 { top = 0 }
        var side: Float = below > 0 ? (top / below).squareRoot() : 0
        if isLarge == isClockwise { side = -side }
        let cx = side * rx * py / ry, cy = side * -ry * px / rx
        let middle = SvgMatrix(a: cosine, b: sine, c: -sine, d: cosine,
                               x: (start.0 + end.0) / 2 + cosine * cx - sine * cy, y: (start.1 + end.1) / 2 + sine * cx + cosine * cy)
        let ux = (px - cx) / rx, uy = (py - cy) / ry
        let from = Self.angle(1, 0, ux, uy)
        var sweep = Self.angle(ux, uy, (-px - cx) / rx, (-py - cy) / ry)
        if !isClockwise, sweep > 0 { sweep -= 2 * svgPi } else if isClockwise, sweep < 0 { sweep += 2 * svgPi }
        guard sweep.isFinite else { return .none }
        let parts = Int(abs(sweep) / (svgPi * 0.5) + 1), half = (sweep / Float(parts)) / 2
        let length = abs(4 / 3 * (1 - cos(half)) / sin(half)), handle = sweep < 0 ? -length : length
        arcCurves.removeAll(keepingCapacity: true)
        arcCurves.reserveCapacity(parts * 6)
        var last = (x: Float(0), y: Float(0)), lead = (x: Float(0), y: Float(0))
        for part in 0 ... parts {
            let angle = from + sweep * (Float(part) / Float(parts)), dx = cos(angle), dy = sin(angle)
            let (x, y) = middle.point(dx * rx, dy * ry), (tx, ty) = middle.vector(-dy * rx * handle, dx * ry * handle)
            if part > 0 {
                arcCurves.append(last.x + lead.x)
                arcCurves.append(last.y + lead.y)
                arcCurves.append(x - tx)
                arcCurves.append(y - ty)
                arcCurves.append(x)
                arcCurves.append(y)
            }
            (last, lead) = ((x, y), (tx, ty))
        }
        return .arc
    }

    private static func angle(_ ux: Float, _ uy: Float, _ vx: Float, _ vy: Float) -> Float {
        var ratio = (ux * vx + uy * vy) / ((ux * ux + uy * uy).squareRoot() * (vx * vx + vy * vy).squareRoot())
        if ratio < -1 { ratio = -1 }
        if ratio > 1 { ratio = 1 }
        return (ux * vy < uy * vx ? -1 : 1) * acos(ratio)
    }
}
