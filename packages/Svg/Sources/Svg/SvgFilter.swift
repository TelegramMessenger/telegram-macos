import Foundation

struct SvgRect {
    static let everything = SvgRect(low: SvgPoint(repeating: -1e30), high: SvgPoint(repeating: 1e30))

    var low: SvgPoint, high: SvgPoint
    var size: SvgPoint { high - low }
    var isEmpty: Bool { !(high.x > low.x && high.y > low.y) }
    var corners: [SvgPoint] { [low, SvgPoint(high.x, low.y), high, SvgPoint(low.x, high.y)] }

    init(low: SvgPoint, high: SvgPoint) { (self.low, self.high) = (low, high) }

    init(around points: [SvgPoint]) {
        (low, high) = (points.first ?? .zero, points.first ?? .zero)
        for point in points { (low, high) = (SvgPoint(min(low.x, point.x), min(low.y, point.y)), SvgPoint(max(high.x, point.x), max(high.y, point.y))) }
    }

    func union(_ other: SvgRect) -> SvgRect { SvgRect(around: [low, high, other.low, other.high]) }
    func grown(_ reach: Double) -> SvgRect { SvgRect(low: low - reach, high: high + reach) }
    var orEverything: SvgRect { (low + high).sum().isFinite ? self : .everything }
}

func svgSize(_ point: SvgPoint) -> SvgPoint { SvgPoint(abs(point.x), abs(point.y)) }

private extension ArraySlice where Element == UInt8 {
    var amount: Float? { startsNumber(at: startIndex) ? Float(Swift.max(0, last == UInt8(ascii: "%") ? number / 100 : number)) : nil }

    var degrees: Float {
        let factor = [("grad", 0.9), ("rad", 180 / Double.pi), ("turn", 360)].first { reversed().starts(with: $0.0.utf8.reversed()) }?.1 ?? 1
        return Float(number * factor)
    }
}

struct SvgFrameOfUnits {
    let isBox: Bool, box: SvgRect, view: SvgPoint, fontSize: Float

    func length(_ value: SvgText?, isHigh: Bool) -> Double? {
        guard let value, value.startsNumber(at: value.startIndex) else { return nil }
        let result = Double(value.pixels(fontSize: fontSize, from: 0, of: isBox ? 1 : Float(isHigh ? view.y : view.x)))
        return result.isFinite ? result : nil
    }

    func rect(or standard: SvgRect, _ value: (String) -> SvgText?) -> SvgRect {
        func part(_ name: String, isHigh: Bool) -> Double? {
            length(value(name), isHigh: isHigh).map { value in isBox ? value * (isHigh ? box.size.y : box.size.x) : value }
        }
        let start = isBox ? box.low : .zero, low = SvgPoint(part("x", isHigh: false).map { $0 + start.x } ?? standard.low.x, part("y", isHigh: true).map { $0 + start.y } ?? standard.low.y)
        return SvgRect(low: low, high: low + SvgPoint(part("width", isHigh: false) ?? standard.size.x, part("height", isHigh: true) ?? standard.size.y))
    }
}

struct SvgRecipe {
    private(set) var steps: [SvgEffect] = []
    private var rects: [SvgRect] = [], names: [SvgText: Int] = [:]
    private let units: SvgFrameOfUnits, rect: SvgRect?, scale: SvgPoint, origin: SvgPoint, room: SvgBox, mostBlur: Double

    init(_ units: SvgFrameOfUnits, _ rect: SvgRect?, scale: SvgPoint, origin: SvgPoint, room: SvgBox, mostBlur: Double) { (self.units, self.rect, self.scale, self.origin, self.room, self.mostBlur) = (units, rect, scale, origin, room, mostBlur) }

    var region: SvgBox { rect.map(box) ?? room }

    private func box(_ rect: SvgRect) -> SvgBox {
        if rect.isEmpty { return SvgBox(0 ..< 0, 0 ..< 0) }
        let sides = SvgRect(around: rect.corners.map { $0 * scale + origin }), slack = 0.001
        return SvgBox(from: SvgPoint((sides.low.x + slack).rounded(.down), (sides.low.y + slack).rounded(.down)), to: SvgPoint((sides.high.x - slack).rounded(.up), (sides.high.y - slack).rounded(.up))).clamped(to: room)
    }

