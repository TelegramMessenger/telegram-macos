import Foundation

struct SvgPath: Equatable {
    private(set) var points: [Float]
    let isClosed: Bool
    var joints: [Int32] = []

    mutating func move(by offset: (x: Float, y: Float), scale: (x: Float, y: Float)) {
        for index in stride(from: 0, to: points.count, by: 2) {
            points[index] = (points[index] + offset.x) * scale.x
            points[index + 1] = (points[index + 1] + offset.y) * scale.y
        }
    }

    func mapped(_ move: (Float, Float) -> (Float, Float)) -> SvgPath {
        var result = self
        for index in stride(from: 0, to: points.count, by: 2) { (result.points[index], result.points[index + 1]) = move(points[index], points[index + 1]) }
        return result
    }
}

struct SvgBounds {
    private(set) var left: Float = 0, top: Float = 0, right: Float = 0, bottom: Float = 0

    init(_ shapes: [SvgShape]) {
        guard let first = shapes.first.map({ Self(paths: $0.paths) }) else { return }
        self = shapes.dropFirst().reduce(first) { $0.union(Self(paths: $1.paths)) }
    }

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
    private enum Size {
        static let reader = 40_056, path = 40, shape = 184, gradient = 224, stop = 8, paint = 40
    }

    private enum Paint: Equatable {
        case none, color, gradient(SvgText)
    }

    private enum Unit {
        case user, points, picas, millimeters, centimeters, inches, percent, em, ex
    }

    private struct Style {
        var matrix = SvgMatrix.identity
        var fill = Paint.color, stroke = Paint.none
        var opacity: Float = 1, strokeWidth: Float = 1, miterLimit: Float = 4, fontSize: Float = 0
        var cap: UInt8 = 0, join: UInt8 = 0
        var isEvenOdd = false, isVisible = true
    }

    private struct Gradient {
        var id = SvgText(), reference: SvgText? = SvgText()
        var stops = 0
    }

    private typealias Attribute = (name: String, value: SvgText)

    private static let depth = 127, attributes = 127, references = 64, kappa: Float = 0.5522847493

    private(set) var width: Float = 0, height: Float = 0
    private(set) var shapes: [SvgShape] = []
    private(set) var memory: SvgMemory

    private var styles = [Style()]
    private var gradients: [Gradient] = []
    private var gradientIndex: [SvgText: Int] = [:]
    private var isInDefinitions = false, isStrict = false
    private var points: [Float] = [], capacity = 0, joints: [Int32] = []
    private var paths: [SvgPath] = []
    private var view = (x: Float(0), y: Float(0), width: Float(0), height: Float(0))
    private var align = (x: 0, y: 0, isUniform: false, fills: false)

    init(_ text: [UInt8], limit: Int? = nil) {
        memory = SvgMemory(limit: limit)
        guard memory.take(Size.reader) else { return }
        let end = text.firstIndex(of: 0) ?? text.count
        var mark = 0, isTag = false
        for index in 0 ..< end where text[index] == (isTag ? UInt8(ascii: ">") : UInt8(ascii: "<")) {
            if isTag { element(text[mark ..< index]) }
            if memory.isExceeded { return }
            mark = index + 1
            isTag.toggle()
        }
        fitToView()
    }

    static func paths(of name: String, _ attributes: [(name: String, value: SvgText)], view: SIMD2<Float>, fontSize: Float, limit: Int) -> [SvgPath]? {
        var document = SvgDocument([], limit: limit)
        document.view = (0, 0, view.x, view.y)
        document.style.fontSize = fontSize
        document.isStrict = true
        document.open(name, attributes)
        return document.memory.isExceeded ? nil : document.shapes.last?.paths ?? []
    }

    private var style: Style {
        get { styles[styles.count - 1] }
        _modify { yield &styles[styles.count - 1] }
    }

    private mutating func element(_ text: SvgText) {
        var index = text.startIndex
        text.skippingSpaces(&index)
        let isEnd = text.byte(index) == UInt8(ascii: "/")
        if isEnd { index += 1 }
        guard index < text.endIndex, text[index] != UInt8(ascii: "?"), text[index] != UInt8(ascii: "!") else { return }
        func word(until stop: UInt8 = 32) -> String {
            let start = index
            while index < text.endIndex, !svgIsSpace(text[index]), text[index] != stop { index += 1 }
            return String(decoding: text[start ..< index], as: UTF8.self)
        }
        let name = word()
        index += 1
        if isEnd { return close(name) }
        var attributes: [Attribute] = [], closes = false
        while index < text.endIndex, attributes.count < Self.attributes {
            text.skippingSpaces(&index)
            guard index < text.endIndex else { break }
            if text[index] == UInt8(ascii: "/") {
                closes = true
                break
            }
            let name = word(until: UInt8(ascii: "="))
            index += 1
            while index < text.endIndex, text[index] != UInt8(ascii: "\""), text[index] != UInt8(ascii: "'") { index += 1 }
            guard index < text.endIndex else { break }
            let quote = text[index], start = index + 1
            index = text[start...].firstIndex(of: quote) ?? text.endIndex
            attributes.append((name, text[start ..< index]))
            index += 1
        }
        open(name, attributes)
        if closes { close(name) }
    }

