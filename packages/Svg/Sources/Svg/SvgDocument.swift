import Foundation
import TelegramRust

struct SvgPath: Equatable {
    private(set) var points: [Float]
    let isClosed: Bool
    var joints: [Int32] = []

    func mapped(_ move: (Float, Float) -> (Float, Float)) -> SvgPath {
        var result = self
        for index in stride(from: 0, to: points.count, by: 2) { (result.points[index], result.points[index + 1]) = move(points[index], points[index + 1]) }
        return result
    }
}

struct SvgBounds {
    private(set) var left: Float = 0, top: Float = 0, right: Float = 0, bottom: Float = 0

    init(paths: [SvgPath]) {
        guard let first = paths.first.map({ Self(points: $0.points) }) else { return }
        self = paths.dropFirst().reduce(first) { $0.union(Self(points: $1.points)) }
    }

    private init(points: [Float]) {
        self = Self(curve: points[0 ..< 8])
        for start in stride(from: 6, to: points.count - 2, by: 6) { self = union(Self(curve: points[start ..< start + 8])) }
    }

    private init(curve: ArraySlice<Float>) {
        func axis(_ offset: Int) -> (Float, Float) {
            let start = curve.startIndex + offset, points = [curve[start], curve[start + 2], curve[start + 4], curve[start + 6]]
            return Self.reach(points)
        }
        func inside(_ value: Float, _ a: Float, _ b: Float) -> Bool { value >= (a < b ? a : b) && value <= (a > b ? a : b) }
        let s = curve.startIndex
        if [2, 4].allSatisfy({ inside(curve[s + $0], curve[s], curve[s + 6]) && inside(curve[s + $0 + 1], curve[s + 1], curve[s + 7]) }) {
            (left, right) = (curve[s] < curve[s + 6] ? curve[s] : curve[s + 6], curve[s] > curve[s + 6] ? curve[s] : curve[s + 6])
            (top, bottom) = (curve[s + 1] < curve[s + 7] ? curve[s + 1] : curve[s + 7], curve[s + 1] > curve[s + 7] ? curve[s + 1] : curve[s + 7])
            return
        }
        ((left, right), (top, bottom)) = (axis(0), axis(1))
    }

    private static func reach(_ points: [Float]) -> (Float, Float) {
        let p = points.map(Double.init), tiny = 1e-12
        var low = points[0] < points[3] ? points[0] : points[3], high = points[0] > points[3] ? points[0] : points[3]
        let a = -3 * p[0] + 9 * p[1] - 9 * p[2] + 3 * p[3], b = 6 * p[0] - 12 * p[1] + 6 * p[2], c = 3 * p[1] - 3 * p[0]
        var roots: [Double] = []
        if abs(a) < tiny {
            if abs(b) > tiny { roots = [-c / b] }
        } else {
            let square = b * b - 4 * c * a
            if square > tiny { roots = [(-b + square.squareRoot()) / (2 * a), (-b - square.squareRoot()) / (2 * a)] }
        }
        for t in roots where t > tiny && t < 1 - tiny {
            let u = 1 - t, value = Float(u * u * u * p[0] + 3 * u * u * t * p[1] + 3 * u * t * t * p[2] + t * t * t * p[3])
            low = low < value ? low : value
            high = high > value ? high : value
        }
        return (low, high)
    }

    func union(_ other: SvgBounds) -> SvgBounds {
        var result = self
        result.left = left < other.left ? left : other.left
        result.top = top < other.top ? top : other.top
        result.right = right > other.right ? right : other.right
        result.bottom = bottom > other.bottom ? bottom : other.bottom
        return result
    }
}

struct SvgShape: Equatable {
    var paths: [SvgPath]
    let opacity: Float
    let hasFill: Bool
    let hasStroke: Bool
    let isEvenOdd: Bool
    var strokeWidth: Float
    let miterLimit: Float
    let cap: UInt8
    let join: UInt8
}

struct SvgMemory {
    private(set) var isExceeded = false
    private var left: Int?

    init(limit: Int?) { left = limit }

    mutating func take(_ bytes: Int) -> Bool {
        guard let left else { return true }
        guard bytes <= left else {
            isExceeded = true
            return false
        }
        self.left = left - bytes
        return true
    }
}

struct SvgDocument {
    private typealias Attribute = (name: String, value: SvgText)

    private static let readerBytes = 40_056, pathBytes = 40, kappa: Float = 0.5522847493

    private(set) var width: Float = 0, height: Float = 0
    private(set) var memory: SvgMemory

    private var fontSize: Float = 0
    private var points: [Float] = [], capacity = 0, joints: [Int32] = []
    private var paths: [SvgPath] = []
    private var view = (width: Float(0), height: Float(0))