    private func source(_ name: SvgText?) -> SvgEffect.Source {
        let last = steps.isEmpty ? SvgEffect.Source.graphic : .step(steps.count - 1)
        guard let name, !name.isEmpty else { return last }
        if name.elementsEqual("SourceGraphic".utf8) { return .graphic }
        if name.elementsEqual("SourceAlpha".utf8) { return .alpha }
        return names[name].map { .step($0) } ?? last
    }

    private func rect(_ source: SvgEffect.Source) -> SvgRect? { if case let .step(step) = source { rects[step] } else { rect } }

    private mutating func add(_ kind: SvgEffect.Kind, _ sources: [SvgEffect.Source], _ rect: SvgRect?, isLinear: Bool) {
        steps.append(SvgEffect(kind: kind, sources: sources, box: rect.map { box($0).clamped(to: region) } ?? region, isLinear: isLinear))
        rects.append(rect ?? SvgRect(low: .zero, high: .zero))
    }

    private mutating func addBlur(of source: SvgEffect.Source, _ size: SvgPoint, _ rect: SvgRect?, isLinear: Bool) {
        add(.blur(min(mostBlur, size.x), isHigh: false), [source], rect, isLinear: isLinear)
        add(.blur(min(mostBlur, size.y), isHigh: true), [.step(steps.count - 1)], rect, isLinear: isLinear)
    }

    private mutating func addShadow(of source: SvgEffect.Source, _ blur: SvgPoint, _ offset: SvgPoint, _ tint: SvgTint, _ rect: SvgRect?, isLinear: Bool) {
        addBlur(of: source, blur * svgSize(scale), self.rect, isLinear: isLinear)
        add(.move(offset * scale), [.step(steps.count - 1)], self.rect, isLinear: isLinear)
        add(.tint(tint), [.step(steps.count - 1)], self.rect, isLinear: isLinear)
        add(.merge, [.step(steps.count - 1), source], rect, isLinear: isLinear)
    }

    private mutating func addShadow(_ values: SvgText, _ color: SvgTint) -> Bool {
        var lengths: [Double] = [], tints: [(place: Int, tint: SvgTint)] = [], rest = values, depth = 0
        while !rest.isEmpty {
            let end = rest.firstIndex { byte in
                depth += byte == UInt8(ascii: "(") ? 1 : byte == UInt8(ascii: ")") ? -1 : 0
                return depth == 0 && svgIsSpace(byte)
            } ?? rest.endIndex, word = rest[..<end], tint = word.isWord("currentcolor") ? color : svgTint(word)
            guard let length = tint == nil ? units.length(word, isHigh: false) : 0, lengths.count + tints.count < 4 else { return false }
            if let tint { tints.append((lengths.count, tint)) } else { lengths.append(length) }
            rest = rest[end...].trimmed
        }
        guard lengths.count == 2 || lengths.count == 3, tints.count < 2, tints.first.map({ $0.place == 0 || $0.place == lengths.count }) ?? true else { return false }
        addShadow(of: source(nil), SvgPoint(repeating: lengths.count > 2 ? max(0, lengths[2]) : 0), SvgPoint(lengths[0], lengths[1]), tints.first?.tint ?? color, rect, isLinear: false)
        return true
    }