    private mutating func open(_ name: String, _ attributes: [Attribute]) {
        switch name {
        case "linearGradient", "radialGradient": return gradient(attributes)
        case "stop": return stop(attributes)
        case _ where isInDefinitions: return
        case "defs": isInDefinitions = true
        case "svg": return canvas(attributes)
        case "g":
            push()
            attributes.forEach { apply($0) }
        case "path", "rect", "circle", "ellipse", "line", "polyline", "polygon":
            push()
            attributes.forEach { apply($0) }
            switch name {
            case "path": path(attributes)
            case "rect": rect(attributes)
            case "circle": circle(attributes)
            case "ellipse": ellipse(attributes)
            case "line": line(attributes)
            default: polygon(attributes, isClosed: name == "polygon")
            }
            if styles.count > 1 { styles.removeLast() }
        default: return
        }
    }

    private mutating func close(_ name: String) {
        if name == "g", styles.count > 1 { styles.removeLast() }
        if name == "defs" { isInDefinitions = false }
    }

    private mutating func push() {
        if styles.count <= Self.depth { styles.append(style) }
    }
}

extension SvgDocument {
    private func pixels(_ text: SvgText, from origin: Float = 0, of length: Float = 0) -> Float {
        text.pixels(fontSize: style.fontSize, from: origin, of: length)
    }

    private func radius(_ text: SvgText, of length: Float) -> Float { isStrict ? pixels(text, of: length) : abs(pixels(text, of: length)) }

    private var diagonal: Float { (view.width * view.width + view.height * view.height).squareRoot() / Float(2).squareRoot() }

    private static func paint(_ value: SvgText) -> Paint {
        if value.elementsEqual("none".utf8) { return .none }
        guard value.starts(Array("url(".utf8), at: value.startIndex) else { return .color }
        var start = value.startIndex + 4
        if value.byte(start) == UInt8(ascii: "#") { start += 1 }
        return .gradient(value[start...].prefix { $0 != UInt8(ascii: ")") }.prefix(63))
    }

    private static func choice(_ value: SvgText, _ names: String...) -> UInt8 {
        UInt8(names.firstIndex { value.elementsEqual($0.utf8) } ?? 0)
    }

    private mutating func apply(_ attribute: Attribute) {
        let value = attribute.value
        switch attribute.name {
        case "style": declarations(value)
        case "display": if value.elementsEqual("none".utf8) { style.isVisible = false }
        case "fill": style.fill = Self.paint(value)
        case "stroke": style.stroke = Self.paint(value)
        case "opacity": style.opacity = Self.clamped(Float(value.number), 1)
        case "stroke-width": style.strokeWidth = pixels(value, of: diagonal)
        case "stroke-linecap": style.cap = Self.choice(value, "butt", "round", "square")
        case "stroke-linejoin": style.join = Self.choice(value, "miter", "round", "bevel")
        case "stroke-miterlimit": style.miterLimit = Self.clamped(Float(value.number), .infinity)
        case "fill-rule": style.isEvenOdd = Self.choice(value, "nonzero", "evenodd") == 1
        case "font-size": style.fontSize = pixels(value, of: diagonal)
        case "transform": style.matrix = SvgMatrix(value).followed(by: style.matrix)
        default: break
        }
    }

    private static func clamped(_ value: Float, _ top: Float) -> Float { value < 0 ? 0 : value > top ? top : value }

    private mutating func declarations(_ text: SvgText) {
        var index = text.startIndex
        while index < text.endIndex {
            text.skippingSpaces(&index)
            let start = index
            index = text[index...].firstIndex(of: UInt8(ascii: ";")) ?? text.endIndex
            var end = index
            while end > start, svgIsSpace(text[end - 1]) { end -= 1 }
            defer { index += 1 }
            let colon = text[start ..< end].firstIndex(of: UInt8(ascii: ":")) ?? end
            if colon == end, text.byte(end) == UInt8(ascii: ";") { continue }
            var last = colon
            while last > start, svgIsSpace(text[last - 1]) || text[last - 1] == UInt8(ascii: ":") { last -= 1 }
            var value = colon
            while value < end, svgIsSpace(text[value]) || text[value] == UInt8(ascii: ":") { value += 1 }
            apply((String(decoding: text[start ..< last].prefix(511), as: UTF8.self), text[value ..< end].prefix(511)))
        }
    }
}