    init(_ text: [UInt8], limit: Int? = nil) {
        memory = SvgMemory(limit: limit)
        var output = [UInt8](repeating: 0, count: 12)
        let cap = UInt64(max(0, limit ?? 0))
        if telegram_svg_document_size(cap, text, text.count, &output, output.count) == TELEGRAM_RUST_DONE {
            width = SvgBytes.f32(output, 0)
            height = SvgBytes.f32(output, 4)
            if SvgBytes.u32(output, 8) != 0 { _ = memory.take(Int.max) }
        }
    }

    private init(limit: Int, view: SIMD2<Float>, fontSize: Float) {
        memory = SvgMemory(limit: limit)
        self.view = (view.x, view.y)
        self.fontSize = fontSize
        _ = memory.take(Self.readerBytes)
    }

    static func paths(of name: String, _ attributes: [(name: String, value: SvgText)], view: SIMD2<Float>, fontSize: Float, limit: Int) -> [SvgPath]? {
        var document = SvgDocument(limit: limit, view: view, fontSize: fontSize)
        guard !document.memory.isExceeded else { return nil }
        switch name {
        case "path": document.path(attributes)
        case "rect": document.rect(attributes)
        case "circle", "ellipse": document.ellipse(attributes, circle: name == "circle")
        case "line": document.line(attributes)
        case "polyline", "polygon": document.polygon(attributes, isClosed: name == "polygon")
        default: return []
        }
        return document.memory.isExceeded ? nil : document.paths.reversed()
    }

    private func pixels(_ text: SvgText, of length: Float = 0) -> Float {
        text.pixels(fontSize: fontSize, from: 0, of: length)
    }

    private var diagonal: Float { (view.width * view.width + view.height * view.height).squareRoot() / Float(2).squareRoot() }

    private mutating func addPath(isClosed: Bool) {
        guard points.count >= 8, (points.count / 2 - 1) % 3 == 0, memory.take(Self.pathBytes), memory.take(points.count * 4) else { return }
        paths.append(SvgPath(points: points, isClosed: isClosed, joints: joints))
    }

    private mutating func add(_ x: Float, _ y: Float) {
        if points.count == capacity * 2 {
            guard memory.take(max(8, capacity * 2) * 8) else { return }
            capacity = max(8, capacity * 2)
        }
        points.append(x)
        points.append(y)
    }

    private mutating func move(_ x: Float, _ y: Float) {
        guard !points.isEmpty else { return add(x, y) }
        (points[points.count - 2], points[points.count - 1]) = (x, y)
    }

    private mutating func line(to x: Float, _ y: Float) {
        guard !points.isEmpty else { return }
        let fromX = points[points.count - 2], fromY = points[points.count - 1], dx = x - fromX, dy = y - fromY
        add(fromX + dx / 3, fromY + dy / 3)
        add(x - dx / 3, y - dy / 3)
        add(x, y)
    }

    private mutating func curve(_ x1: Float, _ y1: Float, _ x2: Float, _ y2: Float, _ x: Float, _ y: Float) {
        add(x1, y1)
        add(x2, y2)
        add(x, y)
    }

    private mutating func reset() {
        points.removeAll(keepingCapacity: true)
        joints.removeAll(keepingCapacity: true)
    }

    private mutating func path(_ attributes: [Attribute]) {
        guard let data = attributes.last(where: { $0.name == "d" })?.value else { return }
        var pen = SvgPen(isStrict: true), isClosed = false
        reset()
        var index = data.startIndex
        while index < data.endIndex, !memory.isExceeded {
            data.skippingSpaces(&index, and: UInt8(ascii: ","))
            if pen.expectsFlag, svgIsDigit(data.byte(index)) {
                draw(pen.take(data[index] == UInt8(ascii: "0") ? 0 : 1))
                index += 1
                continue
            }
            if data.startsNumber(at: index) {
                draw(pen.take(Float(data.nextValue(&index))))
                continue
            }
            let item = data.nextPathItem(&index)
            guard let first = item.first else { break }
            if first | 32 == UInt8(ascii: "e") {
                draw(pen.take(Float(item.number)))
                continue
            }
            let isEnd = first | 32 == UInt8(ascii: "z")
            pen.start(first)
            guard isEnd || first | 32 == UInt8(ascii: "m") else { continue }
            if isEnd { isClosed = true }
            if points.count >= 2 {
                if isEnd { pen.jump(to: (points[0], points[1])) }
                addPath(isClosed: isClosed)
            }
            reset()
            if isEnd { move(pen.x, pen.y) }
            isClosed = false
        }
        if !points.isEmpty { addPath(isClosed: isClosed) }
    }