    mutating func add(_ function: String, _ values: SvgText, _ color: SvgTint) -> Bool {
        let amount = values.amount ?? 1
        func matrix(_ rows: [[Float]]) -> SvgEffect.Kind { Self.colors(rows.flatMap { $0 }) }
        let kind: SvgEffect.Kind
        switch function {
        case "blur":
            let size = units.length(values, isHigh: false) ?? 0
            guard values.words.count < 2, size == 0 || size > 0 && values.last.map(svgIsDigit) == false else { return false }
            addBlur(of: source(nil), SvgPoint(repeating: size) * svgSize(scale), rect, isLinear: false)
            return true
        case "drop-shadow": return addShadow(values, color)
        case "brightness": kind = matrix([[amount, 0, 0, 0, 0], [0, amount, 0, 0, 0], [0, 0, amount, 0, 0], [0, 0, 0, 1, 0]])
        case "contrast":
            let gap = (1 - amount) / 2
            kind = matrix([[amount, 0, 0, 0, gap], [0, amount, 0, 0, gap], [0, 0, amount, 0, gap], [0, 0, 0, 1, 0]])
        case "invert":
            let part = min(1, amount), slope = 1 - 2 * part
            kind = matrix([[slope, 0, 0, 0, part], [0, slope, 0, 0, part], [0, 0, slope, 0, part], [0, 0, 0, 1, 0]])
        case "opacity": kind = matrix([[1, 0, 0, 0, 0], [0, 1, 0, 0, 0], [0, 0, 1, 0, 0], [0, 0, 0, min(1, amount), 0]])
        case "sepia":
            let part = 1 - min(1, amount), tone: [[Float]] = [[0.393, 0.769, 0.189], [0.349, 0.686, 0.168], [0.272, 0.534, 0.131]]
            kind = matrix(tone.enumerated().map { row, values in values.enumerated().map { $1 + ((row == $0 ? 1 : 0) - $1) * part } + [0, 0] } + [[0, 0, 0, 1, 0]])
        case "grayscale": kind = Self.colors(Self.saturation(1 - min(1, amount)))
        case "saturate": kind = Self.colors(Self.saturation(amount))
        case "hue-rotate": kind = Self.colors(Self.turn(values.degrees))
        default: return false
        }
        add(kind, [source(nil)], rect, isLinear: false)
        return true
    }

    mutating func add(_ element: SvgTree.Element, _ parts: [SvgTree.Element], _ look: SvgLook) -> Bool {
        let source = source(element["in"]), second = self.source(element["in2"]), numbers = { (name: String) in element[name].flatMap { $0.contains(where: Self.breaksNumbers) ? nil : $0.numbers.map { $0.value.isFinite ? $0.value : 0 } } ?? [] }
        func pair(_ name: String) -> SvgPoint {
            let values = numbers(name)
            return values.first.map { SvgPoint($0, values.count > 1 ? values[1] : $0) } ?? .zero
        }
        let size = units.isBox ? units.box.size * scale : scale, offset = SvgPoint(numbers("dx").first ?? 0, numbers("dy").first ?? 0)
        let tint = SvgTint(look.own.floodColor.tint(look.color) ?? .zero) * SvgTint(1, 1, 1, look.own.floodOpacity)
        var sources = [source], kind: SvgEffect.Kind?
        func word(_ name: String) -> String { element[name].map { String(decoding: $0.prefix(16), as: UTF8.self) } ?? "" }
        switch String(decoding: element.name.prefix(20), as: UTF8.self) {
        case "feGaussianBlur":
            let blur = pair("stdDeviation")
            addBlur(of: source, blur.replacing(with: 0, where: blur .< 0) * svgSize(size), area(element, sources), isLinear: look.isLinearFilter)
        case "feOffset": kind = .move(offset * size)
        case "feFlood": (kind, sources) = (.flood(tint), [])
        case "feMerge": (kind, sources) = (.merge, parts.filter { $0.isNamed("feMergeNode") }.map { self.source($0["in"]) })
        case "feTile": kind = .tile(rect(source).map { box($0).clamped(to: region) } ?? region)
        case "feBlend": (kind, sources) = (.blend(element["mode"].flatMap(SvgBlend.init) ?? .normal), [source, second])
        case "feComposite":
            let k = ["k1", "k2", "k3", "k4"].map { Float(numbers($0).first ?? 0) }
            (kind, sources) = (word("operator") == "arithmetic" ? .sum(SIMD4(k[0], k[1], k[2], k[3])) : .join(SvgEffect.Joint(rawValue: word("operator")) ?? .over), [source, second])
        case "feMorphology":
            let reach = pair("radius")
            kind = reach.min() < 0 || reach == .zero ? .merge : .spread(reach * svgSize(size), isWider: word("operator") == "dilate")
        case "feColorMatrix":
            let values = numbers("values").map(Float.init)
            switch word("type") {
            case "saturate": kind = Self.colors(Self.saturation(values.first ?? 1))
            case "hueRotate": kind = Self.colors(Self.turn(values.first ?? 0))
            case "luminanceToAlpha": kind = Self.colors([Float](repeating: 0, count: 15) + [0.2125, 0.7154, 0.0721, 0, 0])
            default: kind = values.count == 20 ? Self.colors(values) : .merge
            }
        case "feComponentTransfer":
            kind = .levels { ["B", "G", "R", "A"].map { letter in Self.levels(parts.last { $0.isNamed("feFunc" + letter) }) } }
        case "feDropShadow":
            let blur = element["stdDeviation"] == nil ? SvgPoint(2, 2) : pair("stdDeviation"), unit = units.isBox ? units.box.size : SvgPoint(1, 1)
            addShadow(of: source, blur.replacing(with: 0, where: blur .< 0) * unit, SvgPoint(numbers("dx").first ?? 2, numbers("dy").first ?? 2) * unit, tint, area(element, [source]), isLinear: look.isLinearFilter)
        case "feTurbulence", "feImage", "feDisplacementMap", "feConvolveMatrix", "feDiffuseLighting", "feSpecularLighting": return false
        default: return true
        }
        if let kind {
            var isTile = false
            if case .tile = kind { isTile = true }
            add(kind, sources, area(element, isTile ? [] : sources), isLinear: look.isLinearFilter)
        }
        if let name = element["result"] { names[name] = steps.count - 1 }
        return true
    }