extension SvgDocument {
    private mutating func gradient(_ attributes: [Attribute]) {
        guard memory.take(Size.gradient) else { return }
        var gradient = Gradient()
        for attribute in attributes {
            switch attribute.name {
            case "id": gradient.id = attribute.value.prefix(63)
            case "xlink:href": gradient.reference = attribute.value.isEmpty ? nil : attribute.value.dropFirst().prefix(62)
            default: apply(attribute)
            }
        }
        gradientIndex[gradient.id] = gradients.count
        gradients.append(gradient)
    }

    private mutating func stop(_ attributes: [Attribute]) {
        attributes.forEach { apply($0) }
        guard let last = gradients.indices.last, memory.take(Size.stop * (gradients[last].stops + 1)) else { return }
        gradients[last].stops += 1
    }

    private mutating func isVisible(_ paint: Paint) -> Bool {
        guard case var .gradient(id) = paint else { return paint == .color }
        for _ in 0 ..< Self.references {
            guard let gradient = gradientIndex[id].map({ gradients[$0] }) else { return false }
            if gradient.stops > 0 { return memory.take(Size.paint + Size.stop * gradient.stops) }
            guard let reference = gradient.reference else { return false }
            id = reference
        }
        return false
    }

    private mutating func addShape() {
        guard !paths.isEmpty else { return }
        defer { paths = [] }
        guard memory.take(Size.shape) else { return }
        let style = style, hasFill = isVisible(style.fill), hasStroke = isVisible(style.stroke)
        shapes.append(SvgShape(paths: paths.reversed(), opacity: style.opacity, hasFill: hasFill && style.isVisible, hasStroke: hasStroke && style.isVisible, isEvenOdd: style.isEvenOdd,
                               strokeWidth: style.strokeWidth * style.matrix.averageScale, miterLimit: style.miterLimit, cap: style.cap, join: style.join))
    }

