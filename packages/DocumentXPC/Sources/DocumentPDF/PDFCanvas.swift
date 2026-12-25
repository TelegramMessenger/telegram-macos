import Foundation
import PathRaster

struct PDFContour {
    var points: [PDFPoint]
    var isClosed = false

    init(_ start: PDFPoint) { points = [start] }
    init(points: [PDFPoint], isClosed: Bool) { (self.points, self.isClosed) = (points, isClosed) }

    mutating func line(to end: PDFPoint) {
        let start = points[points.count - 1]
        let step: PDFPoint = (end - start) / 3
        points.append(start + step)
        points.append(end - step)
        points.append(end)
    }

    func flat(_ matrix: PDFMatrix, tolerance: Double, _ room: inout Int) -> PathLine {
        var from = matrix(points[0]), path = PathLine(from)
        for index in stride(from: 1, to: points.count - 2, by: 3) where room > 0 {
            let end = matrix(points[index + 2]), bend = PathBend(from, matrix(points[index]), matrix(points[index + 1]), end, tolerance: tolerance)
            room -= bend.parts
            path.add(bend)
            from = end
        }
        path.isClosed = isClosed
        return path
    }
}

enum PDFBlend: String {
    case normal = "Normal", multiply = "Multiply", screen = "Screen", overlay = "Overlay", darken = "Darken", lighten = "Lighten", dodge = "ColorDodge", burn = "ColorBurn", hardLight = "HardLight",
         softLight = "SoftLight", difference = "Difference", exclusion = "Exclusion", hue = "Hue", saturation = "Saturation", color = "Color", luminosity = "Luminosity"

    func mix(_ below: PDFColor, _ above: PDFColor) -> PDFColor {
        switch self {
        case .normal: return above
        case .multiply: return below * above
        case .screen: return below + above - below * above
        case .exclusion: return below + above - 2 * below * above
        case .hue: return Self.toned(Self.spread(above, Self.range(below)), Self.light(below))
        case .saturation: return Self.toned(Self.spread(below, Self.range(above)), Self.light(below))
        case .color: return Self.toned(above, Self.light(below))
        case .luminosity: return Self.toned(below, Self.light(above))
        default:
            var result = above
            for index in 0 ..< 3 { result[index] = single(below[index], above[index]) }
            return result
        }
    }

    private func single(_ below: Float, _ above: Float) -> Float {
        switch self {
        case .overlay: return Self.hard(above, below)
        case .hardLight: return Self.hard(below, above)
        case .darken: return min(below, above)
        case .lighten: return max(below, above)
        case .dodge: return below == 0 ? 0 : above >= 1 ? 1 : min(1, below / (1 - above))
        case .burn: return below >= 1 ? 1 : above <= 0 ? 0 : 1 - min(1, (1 - below) / above)
        case .difference: return abs(below - above)
        case .softLight:
            if above <= 0.5 { return below - (1 - 2 * above) * below * (1 - below) }
            let curve = below <= 0.25 ? ((16 * below - 12) * below + 4) * below : below.squareRoot()
            return below + (2 * above - 1) * (curve - below)
        default: return above
        }
    }

    private static func hard(_ below: Float, _ above: Float) -> Float { above <= 0.5 ? 2 * below * above : 1 - 2 * (1 - below) * (1 - above) }
    static func light(_ color: PDFColor) -> Float { 0.3 * color.x + 0.59 * color.y + 0.11 * color.z }
    private static func range(_ color: PDFColor) -> Float { max(color.x, color.y, color.z) - min(color.x, color.y, color.z) }

    private static func spread(_ color: PDFColor, _ range: Float) -> PDFColor {
        let low = min(color.x, color.y, color.z), size = max(color.x, color.y, color.z) - low
        return size > 0 ? (color - low) * (range / size) : PDFColor()
    }

    private static func toned(_ color: PDFColor, _ level: Float) -> PDFColor {
        var color = color + (level - light(color))
        let low = min(color.x, color.y, color.z), high = max(color.x, color.y, color.z)
        if low < 0 { color = level + (color - level) * (level / (level - low)) }
        if high > 1 { color = level + (color - level) * ((1 - level) / (high - level)) }
        return color
    }
}

