import Foundation

struct SvgPen {
    enum Step {
        case none, move(Float, Float), line(Float, Float), curves([Float])
    }

    private(set) var x: Float = 0, y: Float = 0
    var expectsFlag: Bool { isStrict && command | 32 == UInt8(ascii: "a") && (values.count == 3 || values.count == 4) }
    private var controlX: Float = 0, controlY: Float = 0
    private var command: UInt8 = 0, needed = 0
    private var values: [Float] = []
    private let isStrict: Bool

    init(isStrict: Bool) { self.isStrict = isStrict }

    mutating func start(_ command: UInt8) {
        if isStrict, Self.family(command) != Self.family(self.command) { (controlX, controlY) = (x, y) }
        (self.command, needed) = (command, Self.count(command))
        if command | 32 == UInt8(ascii: "m") || command | 32 == UInt8(ascii: "z") { values = [] }
    }

    mutating func jump(to point: (Float, Float)) {
        (x, y) = point
        (controlX, controlY) = point
    }

    mutating func take(_ value: Float) -> Step {
        if values.count < 10 { values.append(value) }
        guard values.count >= needed else { return .none }
        defer { values.removeAll(keepingCapacity: true) }
        let isRelative = command & 32 != 0
        func point(_ index: Int) -> (Float, Float) { isRelative ? (x + values[index], y + values[index + 1]) : (values[index], values[index + 1]) }
        switch command | 32 {
        case UInt8(ascii: "m"):
            jump(to: point(0))
            command = isRelative ? UInt8(ascii: "l") : UInt8(ascii: "L")
            return .move(x, y)
        case UInt8(ascii: "l"):
            jump(to: point(0))
        case UInt8(ascii: "h"):
            jump(to: (isRelative ? x + values[0] : values[0], y))
        case UInt8(ascii: "v"):
            jump(to: (x, isRelative ? y + values[0] : values[0]))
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
            if values.count >= 2 { jump(to: (values[values.count - 2], values[values.count - 1])) }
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

    private mutating func curve(_ a: (Float, Float), _ b: (Float, Float), to end: (Float, Float)) -> Step {
        (controlX, controlY) = b
        (x, y) = end
        return .curves([a.0, a.1, b.0, b.1, x, y])
    }

    private mutating func quadratic(_ control: (Float, Float), to end: (Float, Float)) -> Step {
        let part: Float = 2 / 3
        let first = (x + part * (control.0 - x), y + part * (control.1 - y))
        let second = (end.0 + part * (control.0 - end.0), end.1 + part * (control.1 - end.1))
        (controlX, controlY) = control
        (x, y) = end
        return .curves([first.0, first.1, second.0, second.1, x, y])
    }

    private mutating func arc(to end: (Float, Float)) -> Step {
        let start = (x, y)
        var rx = abs(values[0]), ry = abs(values[1])
        let turn = values[2] / 180 * svgPi, isLarge = abs(Double(values[3])) > 1e-6, isClockwise = abs(Double(values[4])) > 1e-6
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
        var curves: [Float] = [], last = (x: Float(0), y: Float(0)), lead = (x: Float(0), y: Float(0))
        for part in 0 ... parts {
            let angle = from + sweep * (Float(part) / Float(parts)), dx = cos(angle), dy = sin(angle)
            let (x, y) = middle.point(dx * rx, dy * ry), (tx, ty) = middle.vector(-dy * rx * handle, dx * ry * handle)
            if part > 0 { curves += [last.x + lead.x, last.y + lead.y, x - tx, y - ty, x, y] }
            (last, lead) = ((x, y), (tx, ty))
        }
        return .curves(curves)
    }

    private static func angle(_ ux: Float, _ uy: Float, _ vx: Float, _ vy: Float) -> Float {
        var ratio = (ux * vx + uy * vy) / ((ux * ux + uy * uy).squareRoot() * (vx * vx + vy * vy).squareRoot())
        if ratio < -1 { ratio = -1 }
        if ratio > 1 { ratio = 1 }
        return (ux * vy < uy * vx ? -1 : 1) * acos(ratio)
    }
}
