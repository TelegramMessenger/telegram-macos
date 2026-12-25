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
        self = Self(points: points, start: 0)
        for start in stride(from: 6, to: points.count - 2, by: 6) { self = union(Self(points: points, start: start)) }
    }

    private init(points: [Float], start s: Int) {
        let x0 = points[s], y0 = points[s + 1], x1 = points[s + 2], y1 = points[s + 3]
        let x2 = points[s + 4], y2 = points[s + 5], x3 = points[s + 6], y3 = points[s + 7]
        let lx = x0 < x3 ? x0 : x3, hx = x0 > x3 ? x0 : x3
        let ly = y0 < y3 ? y0 : y3, hy = y0 > y3 ? y0 : y3
        if x1 >= lx && x1 <= hx && x2 >= lx && x2 <= hx && y1 >= ly && y1 <= hy && y2 >= ly && y2 <= hy {
            (left, right, top, bottom) = (lx, hx, ly, hy)
            return
        }
        ((left, right), (top, bottom)) = (Self.reach(x0, x1, x2, x3), Self.reach(y0, y1, y2, y3))
    }

    private static func reach(_ f0: Float, _ f1: Float, _ f2: Float, _ f3: Float) -> (Float, Float) {
        let p0 = Double(f0), p1 = Double(f1), p2 = Double(f2), p3 = Double(f3), tiny = 1e-12
        var low = f0 < f3 ? f0 : f3, high = f0 > f3 ? f0 : f3
        let a = -3 * p0 + 9 * p1 - 9 * p2 + 3 * p3, b = 6 * p0 - 12 * p1 + 6 * p2, c = 3 * p1 - 3 * p0
        func check(_ t: Double) {
            guard t > tiny && t < 1 - tiny else { return }
            let u = 1 - t, value = Float(u * u * u * p0 + 3 * u * u * t * p1 + 3 * u * t * t * p2 + t * t * t * p3)
            if value < low { low = value }
            if value > high { high = value }
        }
        if abs(a) < tiny {
            if abs(b) > tiny { check(-c / b) }
        } else {
            let square = b * b - 4 * c * a
            if square > tiny {
                let root = square.squareRoot(), denom = 2 * a
                check((-b + root) / denom)
                check((-b - root) / denom)
            }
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

    private typealias Attribute = (name: SvgText, value: SvgText)
    private typealias SpanAttr = (name: Range<Int>, value: Range<Int>)

    private static let depth = 127, attributes = 127, references = 64, kappa: Float = 0.5522847493

    private(set) var width: Float = 0, height: Float = 0
    private(set) var shapes: [SvgShape] = []
    private(set) var memory: SvgMemory

    private let source: [UInt8]
    private var styles = [Style()]
    private var gradients: [Gradient] = []
    private var gradientIndex: [SvgText: Int] = [:]
    private var isInDefinitions = false, isStrict = false
    private var points: [Float] = [], capacity = 0, joints: [Int32] = []
    private var paths: [SvgPath] = []
    private var scratchSpans: [SpanAttr] = []
    private var scratchAttrs: [Attribute] = []
    private var view = (x: Float(0), y: Float(0), width: Float(0), height: Float(0))
    private var align = (x: 0, y: 0, isUniform: false, fills: false)

    init(streaming bytes: [UInt8], limit: Int? = nil) {
        source = bytes
        memory = SvgMemory(limit: limit)
        _ = memory.take(Size.reader)
    }

    init(_ text: [UInt8], limit: Int? = nil) {
        source = text
        memory = SvgMemory(limit: limit)
        guard memory.take(Size.reader) else { return }
        var mark = 0, isTag = false, index = 0
        let count = text.count
        while index < count {
            let b = text[index]
            if b == 0 { break }
            if b == (isTag ? UInt8(ascii: ">") : UInt8(ascii: "<")) {
                if isTag { element(mark ..< index) }
                if memory.isExceeded { return }
                mark = index &+ 1
                isTag.toggle()
            }
            index &+= 1
        }
        fitToView()
    }

    mutating func start(_ name: Range<Int>, _ attributes: SvgMarkup.Attributes) {
        guard !memory.isExceeded else { return }
        openSpan(name, attributes[..<min(attributes.count, Self.attributes)])
    }

    mutating func end(_ name: Range<Int>) {
        guard !memory.isExceeded else { return }
        closeSpan(name)
    }

    mutating func finish() {
        guard !memory.isExceeded else { return }
        fitToView()
    }

    static func paths(of name: SvgText, _ attributes: [(name: SvgText, value: SvgText)], view: SIMD2<Float>, fontSize: Float, limit: Int) -> [SvgPath]? {
        var document = SvgDocument(streaming: [], limit: limit)
        guard !document.memory.isExceeded else { return nil }
        document.view = (0, 0, view.x, view.y)
        document.style.fontSize = fontSize
        document.isStrict = true
        let slice = attributes[..<min(attributes.count, Self.attributes)]
        switch name.count {
        case 4:
            if name.equals("path") { document.pathSlice(slice) }
            else if name.equals("rect") { document.rect(slice) }
            else if name.equals("line") { document.line(slice) }
        case 6: if name.equals("circle") { document.circle(slice) }
        case 7:
            if name.equals("ellipse") { document.ellipse(slice) }
            else if name.equals("polygon") { document.polygon(slice, isClosed: true) }
        case 8: if name.equals("polyline") { document.polygon(slice, isClosed: false) }
        default: break
        }
        return document.memory.isExceeded ? nil : document.shapes.last?.paths ?? []
    }

    private var style: Style {
        get { styles[styles.count - 1] }
        _modify { yield &styles[styles.count - 1] }
    }

    private mutating func element(_ range: Range<Int>) {
        var index = range.lowerBound
        let end = range.upperBound
        while index < end, svgIsSpace(source[index]) { index &+= 1 }
        let isEnd = index < end && source[index] == UInt8(ascii: "/")
        if isEnd { index &+= 1 }
        guard index < end, source[index] != UInt8(ascii: "?"), source[index] != UInt8(ascii: "!") else { return }
        func word(until stop: UInt8 = 32) -> Range<Int> {
            let start = index
            while index < end, !svgIsSpace(source[index]), source[index] != stop { index &+= 1 }
            return start ..< index
        }
        let name = word()
        index &+= 1
        if isEnd { return closeSpan(name) }
        scratchSpans.removeAll(keepingCapacity: true)
        var closes = false
        while index < end, scratchSpans.count < Self.attributes {
            while index < end, svgIsSpace(source[index]) { index &+= 1 }
            guard index < end else { break }
            if source[index] == UInt8(ascii: "/") { closes = true; break }
            let attrName = word(until: UInt8(ascii: "="))
            index &+= 1
            while index < end, source[index] != UInt8(ascii: "\""), source[index] != UInt8(ascii: "'") { index &+= 1 }
            guard index < end else { break }
            let quote = source[index], start = index &+ 1
            index = start
            while index < end, source[index] != quote { index &+= 1 }
            scratchSpans.append((attrName, start ..< index))
            index &+= 1
        }
        let attrs = scratchSpans
        openSpan(name, attrs[...])
        if closes { closeSpan(name) }
    }

    private mutating func openSpan(_ name: Range<Int>, _ attributes: ArraySlice<SpanAttr>) {
        guard !name.isEmpty else { return }
        let first = source[name.lowerBound]
        switch name.count {
        case 1:
            if first == UInt8(ascii: "g"), !isInDefinitions { push(); _ = applyAllSpans(attributes) }
        case 3:
            if first == UInt8(ascii: "s"), !isInDefinitions, svgBytesEqual(source, name, "svg") { canvasSpan(attributes) }
        case 4:
            if first == UInt8(ascii: "s"), svgBytesEqual(source, name, "stop") { return stopSpan(attributes) }
            guard !isInDefinitions else { return }
            if first == UInt8(ascii: "p"), svgBytesEqual(source, name, "path") {
                push(); let rep = applyAllSpans(attributes); pathSpan(attributes, reapply: rep); if styles.count > 1 { styles.removeLast() }
            } else if first == UInt8(ascii: "r"), svgBytesEqual(source, name, "rect") {
                runSpanShape(attributes) { $0.rect($1) }
            } else if first == UInt8(ascii: "l"), svgBytesEqual(source, name, "line") {
                runSpanShape(attributes) { $0.line($1) }
            } else if first == UInt8(ascii: "d"), svgBytesEqual(source, name, "defs") {
                isInDefinitions = true
            }
        case 6: if first == UInt8(ascii: "c"), !isInDefinitions, svgBytesEqual(source, name, "circle") { runSpanShape(attributes) { $0.circle($1) } }
        case 7:
            guard !isInDefinitions else { return }
            if first == UInt8(ascii: "e"), svgBytesEqual(source, name, "ellipse") { runSpanShape(attributes) { $0.ellipse($1) } }
            else if first == UInt8(ascii: "p"), svgBytesEqual(source, name, "polygon") { runSpanShape(attributes) { $0.polygon($1, isClosed: true) } }
        case 8: if first == UInt8(ascii: "p"), !isInDefinitions, svgBytesEqual(source, name, "polyline") { runSpanShape(attributes) { $0.polygon($1, isClosed: false) } }
        case 14:
            if (first == UInt8(ascii: "l") && svgBytesEqual(source, name, "linearGradient")) || (first == UInt8(ascii: "r") && svgBytesEqual(source, name, "radialGradient")) { gradientSpan(attributes) }
        default: return
        }
    }

    private mutating func runSpanShape(_ attributes: ArraySlice<SpanAttr>, _ draw: (inout SvgDocument, ArraySlice<Attribute>) -> Void) {
        push()
        let rep = applyAllSpans(attributes)
        scratchAttrs.removeAll(keepingCapacity: true)
        for (name, val) in attributes {
            if rep { applySpan(name, val) }
            scratchAttrs.append((source[name], source[val]))
        }
        let attrs = scratchAttrs
        draw(&self, attrs[...])
        if styles.count > 1 { styles.removeLast() }
    }

    private mutating func closeSpan(_ name: Range<Int>) {
        if name.count == 1, source[name.lowerBound] == UInt8(ascii: "g"), styles.count > 1 { styles.removeLast() }
        else if name.count == 4, source[name.lowerBound] == UInt8(ascii: "d"), svgBytesEqual(source, name, "defs") { isInDefinitions = false }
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
        if value.count == 4, value.equals("none") { return .none }
        guard value.starts("url(".utf8, at: value.startIndex) else { return .color }
        var start = value.startIndex + 4
        if value.byte(start) == UInt8(ascii: "#") { start += 1 }
        return .gradient(value[start...].prefix { $0 != UInt8(ascii: ")") }.prefix(63))
    }

    private mutating func applyAllSpans(_ attributes: ArraySlice<SpanAttr>) -> Bool {
        var needsRepeat = false
        for attr in attributes {
            if applySpan(attr.name, attr.value) { needsRepeat = true }
        }
        return needsRepeat
    }

    @discardableResult
    private mutating func applySpan(_ name: Range<Int>, _ valRange: Range<Int>) -> Bool {
        guard !name.isEmpty else { return false }
        let first = source[name.lowerBound]
        switch name.count {
        case 4:
            if first == UInt8(ascii: "f"), svgBytesEqual(source, name, "fill") {
                style.fill = valRange.count == 4 && svgBytesEqual(source, valRange, "none") ? .none : (valRange.count >= 4 && source[valRange.lowerBound] == UInt8(ascii: "u") ? Self.paint(source[valRange]) : .color)
            }
        case 5: if first == UInt8(ascii: "s"), svgBytesEqual(source, name, "style") { declarations(source[valRange]); return true }
        case 6:
            if first == UInt8(ascii: "s"), svgBytesEqual(source, name, "stroke") {
                style.stroke = valRange.count == 4 && svgBytesEqual(source, valRange, "none") ? .none : (valRange.count >= 4 && source[valRange.lowerBound] == UInt8(ascii: "u") ? Self.paint(source[valRange]) : .color)
            }
        case 7:
            if first == UInt8(ascii: "o"), svgBytesEqual(source, name, "opacity") { style.opacity = Self.clamped(Float(source[valRange].number), 1) }
            else if first == UInt8(ascii: "d"), svgBytesEqual(source, name, "display") { if svgBytesEqual(source, valRange, "none") { style.isVisible = false } }
        case 9:
            if first == UInt8(ascii: "f") {
                if svgBytesEqual(source, name, "fill-rule") { style.isEvenOdd = svgBytesEqual(source, valRange, "evenodd") }
                else if svgBytesEqual(source, name, "font-size") { style.fontSize = pixels(source[valRange], of: diagonal) }
            } else if first == UInt8(ascii: "t"), svgBytesEqual(source, name, "transform") {
                style.matrix = SvgMatrix(source[valRange]).followed(by: style.matrix)
                return true
            }
        case 12: if first == UInt8(ascii: "s"), svgBytesEqual(source, name, "stroke-width") { style.strokeWidth = pixels(source[valRange], of: diagonal) }
        case 14: if first == UInt8(ascii: "s"), svgBytesEqual(source, name, "stroke-linecap") { style.cap = svgBytesEqual(source, valRange, "round") ? 1 : svgBytesEqual(source, valRange, "square") ? 2 : 0 }
        case 15: if first == UInt8(ascii: "s"), svgBytesEqual(source, name, "stroke-linejoin") { style.join = svgBytesEqual(source, valRange, "round") ? 1 : svgBytesEqual(source, valRange, "bevel") ? 2 : 0 }
        case 17: if first == UInt8(ascii: "s"), svgBytesEqual(source, name, "stroke-miterlimit") { style.miterLimit = Self.clamped(Float(source[valRange].number), .infinity) }
        default: break
        }
        return false
    }

    private mutating func apply(_ name: SvgText, _ value: SvgText) {
        guard let first = name.first else { return }
        switch name.count {
        case 4: if first == UInt8(ascii: "f"), name.equals("fill") { style.fill = Self.paint(value) }
        case 5: if first == UInt8(ascii: "s"), name.equals("style") { declarations(value) }
        case 6: if first == UInt8(ascii: "s"), name.equals("stroke") { style.stroke = Self.paint(value) }
        case 7:
            if first == UInt8(ascii: "o"), name.equals("opacity") { style.opacity = Self.clamped(Float(value.number), 1) }
            else if first == UInt8(ascii: "d"), name.equals("display") { if value.equals("none") { style.isVisible = false } }
        case 9:
            if first == UInt8(ascii: "f") {
                if name.equals("fill-rule") { style.isEvenOdd = value.equals("evenodd") }
                else if name.equals("font-size") { style.fontSize = pixels(value, of: diagonal) }
            } else if first == UInt8(ascii: "t"), name.equals("transform") { style.matrix = SvgMatrix(value).followed(by: style.matrix) }
        case 12: if first == UInt8(ascii: "s"), name.equals("stroke-width") { style.strokeWidth = pixels(value, of: diagonal) }
        case 14: if first == UInt8(ascii: "s"), name.equals("stroke-linecap") { style.cap = value.equals("round") ? 1 : value.equals("square") ? 2 : 0 }
        case 15: if first == UInt8(ascii: "s"), name.equals("stroke-linejoin") { style.join = value.equals("round") ? 1 : value.equals("bevel") ? 2 : 0 }
        case 17: if first == UInt8(ascii: "s"), name.equals("stroke-miterlimit") { style.miterLimit = Self.clamped(Float(value.number), .infinity) }
        default: break
        }
    }

    private static func clamped(_ value: Float, _ top: Float) -> Float { value < 0 ? 0 : value > top ? top : value }

    private mutating func declarations(_ text: SvgText) {
        var index = text.startIndex
        let textEnd = text.endIndex
        while index < textEnd {
            text.skippingSpaces(&index)
            let start = index
            index = text[index...].firstIndex(of: UInt8(ascii: ";")) ?? textEnd
            var end = index
            while end > start, svgIsSpace(text[end - 1]) { end -= 1 }
            defer { index += 1 }
            let colon = text[start ..< end].firstIndex(of: UInt8(ascii: ":")) ?? end
            if colon == end, text.byte(end) == UInt8(ascii: ";") { continue }
            var last = colon
            while last > start, svgIsSpace(text[last - 1]) || text[last - 1] == UInt8(ascii: ":") { last -= 1 }
            var value = colon
            while value < end, svgIsSpace(text[value]) || text[value] == UInt8(ascii: ":") { value += 1 }
            apply(text[start ..< last].prefix(511), text[value ..< end].prefix(511))
        }
    }
}

extension SvgDocument {
    private mutating func gradientSpan(_ attributes: ArraySlice<SpanAttr>) {
        guard memory.take(Size.gradient) else { return }
        var gradient = Gradient()
        for (name, val) in attributes {
            if name.count == 2, svgBytesEqual(source, name, "id") { gradient.id = source[val].prefix(63) }
            else if name.count == 10, svgBytesEqual(source, name, "xlink:href") { gradient.reference = val.isEmpty ? nil : source[val].dropFirst().prefix(62) }
            else { applySpan(name, val) }
        }
        gradientIndex[gradient.id] = gradients.count
        gradients.append(gradient)
    }

    private mutating func stopSpan(_ attributes: ArraySlice<SpanAttr>) {
        for (name, val) in attributes { applySpan(name, val) }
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
        defer { paths.removeAll(keepingCapacity: true) }
        guard memory.take(Size.shape) else { return }
        let style = style, hasFill = isVisible(style.fill), hasStroke = isVisible(style.stroke)
        let shapePaths = paths.count > 1 ? Array(paths.reversed()) : paths
        shapes.append(SvgShape(paths: shapePaths, opacity: style.opacity, hasFill: hasFill && style.isVisible, hasStroke: hasStroke && style.isVisible, isEvenOdd: style.isEvenOdd,
                               strokeWidth: style.strokeWidth * style.matrix.averageScale, miterLimit: style.miterLimit, cap: style.cap, join: style.join))
    }

    private mutating func addPath(isClosed: Bool) {
        guard points.count >= 8, (points.count / 2 - 1) % 3 == 0, memory.take(Size.path), memory.take(points.count * 4) else { return }
        let matrix = style.matrix
        if matrix == .identity {
            let moved = points
            points = []
            paths.append(SvgPath(points: moved, isClosed: isClosed, joints: joints))
            return
        }
        var placed = points
        for index in stride(from: 0, to: placed.count, by: 2) { (placed[index], placed[index + 1]) = matrix.point(points[index], points[index + 1]) }
        paths.append(SvgPath(points: placed, isClosed: isClosed, joints: joints))
    }

    @inline(__always)
    private mutating func ensureRoom(for floats: Int, count: Int) -> Bool {
        if count &+ floats <= capacity &* 2 { return true }
        return growRoom(for: floats, count: count)
    }

    @inline(never)
    private mutating func growRoom(for floats: Int, count: Int) -> Bool {
        while count + floats > capacity * 2 {
            let next = max(8, capacity * 2)
            guard memory.take(next * 8) else { return false }
            capacity = next
        }
        if points.capacity < capacity * 2 { points.reserveCapacity(capacity * 2) }
        return true
    }

    @inline(__always)
    private mutating func add(_ x: Float, _ y: Float) {
        guard ensureRoom(for: 2, count: points.count) else { return }
        points.append(x + 0); points.append(y + 0)
    }

    @inline(__always)
    private mutating func move(_ x: Float, _ y: Float) {
        guard !points.isEmpty else { return add(x, y) }
        (points[points.count - 2], points[points.count - 1]) = (x + 0, y + 0)
    }

    @inline(__always)
    private mutating func line(to x: Float, _ y: Float) {
        guard !points.isEmpty else { return }
        let fromX = points[points.count - 2], fromY = points[points.count - 1], dx = x - fromX, dy = y - fromY
        guard ensureRoom(for: 6, count: points.count) else { return }
        points.append((fromX + dx / 3) + 0); points.append((fromY + dy / 3) + 0)
        points.append((x - dx / 3) + 0); points.append((y - dy / 3) + 0)
        points.append(x + 0); points.append(y + 0)
    }

    @inline(__always)
    private mutating func curve(_ x1: Float, _ y1: Float, _ x2: Float, _ y2: Float, _ x: Float, _ y: Float) {
        guard ensureRoom(for: 6, count: points.count) else { return }
        points.append(x1 + 0); points.append(y1 + 0)
        points.append(x2 + 0); points.append(y2 + 0)
        points.append(x + 0); points.append(y + 0)
    }

    private mutating func reset() {
        points.removeAll(keepingCapacity: true)
        joints.removeAll(keepingCapacity: true)
    }

    @inline(__always)
    private static func readFastValue(_ bytes: [UInt8], _ index: inout Int, end: Int) -> Float {
        var place = index, value: Int64 = 0
        let first = bytes[place], isNegative = first == UInt8(ascii: "-")
        if isNegative || first == UInt8(ascii: "+") { place &+= 1 }
        let intStart = place, intLimit = min(end, place &+ 18)
        while place < intLimit {
            let digit = bytes[place] &- 48
            guard digit <= 9 else { break }
            value = value &* 10 &+ Int64(digit)
            place &+= 1
        }
        var count = place &- intStart, result = Double(value)
        if place < end, bytes[place] == UInt8(ascii: ".") {
            place &+= 1
            var fraction: Int64 = 0
            let fracStart = place, fracLimit = min(end, place &+ (18 &- count))
            while place < fracLimit {
                let digit = bytes[place] &- 48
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
        guard count > 0, count < 18 else { return Float(bytes[index ..< end].nextSlowValue(&index)) }
        if place < end, bytes[place] | 32 == UInt8(ascii: "e"),
           place &+ 1 >= end || (bytes[place &+ 1] != UInt8(ascii: "m") && bytes[place &+ 1] != UInt8(ascii: "x")) {
            return Float(bytes[index ..< end].nextSlowValue(&index))
        }
        index = place
        return Float(isNegative ? -result : result)
    }

    private mutating func pathSpan(_ attributes: ArraySlice<SpanAttr>, reapply: Bool) {
        var dataRange: Range<Int>?
        for (name, val) in attributes {
            if name.count == 1, source[name.lowerBound] == UInt8(ascii: "d") { dataRange = val }
            else if reapply { applySpan(name, val) }
        }
        if let range = dataRange {
            var pen = SvgPen(isStrict: false), isClosed = false
            reset()
            var index = range.lowerBound
            let end = range.upperBound, src = source
            while index < end, !memory.isExceeded {
                while index < end {
                    let b = src[index]
                    if b == 32 || b == UInt8(ascii: ",") || (b >= 9 && b <= 13) { index &+= 1 } else { break }
                }
                guard index < end else { break }
                let b = src[index]
                if (b &- 48) <= 9 || b == UInt8(ascii: "-") || b == UInt8(ascii: ".") || b == UInt8(ascii: "+") {
                    if pen.push(Self.readFastValue(src, &index, end: end)) { draw(pen.emit(), &pen) }
                    continue
                }
                index &+= 1
                if b | 32 == UInt8(ascii: "e") {
                    if pen.push(0) { draw(pen.emit(), &pen) }
                    continue
                }
                let isEnd = b | 32 == UInt8(ascii: "z")
                pen.start(b)
                guard isEnd || b | 32 == UInt8(ascii: "m") else { continue }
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

    private mutating func pathSlice(_ attributes: ArraySlice<Attribute>) {
        if let data = attributes.last(where: { $0.name.count == 1 && $0.name.first == UInt8(ascii: "d") })?.value {
            var pen = SvgPen(isStrict: true), isClosed = false
            reset()
            var index = data.startIndex
            let end = data.endIndex
            while index < end, !memory.isExceeded {
                while index < end {
                    let b = data[index]
                    if b == 32 || b == UInt8(ascii: ",") || (b >= 9 && b <= 13) { index &+= 1 } else { break }
                }
                guard index < end else { break }
                let b = data[index]
                if pen.expectsFlag, (b &- 48) <= 9 {
                    if pen.push(b == UInt8(ascii: "0") ? 0 : 1) { draw(pen.emit(), &pen) }
                    index &+= 1
                    continue
                }
                if (b &- 48) <= 9 || b == UInt8(ascii: "-") || b == UInt8(ascii: ".") || b == UInt8(ascii: "+") {
                    if pen.push(Float(data.nextValue(&index))) { draw(pen.emit(), &pen) }
                    continue
                }
                index &+= 1
                if b | 32 == UInt8(ascii: "e") {
                    if pen.push(0) { draw(pen.emit(), &pen) }
                    continue
                }
                let isEnd = b | 32 == UInt8(ascii: "z")
                pen.start(b)
                guard isEnd || b | 32 == UInt8(ascii: "m") else { continue }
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

    @inline(__always)
    private mutating func draw(_ step: SvgPen.Step, _ pen: inout SvgPen) {
        switch step {
        case .none: return
        case let .move(x, y): move(x, y)
        case let .line(x, y): line(to: x, y)
        case let .curve(x1, y1, x2, y2, x, y): curve(x1, y1, x2, y2, x, y)
        case .arc:
            let values = pen.arcCurves
            for i in stride(from: 0, to: values.count, by: 6) { curve(values[i], values[i + 1], values[i + 2], values[i + 3], values[i + 4], values[i + 5]) }
        }
        if isStrict, points.count > 2 { joints.append(Int32(points.count / 2 - 1)) }
    }

    private mutating func rect(_ attributes: ArraySlice<Attribute>) {
        var x: Float = 0, y: Float = 0, w: Float = 0, h: Float = 0, rx: Float = -1, ry: Float = -1
        for (name, val) in attributes {
            guard let f = name.first else { continue }
            switch name.count {
            case 1:
                if f == UInt8(ascii: "x") { x = pixels(val, from: view.x, of: view.width) }
                else if f == UInt8(ascii: "y") { y = pixels(val, from: view.y, of: view.height) }
            case 2:
                if f == UInt8(ascii: "r") {
                    let s = name[name.startIndex + 1]
                    if s == UInt8(ascii: "x") { rx = radius(val, of: view.width) }
                    else if s == UInt8(ascii: "y") { ry = radius(val, of: view.height) }
                }
            case 5: if f == UInt8(ascii: "w"), name.equals("width") { w = pixels(val, of: view.width) }
            case 6: if f == UInt8(ascii: "h"), name.equals("height") { h = pixels(val, of: view.height) }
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
            move(x, y); line(to: x + w, y); line(to: x + w, y + h); line(to: x, y + h)
        } else {
            let k = 1 - Self.kappa
            move(x + rx, y)
            line(to: x + w - rx, y); curve(x + w - rx * k, y, x + w, y + ry * k, x + w, y + ry)
            line(to: x + w, y + h - ry); curve(x + w, y + h - ry * k, x + w - rx * k, y + h, x + w - rx, y + h)
            line(to: x + rx, y + h); curve(x + rx * k, y + h, x, y + h - ry * k, x, y + h - ry)
            line(to: x, y + ry); curve(x, y + ry * k, x + rx * k, y, x + rx, y)
        }
        addPath(isClosed: true)
        addShape()
    }

    private mutating func circle(_ attributes: ArraySlice<Attribute>) {
        var x: Float = 0, y: Float = 0, r: Float = 0
        for (name, val) in attributes {
            if name.count == 1, name.first == UInt8(ascii: "r") { r = radius(val, of: diagonal) }
            else if name.count == 2, name.first == UInt8(ascii: "c") {
                let s = name[name.startIndex + 1]
                if s == UInt8(ascii: "x") { x = pixels(val, from: view.x, of: view.width) }
                else if s == UInt8(ascii: "y") { y = pixels(val, from: view.y, of: view.height) }
            }
        }
        if r > 0 { oval(x, y, r, r) }
    }

    private mutating func ellipse(_ attributes: ArraySlice<Attribute>) {
        var x: Float = 0, y: Float = 0, rx: Float = -1, ry: Float = -1
        for (name, val) in attributes where name.count == 2 {
            let f = name[name.startIndex], s = name[name.startIndex + 1]
            if f == UInt8(ascii: "c") {
                if s == UInt8(ascii: "x") { x = pixels(val, from: view.x, of: view.width) }
                else if s == UInt8(ascii: "y") { y = pixels(val, from: view.y, of: view.height) }
            } else if f == UInt8(ascii: "r") {
                if s == UInt8(ascii: "x") { rx = radius(val, of: view.width) }
                else if s == UInt8(ascii: "y") { ry = radius(val, of: view.height) }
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

    private mutating func line(_ attributes: ArraySlice<Attribute>) {
        var x1: Float = 0, y1: Float = 0, x2: Float = 0, y2: Float = 0
        for (name, val) in attributes where name.count == 2 {
            let f = name[name.startIndex], s = name[name.startIndex + 1]
            if f == UInt8(ascii: "x") {
                if s == UInt8(ascii: "1") { x1 = pixels(val, from: view.x, of: view.width) }
                else if s == UInt8(ascii: "2") { x2 = pixels(val, from: view.x, of: view.width) }
            } else if f == UInt8(ascii: "y") {
                if s == UInt8(ascii: "1") { y1 = pixels(val, from: view.y, of: view.height) }
                else if s == UInt8(ascii: "2") { y2 = pixels(val, from: view.y, of: view.height) }
            }
        }
        reset(); move(x1, y1); line(to: x2, y2); addPath(isClosed: false); addShape()
    }

    private mutating func polygon(_ attributes: ArraySlice<Attribute>, isClosed: Bool) {
        var isEmpty = true
        reset()
        for (name, val) in attributes where name.count == 6 && name.equals("points") {
            var index = val.startIndex, x: Float?
            let end = val.endIndex
            while index < end, !memory.isExceeded {
                val.skippingSpaces(&index, and: UInt8(ascii: ","))
                guard index < end else { break }
                let value: Float = val.startsNumber(at: index) ? Float(val.nextValue(&index)) : { index &+= 1; return 0 }()
                guard let first = x else { x = value; continue }
                if isEmpty { move(first, value) } else { line(to: first, value) }
                (isEmpty, x) = (false, nil)
            }
        }
        addPath(isClosed: isClosed)
        addShape()
    }

    private mutating func canvasSpan(_ attributes: ArraySlice<SpanAttr>) {
        for (name, valRange) in attributes {
            applySpan(name, valRange)
            switch name.count {
            case 5: if svgBytesEqual(source, name, "width") { width = pixels(source[valRange]) }
            case 6: if svgBytesEqual(source, name, "height") { height = pixels(source[valRange]) }
            case 7:
                if svgBytesEqual(source, name, "viewBox") {
                    let value = source[valRange]
                    var index = value.startIndex
                    func next() -> Float? {
                        while index < value.endIndex, svgIsSpace(value[index]) || value[index] == UInt8(ascii: "%") || value[index] == UInt8(ascii: ",") { index &+= 1 }
                        return index == value.endIndex ? nil : Float(value.nextValue(&index))
                    }
                    view.x = Float(value.nextValue(&index))
                    guard let y = next() else { return }
                    view.y = y
                    guard let width = next() else { return }
                    view.width = width
                    guard let height = next() else { return }
                    view.height = height
                }
            case 19:
                if svgBytesEqual(source, name, "preserveAspectRatio") {
                    let value = source[valRange]
                    align.isUniform = !value.contains("none")
                    guard align.isUniform else { continue }
                    if value.contains("xMin") { align.x = 0 } else if value.contains("xMid") { align.x = 1 } else if value.contains("xMax") { align.x = 2 }
                    if value.contains("yMin") { align.y = 0 } else if value.contains("yMid") { align.y = 1 } else if value.contains("yMax") { align.y = 2 }
                    align.fills = value.contains("slice")
                }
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
        if x == 0, y == 0, sx == 1, sy == 1 { return }
        let average = (sx + sy) / 2
        for shape in shapes.indices {
            for path in shapes[shape].paths.indices { shapes[shape].paths[path].move(by: (x, y), scale: (sx, sy)) }
            shapes[shape].strokeWidth *= average
        }
    }
}