final class PDFClip {
    let left: Int, top: Int, right: Int, bottom: Int
    let values: [UInt8]?
    private let hold: PDFHold?
    var width: Int { max(0, right - left) }
    var isEmpty: Bool { left >= right || top >= bottom }

    init(left: Int, top: Int, right: Int, bottom: Int, values: [UInt8]? = nil, _ hold: PDFHold? = nil) {
        (self.left, self.top, self.right, self.bottom, self.values, self.hold) = (left, top, max(left, right), max(top, bottom), values, hold)
    }

    func meeting(left: Int, top: Int, right: Int, bottom: Int, _ budget: PDFBudget) -> PDFClip {
        let (x, y, end, last) = (max(self.left, left), max(self.top, top), min(self.right, right), min(self.bottom, bottom))
        guard let values, x < end, y < last else { return PDFClip(left: x, top: y, right: end, bottom: last) }
        guard let hold = budget.hold((end - x) * (last - y)), budget.spend(end - x, last - y) else { return .empty }
        var part: [UInt8] = []
        part.reserveCapacity((end - x) * (last - y))
        for row in y ..< last {
            let start = (row - self.top) * width - self.left
            part += values[start + x ..< start + end]
        }
        return PDFClip(left: x, top: y, right: end, bottom: last, values: part, hold)
    }

    static var empty: PDFClip { PDFClip(left: 0, top: 0, right: 0, bottom: 0) }
}

final class PDFSheet<Value> {
    let values: [Value]
    private let hold: PDFHold
    init(_ values: [Value], _ hold: PDFHold) { (self.values, self.hold) = (values, hold) }
}

enum PDFPaint {
    case solid(PDFColor)
    case shade((_ x: Double, _ y: Double) -> PDFColor)
}

final class PDFCanvas {
    static let tolerance = 0.08, mostPoints = 1 << 22

    let width: Int, height: Int
    private(set) var pixels: [UInt8]
    private var layers: [([UInt8], PDFHold)] = [], hold: PDFHold
    private let budget: PDFBudget