    private func area(_ element: SvgTree.Element, _ sources: [SvgEffect.Source]) -> SvgRect? {
        guard let rect else { return nil }
        let rects = sources.map { self.rect($0) ?? rect }
        return units.rect(or: rects.dropFirst().reduce(rects.first ?? rect) { $0.union($1) }) { element[$0] }
    }

    private static func colors(_ rows: [Float]) -> SvgEffect.Kind {
        func column(_ index: Int) -> SIMD4<Float> { SIMD4(rows[10 + index], rows[5 + index], rows[index], rows[15 + index]) }
        return .colors([column(2), column(1), column(0), column(3), column(4)])
    }

    private static func saturation(_ s: Float) -> [Float] {
        [0.213 + 0.787 * s, 0.715 - 0.715 * s, 0.072 - 0.072 * s, 0, 0, 0.213 - 0.213 * s, 0.715 + 0.285 * s, 0.072 - 0.072 * s, 0, 0, 0.213 - 0.213 * s, 0.715 - 0.715 * s, 0.072 + 0.928 * s, 0, 0, 0, 0, 0, 1, 0]
    }

    private static func turn(_ degrees: Float) -> [Float] {
        let angle = degrees / 180 * svgPi, c = cos(angle), s = sin(angle)
        return [0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928, 0, 0, 0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283, 0, 0,
                0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072, 0, 0, 0, 0, 0, 1, 0]
    }

    private static func breaksNumbers(_ byte: UInt8) -> Bool { !(svgIsDigit(byte) || svgIsSpace(byte) || "+-.,eE".utf8.contains(byte)) }

    private static func levels(_ element: SvgTree.Element?) -> [Float] {
        let table = element?["tableValues"]?.numbers.map(\.value) ?? [], type = element?["type"].map { String(decoding: $0.prefix(16), as: UTF8.self) } ?? ""
        let line = ["slope", "intercept", "amplitude", "exponent", "offset"].map { name in element?[name].map(\.number) ?? (name == "intercept" || name == "offset" ? 0 : 1) }
        return (0 ..< 256).map { step in
            let value = Double(step) / 255
            var result = value
            switch type {
            case "table" where !table.isEmpty:
                let place = value * Double(table.count - 1), index = min(table.count - 1, Int(place)), next = min(table.count - 1, index + 1)
                result = table[index] + (table[next] - table[index]) * (place - Double(index))
            case "discrete" where !table.isEmpty: result = table[min(table.count - 1, Int(value * Double(table.count)))]
            case "linear": result = line[0] * value + line[1]
            case "gamma": result = line[2] * pow(value, line[3]) + line[4]
            default: break
            }
            return Float(max(0, min(1, result.isFinite ? result : 0)))
        }
    }
}