    private mutating func draw(_ step: SvgPen.Step) {
        switch step {
        case .none: return
        case let .move(x, y): move(x, y)
        case let .line(x, y): line(to: x, y)
        case let .curves(values): for i in stride(from: 0, to: values.count, by: 6) { curve(values[i], values[i + 1], values[i + 2], values[i + 3], values[i + 4], values[i + 5]) }
        }
        if points.count > 2 { joints.append(Int32(points.count / 2 - 1)) }
    }

    private mutating func rect(_ attributes: [Attribute]) {
        var x: Float = 0, y: Float = 0, w: Float = 0, h: Float = 0, rx: Float = -1, ry: Float = -1
        for attribute in attributes {
            switch attribute.name {
            case "x": x = pixels(attribute.value, of: view.width)
            case "y": y = pixels(attribute.value, of: view.height)
            case "width": w = pixels(attribute.value, of: view.width)
            case "height": h = pixels(attribute.value, of: view.height)
            case "rx": rx = pixels(attribute.value, of: view.width)
            case "ry": ry = pixels(attribute.value, of: view.height)
            default: break
            }
        }
        if rx < 0, ry > 0 { rx = ry }
        if ry < 0, rx > 0 { ry = rx }
        if rx < 0 { rx = 0 }
        if ry < 0 { ry = 0 }
        if rx > w / 2 { rx = w / 2 }
        if ry > h / 2 { ry = h / 2 }
        guard w > 0, h > 0 else { return }
        reset()
        if rx < 0.00001 || ry < 0.0001 {
            move(x, y)
            line(to: x + w, y)
            line(to: x + w, y + h)
            line(to: x, y + h)
        } else {
            let k = 1 - Self.kappa
            move(x + rx, y)
            line(to: x + w - rx, y)
            curve(x + w - rx * k, y, x + w, y + ry * k, x + w, y + ry)
            line(to: x + w, y + h - ry)
            curve(x + w, y + h - ry * k, x + w - rx * k, y + h, x + w - rx, y + h)
            line(to: x + rx, y + h)
            curve(x + rx * k, y + h, x, y + h - ry * k, x, y + h - ry)
            line(to: x, y + ry)
            curve(x, y + ry * k, x + rx * k, y, x + rx, y)
        }
        addPath(isClosed: true)
    }

    private mutating func ellipse(_ attributes: [Attribute], circle: Bool) {
        var x: Float = 0, y: Float = 0, rx: Float = -1, ry: Float = -1
        for attribute in attributes {
            switch attribute.name {
            case "cx": x = pixels(attribute.value, of: view.width)
            case "cy": y = pixels(attribute.value, of: view.height)
            case "r" where circle:
                rx = pixels(attribute.value, of: diagonal)
                ry = rx
            case "rx" where !circle: rx = pixels(attribute.value, of: view.width)
            case "ry" where !circle: ry = pixels(attribute.value, of: view.height)
            default: break
            }
        }
        if !circle, rx < 0 { rx = ry }
        if !circle, ry < 0 { ry = rx }
        guard rx > 0, ry > 0 else { return }
        let k = Self.kappa
        reset()
        move(x + rx, y)
        curve(x + rx, y + ry * k, x + rx * k, y + ry, x, y + ry)
        curve(x - rx * k, y + ry, x - rx, y + ry * k, x - rx, y)
        curve(x - rx, y - ry * k, x - rx * k, y - ry, x, y - ry)
        curve(x + rx * k, y - ry, x + rx, y - ry * k, x + rx, y)
        addPath(isClosed: true)
    }

    private mutating func line(_ attributes: [Attribute]) {
        var x1: Float = 0, y1: Float = 0, x2: Float = 0, y2: Float = 0
        for attribute in attributes {
            switch attribute.name {
            case "x1": x1 = pixels(attribute.value, of: view.width)
            case "y1": y1 = pixels(attribute.value, of: view.height)
            case "x2": x2 = pixels(attribute.value, of: view.width)
            case "y2": y2 = pixels(attribute.value, of: view.height)
            default: break
            }
        }
        reset()
        move(x1, y1)
        line(to: x2, y2)
        addPath(isClosed: false)
    }

    private mutating func polygon(_ attributes: [Attribute], isClosed: Bool) {
        var isEmpty = true
        reset()
        for attribute in attributes where attribute.name == "points" {
            var index = attribute.value.startIndex, x: Float?
            while index < attribute.value.endIndex, !memory.isExceeded {
                let value = Float(attribute.value.nextPathItem(&index).number)
                guard let first = x else {
                    x = value
                    continue
                }
                if isEmpty { move(first, value) } else { line(to: first, value) }
                (isEmpty, x) = (false, nil)
            }
        }
        addPath(isClosed: isClosed)
    }
}