    init?(width: Int, height: Int, _ budget: PDFBudget) {
        guard let hold = budget.hold(width * height * 4), budget.spend(width, height) else { return nil }
        (self.width, self.height, self.budget, self.hold) = (width, height, budget, hold)
        pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    var whole: PDFClip { PDFClip(left: 0, top: 0, right: width, bottom: height) }

    func erase(_ color: UInt8) { pixels = [UInt8](repeating: color, count: pixels.count) }

    func flatten() {
        for place in stride(from: 0, to: pixels.count, by: 4) where pixels[place + 3] < 255 {
            let paper = 255 - pixels[place + 3]
            for channel in 0 ..< 4 { pixels[place + channel] = UInt8(min(255, Int(pixels[place + channel]) + Int(paper))) }
        }
    }

    func begin() -> Bool {
        guard layers.count < 6, let next = budget.hold(pixels.count), budget.spend(width, height) else { return false }
        layers.append((pixels, hold))
        hold = next
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        return true
    }

    func end() -> PDFSheet<UInt8> {
        let layer = PDFSheet(pixels, hold)
        if let last = layers.popLast() { (pixels, hold) = last }
        return layer
    }

    func lines(_ path: [PDFContour], _ matrix: PDFMatrix, tolerance: Double = PDFCanvas.tolerance) -> [PathLine] {
        var room = Self.mostPoints, lines: [PathLine] = []
        for contour in path {
            let before = room
            lines.append(contour.flat(matrix, tolerance: tolerance, &room))
            guard budget.spend(before - room + 1, 64), room > 0 else { return [] }
        }
        return lines
    }

    private static func area(_ polygons: [[PDFPoint]], _ clip: PDFClip) -> (left: Int, top: Int, right: Int, bottom: Int)? {
        var low = PDFPoint(.infinity, .infinity), high = -low
        for polygon in polygons {
            for point in polygon {
                low = PDFPoint(min(low.x, point.x), min(low.y, point.y))
                high = PDFPoint(max(high.x, point.x), max(high.y, point.y))
            }
        }
        guard low.x.isFinite, low.y.isFinite, high.x.isFinite, high.y.isFinite else { return nil }
        let left = max(Double(clip.left), low.x.rounded(.down)), top = max(Double(clip.top), low.y.rounded(.down))
        let right = min(Double(clip.right), high.x.rounded(.down) + 1), bottom = min(Double(clip.bottom), high.y.rounded(.down) + 1)
        return left < right && top < bottom ? (Int(left), Int(top), Int(right), Int(bottom)) : nil
    }

    private func scan(_ polygons: [[PDFPoint]], isEvenOdd: Bool, _ clip: PDFClip, _ visit: (_ row: Int, _ left: Int, _ columns: Range<Int>, _ cover: [Float]) -> Void) {
        guard let area = Self.area(polygons, clip) else { return }
        let origin = PDFPoint(Double(area.left), Double(area.top))
        var coverage = PathCoverage(width: area.right - area.left, height: area.bottom - area.top)
        let rows = coverage.take(polygons.map { $0.map { $0 - origin } }, isEvenOdd: isEvenOdd)
        guard budget.spend(rows, 96) else { return }
        coverage.forEachRow { row, columns, cover in visit(area.top + row, area.left, columns, cover) }
    }

    func fill(_ polygons: [[PDFPoint]], isEvenOdd: Bool, _ paint: PDFPaint, alpha: Float, blend: PDFBlend, _ clip: PDFClip, _ mask: PDFSheet<UInt8>?) {
        guard !clip.isEmpty, alpha > 0 else { return }
        var pixels = self.pixels
        self.pixels = []
        let mask = mask?.values
        var cost = blend == .normal ? 1 : 4
        if case .shade = paint { cost += 8 }
        scan(polygons, isEvenOdd: isEvenOdd, clip) { row, start, columns, cover in
            guard budget.spend(columns.count, cost) else { return }
            let line = row * width + start, veil = (row - clip.top) * clip.width + start - clip.left
            if case let .solid(color) = paint, blend == .normal, clip.values == nil, mask == nil {
                let strength = color.w * alpha
                let solid = SIMD4<UInt8>(Self.byte(color.x), Self.byte(color.y), Self.byte(color.z), 255)
                for column in columns where cover[column] > 0 {
                    let share = min(1, cover[column]) * strength, place = (line + column) * 4
                    if share >= 0.999 {
                        for channel in 0 ..< 4 { pixels[place + channel] = solid[channel] }
                    } else {
                        Self.put(color, share, &pixels, place)
                    }
                }
                return
            }
            for column in columns where cover[column] > 0 {
                var share = min(1, cover[column]) * alpha
                if let values = clip.values { share *= Float(values[veil + column]) / 255 }
                if let mask { share *= Float(mask[line + column]) / 255 }
                guard share > 0 else { continue }
                let color: PDFColor
                switch paint {
                case let .solid(value): color = value
                case let .shade(shade): color = shade(Double(start + column) + 0.5, Double(row) + 0.5)
                }
                share *= color.w
                guard share > 0 else { continue }
                if blend == .normal { Self.put(color, share, &pixels, (line + column) * 4) } else { Self.put(color, share, blend, &pixels, (line + column) * 4) }
            }
        }
        self.pixels = pixels
    }

    private static func byte(_ value: Float) -> UInt8 { UInt8(max(0, min(255, (value * 255).rounded()))) }

    private static func put(_ color: PDFColor, _ share: Float, _ pixels: inout [UInt8], _ place: Int) {
        let below = SIMD4<Float>(Float(pixels[place]), Float(pixels[place + 1]), Float(pixels[place + 2]), Float(pixels[place + 3]))
        var above = color
        above.w = 1
        store(above * (share * 255) + below * (1 - share), &pixels, place)
    }

    private static func put(_ color: PDFColor, _ share: Float, _ blend: PDFBlend, _ pixels: inout [UInt8], _ place: Int) {
        let below = SIMD4<Float>(Float(pixels[place]), Float(pixels[place + 1]), Float(pixels[place + 2]), Float(pixels[place + 3])) / 255
        let plain = below.w > 0 ? (below / below.w).clamped(lowerBound: .zero, upperBound: .one) : below
        var above = color * (1 - below.w) + blend.mix(plain, color).clamped(lowerBound: .zero, upperBound: .one) * below.w
        above.w = 1
        store((above * share + below * (1 - share)) * 255, &pixels, place)
    }

    private static func store(_ color: SIMD4<Float>, _ pixels: inout [UInt8], _ place: Int) {
        let bytes = SIMD4<Int32>((color + 0.5).clamped(lowerBound: .zero, upperBound: SIMD4(repeating: 255)))
        for channel in 0 ..< 4 { pixels[place + channel] = UInt8(truncatingIfNeeded: bytes[channel]) }
    }

    func lay(_ layer: PDFSheet<UInt8>, alpha: Float, blend: PDFBlend, _ clip: PDFClip, _ mask: PDFSheet<UInt8>?) {
        guard !clip.isEmpty, budget.spend(clip.width * (clip.bottom - clip.top), blend == .normal ? 2 : 6) else { return }
        let layer = layer.values, mask = mask?.values
        for row in clip.top ..< clip.bottom {
            for column in clip.left ..< clip.right {
                let index = row * width + column, place = index * 4, opacity = layer[place + 3]
                guard opacity > 0 else { continue }
                var share = alpha * Float(opacity) / 255
                if let values = clip.values { share *= Float(values[(row - clip.top) * clip.width + column - clip.left]) / 255 }
                if let mask { share *= Float(mask[index]) / 255 }
                guard share > 0 else { continue }
                let color = PDFColor(Float(layer[place]), Float(layer[place + 1]), Float(layer[place + 2]), Float(opacity)) / Float(opacity)
                if blend == .normal { Self.put(color, share, &pixels, place) } else { Self.put(color, share, blend, &pixels, place) }
            }
        }
    }

    func clip(_ polygons: [[PDFPoint]], isEvenOdd: Bool, _ clip: PDFClip) -> PDFClip {
        guard let area = Self.area(polygons, clip) else { return .empty }
        let part = clip.meeting(left: area.left, top: area.top, right: area.right, bottom: area.bottom, budget)
        if polygons.count == 1, Self.isBox(polygons[0]) {
            let xs = polygons[0].map(\.x), ys = polygons[0].map(\.y)
            let left = xs.min() ?? 0, right = xs.max() ?? 0, top = ys.min() ?? 0, bottom = ys.max() ?? 0
            func side(_ value: Double, _ limit: Int) -> Int { PDFCheck.nearest(value, 0 ... limit) }
            return part.meeting(left: side((left + 0.01).rounded(.down), width), top: side((top + 0.01).rounded(.down), height),
                                right: side((right - 0.01).rounded(.up), width), bottom: side((bottom - 0.01).rounded(.up), height), budget)
        }
        let size = part.width * (part.bottom - part.top)
        guard !part.isEmpty, let hold = budget.hold(size), budget.spend(size) else { return .empty }
        var values = [UInt8](repeating: 0, count: size)
        scan(polygons, isEvenOdd: isEvenOdd, part) { row, start, columns, cover in
            let line = (row - part.top) * part.width + start - part.left
            for column in columns where cover[column] > 0 {
                let share = min(1, cover[column]) * (part.values.map { Float($0[line + column]) } ?? 255)
                values[line + column] = UInt8(share.rounded())
            }
        }
        return PDFClip(left: part.left, top: part.top, right: part.right, bottom: part.bottom, values: values, hold)
    }

    private static func isBox(_ polygon: [PDFPoint]) -> Bool {
        var points = polygon
        if points.count == 5, points[0] == points[4] { points.removeLast() }
        guard points.count == 4 else { return false }
        func isNear(_ first: Double, _ second: Double) -> Bool { abs(first - second) < 1e-6 }
        let isAcross = isNear(points[0].y, points[1].y) && isNear(points[1].x, points[2].x) && isNear(points[2].y, points[3].y) && isNear(points[3].x, points[0].x)
        return isAcross || isNear(points[0].x, points[1].x) && isNear(points[1].y, points[2].y) && isNear(points[2].x, points[3].x) && isNear(points[3].y, points[0].y)
    }
}