    private mutating func addPath(isClosed: Bool) {
        guard points.count >= 8, (points.count / 2 - 1) % 3 == 0, memory.take(Size.path), memory.take(points.count * 4) else { return }
        let matrix = style.matrix
        var placed = points
        for index in stride(from: 0, to: placed.count, by: 2) { (placed[index], placed[index + 1]) = matrix.point(points[index], points[index + 1]) }
        paths.append(SvgPath(points: placed, isClosed: isClosed, joints: joints))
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
        for attribute in attributes where attribute.name != "d" { apply(attribute) }
        if let data = attributes.last(where: { $0.name == "d" })?.value {
            var pen = SvgPen(isStrict: isStrict), isClosed = false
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
        addShape()
    }

    private mutating func draw(_ step: SvgPen.Step) {
        switch step {
        case .none: return
        case let .move(x, y): move(x, y)
        case let .line(x, y): line(to: x, y)
        case let .curves(values): for i in stride(from: 0, to: values.count, by: 6) { curve(values[i], values[i + 1], values[i + 2], values[i + 3], values[i + 4], values[i + 5]) }
        }
        if isStrict, points.count > 2 { joints.append(Int32(points.count / 2 - 1)) }
    }

    private mutating func rect(_ attributes: [Attribute]) {
        var x: Float = 0, y: Float = 0, w: Float = 0, h: Float = 0, rx: Float = -1, ry: Float = -1
        for attribute in attributes {
            apply(attribute)
            switch attribute.name {
            case "x": x = pixels(attribute.value, from: view.x, of: view.width)
            case "y": y = pixels(attribute.value, from: view.y, of: view.height)
            case "width": w = pixels(attribute.value, of: view.width)
            case "height": h = pixels(attribute.value, of: view.height)
            case "rx": rx = radius(attribute.value, of: view.width)
            case "ry": ry = radius(attribute.value, of: view.height)
            default: break
            }
        }
        if rx < 0, ry > 0 { rx = ry }
        if ry < 0, rx > 0 { ry = rx }
        if rx < 0 { rx = 0 }
        if ry < 0 { ry = 0 }
        if rx > w / 2 { rx = w / 2 }
        if ry > h / 2 { ry = h / 2 }
        guard w != 0, h != 0, !isStrict || w > 0 && h > 0 else { return }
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
        addShape()
    }

    private mutating func circle(_ attributes: [Attribute]) {
        var x: Float = 0, y: Float = 0, r: Float = 0
        for attribute in attributes {
            apply(attribute)
            switch attribute.name {
            case "cx": x = pixels(attribute.value, from: view.x, of: view.width)
            case "cy": y = pixels(attribute.value, from: view.y, of: view.height)
            case "r": r = radius(attribute.value, of: diagonal)
            default: break
            }
        }
        if r > 0 { oval(x, y, r, r) }
    }

    private mutating func ellipse(_ attributes: [Attribute]) {
        var x: Float = 0, y: Float = 0, rx: Float = -1, ry: Float = -1
        for attribute in attributes {
            apply(attribute)
            switch attribute.name {
            case "cx": x = pixels(attribute.value, from: view.x, of: view.width)
            case "cy": y = pixels(attribute.value, from: view.y, of: view.height)
            case "rx": rx = radius(attribute.value, of: view.width)
            case "ry": ry = radius(attribute.value, of: view.height)
            default: break
            }
        }
        if isStrict, rx < 0 { rx = ry }
        if isStrict, ry < 0 { ry = rx }
        if rx > 0, ry > 0 { oval(x, y, rx, ry) }
    }

    private mutating func oval(_ x: Float, _ y: Float, _ rx: Float, _ ry: Float) {
        let k = Self.kappa
        reset()
        move(x + rx, y)
        curve(x + rx, y + ry * k, x + rx * k, y + ry, x, y + ry)
        curve(x - rx * k, y + ry, x - rx, y + ry * k, x - rx, y)
        curve(x - rx, y - ry * k, x - rx * k, y - ry, x, y - ry)
        curve(x + rx * k, y - ry, x + rx, y - ry * k, x + rx, y)
        addPath(isClosed: true)
        addShape()
    }

    private mutating func line(_ attributes: [Attribute]) {
        var x1: Float = 0, y1: Float = 0, x2: Float = 0, y2: Float = 0
        for attribute in attributes {
            apply(attribute)
            switch attribute.name {
            case "x1": x1 = pixels(attribute.value, from: view.x, of: view.width)
            case "y1": y1 = pixels(attribute.value, from: view.y, of: view.height)
            case "x2": x2 = pixels(attribute.value, from: view.x, of: view.width)
            case "y2": y2 = pixels(attribute.value, from: view.y, of: view.height)
            default: break
            }
        }
        reset()
        move(x1, y1)
        line(to: x2, y2)
        addPath(isClosed: false)
        addShape()
    }

    private mutating func polygon(_ attributes: [Attribute], isClosed: Bool) {
        var isEmpty = true
        reset()
        for attribute in attributes {
            apply(attribute)
            guard attribute.name == "points" else { continue }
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
        addShape()
    }

    private mutating func canvas(_ attributes: [Attribute]) {
        for (name, value) in attributes {
            apply((name, value))
            switch name {
            case "width": width = pixels(value)
            case "height": height = pixels(value)
            case "viewBox":
                var index = value.startIndex
                func next() -> Float? {
                    while index < value.endIndex, svgIsSpace(value[index]) || value[index] == UInt8(ascii: "%") || value[index] == UInt8(ascii: ",") { index += 1 }
                    return index == value.endIndex ? nil : Float(value.nextNumber(&index).number)
                }
                view.x = Float(value.nextNumber(&index).number)
                guard let y = next() else { return }
                view.y = y
                guard let width = next() else { return }
                view.width = width
                guard let height = next() else { return }
                view.height = height
            case "preserveAspectRatio":
                align.isUniform = !value.contains("none")
                guard align.isUniform else { continue }
                align.x = ["xMin", "xMid", "xMax"].firstIndex(where: value.contains) ?? align.x
                align.y = ["yMin", "yMid", "yMax"].firstIndex(where: value.contains) ?? align.y
                align.fills = value.contains("slice")
            default: break
            }
        }
    }

    private mutating func fitToView() {
        let isWide = view.width == 0 && !(width > 0), isHigh = view.height == 0 && !(height > 0)
        if isWide || isHigh {
            let bounds = SvgBounds(shapes)
            if isWide { (view.x, view.width) = (bounds.left, bounds.right - bounds.left) }
            if isHigh { (view.y, view.height) = (bounds.top, bounds.bottom - bounds.top) }
        }
        if view.width == 0, !isWide { view.width = width }
        if view.height == 0, !isHigh { view.height = height }
        if width == 0 { width = view.width }
        if height == 0 { height = view.height }
        var x = -view.x, y = -view.y, sx = view.width > 0 ? width / view.width : 0, sy = view.height > 0 ? height / view.height : 0
        if align.isUniform {
            sx = align.fills ? (sx > sy ? sx : sy) : (sx < sy ? sx : sy)
            sy = sx
            func gap(_ content: Float, _ container: Float, _ side: Int) -> Float { side == 0 ? 0 : side == 2 ? container - content : (container - content) * 0.5 }
            x += gap(view.width * sx, width, align.x) / sx
            y += gap(view.height * sy, height, align.y) / sy
        }
        let average = (sx + sy) / 2
        for shape in shapes.indices {
            for path in shapes[shape].paths.indices { shapes[shape].paths[path].move(by: (x, y), scale: (sx, sy)) }
            shapes[shape].strokeWidth *= average
        }
    }
}
