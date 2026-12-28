import Foundation
import PathRaster

public struct SvgRasterImage {
    public let width: Int, height: Int, bytesPerRow: Int
    public let pixels: [UInt8]

    public init?(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]) {
        guard (1 ... 65536).contains(width), (1 ... 65536).contains(height), (width * 4 ... 1 << 24).contains(bytesPerRow), pixels.count >= bytesPerRow * height else { return nil }
        (self.width, self.height, self.bytesPerRow, self.pixels) = (width, height, bytesPerRow, pixels)
    }
}

public struct SvgRasterColor {
    let red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha) }
}

final class SvgRasterCanvas {
    private static let tolerance = 0.04, workOfAPoint = 16, pixelsPerWork = SvgStore.pixelsPerWork

    private let width: Int, height: Int
    private var pixels: [UInt8], coverage: PathCoverage
    private var place: SvgPlace
    private var fillInk = SIMD4<Float>(0, 0, 0, 1), strokeInk = SIMD4<Float>(0, 0, 0, 1)
    private var line = PathStroke(width: 1, miterLimit: 10, cap: 0, join: 0)
    private var subpaths: [PathLine] = []
    private let store: SvgStore

    init?(size: CGSize, scale: CGFloat, mostWork: Int = 1 << 24) {
        let width = (size.width * scale).rounded(.up), height = (size.height * scale).rounded(.up)
        guard width.isFinite, height.isFinite, width >= 1, height >= 1, width <= 16384, height <= 16384, width * height <= 16_777_216 else { return nil }
        (self.width, self.height, store) = (Int(width), Int(height), SvgStore(mostWork: mostWork))
        pixels = [UInt8](repeating: 0, count: self.width * self.height * 4)
        coverage = PathCoverage(width: self.width, height: self.height)
        place = SvgPlace(x: 0, y: Double(height), across: Double(scale), down: -Double(scale))
    }

    var work: Int { store.work }

    func translate(_ x: CGFloat, _ y: CGFloat) { place = SvgPlace(x: place.x + Double(x) * place.across, y: place.y + Double(y) * place.down, across: place.across, down: place.down) }
    func scale(_ x: CGFloat, _ y: CGFloat) { place = SvgPlace(x: place.x, y: place.y, across: place.across * Double(x), down: place.down * Double(y)) }

    func clear(_ rect: CGRect) {}

    func fill(_ rect: CGRect, _ color: SvgRasterColor) {
        setInk(color, alpha: color.alpha, isStroke: false)
        beginPath()
        move(to: rect.origin)
        line(to: CGPoint(x: rect.maxX, y: rect.minY))
        line(to: CGPoint(x: rect.maxX, y: rect.maxY))
        line(to: CGPoint(x: rect.minX, y: rect.maxY))
        fillPath(isEvenOdd: false)
    }

    func setInk(white: CGFloat, alpha: CGFloat, isStroke: Bool) { setInk(SvgRasterColor(red: white, green: white, blue: white, alpha: alpha), alpha: alpha, isStroke: isStroke) }

    func setInk(_ color: SvgRasterColor?, alpha: CGFloat, isStroke: Bool) {
        let color = color ?? SvgRasterColor(red: 0, green: 0, blue: 0, alpha: 1), alpha = Float(max(0, min(1, alpha)))
        let ink = SIMD4(Float(color.blue) * alpha, Float(color.green) * alpha, Float(color.red) * alpha, alpha)
        if isStroke { strokeInk = ink } else { fillInk = ink }
    }

    func setLine(width: CGFloat, miterLimit: CGFloat, cap: Int32, join: Int32) { line = PathStroke(width: Double(width), miterLimit: Double(miterLimit), cap: cap, join: join) }

    func beginPath() { subpaths = [] }

    func move(to point: CGPoint) {
        guard allows(points: 1) else { return }
        subpaths.append(PathLine(point.placed(place)))
    }

    func line(to point: CGPoint) {
        guard !subpaths.isEmpty else { return move(to: point) }
        guard allows(points: 1) else { return }
        subpaths[subpaths.count - 1].add(point.placed(place))
    }

    func closePath() { if !subpaths.isEmpty { subpaths[subpaths.count - 1].isClosed = true } }

    func curve(_ first: CGPoint, _ second: CGPoint, to end: CGPoint) {
        if subpaths.isEmpty { move(to: first) }
        guard let start = subpaths.last?.points.last else { return }
        let bend = PathBend(start, first.placed(place), second.placed(place), end.placed(place), tolerance: Self.tolerance)
        guard allows(points: bend.parts) else { return }
        subpaths[subpaths.count - 1].add(bend)
    }

    func fillPath(isEvenOdd: Bool) {
        paint(subpaths.map(\.points), isEvenOdd: isEvenOdd, fillInk)
        subpaths = []
    }

    func strokePath() {
        let line = PathStroke(width: line.width * abs(place.across), miterLimit: line.miterLimit, cap: line.cap, join: line.join)
        guard let pieces = pieces(of: subpaths, line, tolerance: Self.tolerance) else { return }
        paint(pieces, isEvenOdd: false, strokeInk)
        subpaths = []
    }

    private func pieces(of paths: [PathLine], _ line: PathStroke, tolerance: Double) -> [[SvgPoint]]? {
        var pieces: [[SvgPoint]] = []
        for path in paths {
            let count = line.outline(path, tolerance: tolerance, room: store.lines / Self.workOfAPoint, into: &pieces)
            guard allows(points: count) else { return nil }
        }
        return pieces
    }

    func image() -> SvgRasterImage? { store.isFull ? nil : SvgRasterImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels) }

    private func paint(_ polygons: [[SvgPoint]], isEvenOdd: Bool, _ ink: SIMD4<Float>) {
        guard ink.w > 0, !store.isFull else { return }
        guard store.allows(lines: coverage.take(polygons, isEvenOdd: isEvenOdd)) else { return }
        let solid = ink.w < 1 ? nil : SIMD4<UInt8>(clamping: SIMD4<Int32>((ink * 255).rounded(.toNearestOrAwayFromZero)))
        var pixels = self.pixels
        self.pixels = []
        coverage.forEachRow { row, columns, values in
            guard allows(1 + columns.count / Self.pixelsPerWork) else { return }
            for column in columns where values[column] > 0 {
                let place = row * width + column, cover = min(1, values[column])
                if cover >= 1, let solid {
                    for channel in 0 ..< 4 { pixels[place * 4 + channel] = solid[channel] }
                } else if cover > 0 {
                    Self.blend(ink * cover, &pixels, at: place * 4)
                }
            }
        }
        self.pixels = pixels
    }

    private func allows(_ more: Int) -> Bool { store.allows(more) }

    private func allows(points: Int) -> Bool { store.allows(lines: points * Self.workOfAPoint) }

    private static func blend(_ ink: SIMD4<Float>, _ pixels: inout [UInt8], at index: Int) {
        let rest = 1 - ink.w
        for channel in 0 ..< 4 { pixels[index + channel] = UInt8(max(0, min(255, (ink[channel] * 255 + Float(pixels[index + channel]) * rest).rounded()))) }
    }

    func stamp(_ image: SvgRasterImage, in slot: CGRect, angle: CGFloat, isPattern: Bool) {
        let fit = min(slot.size.width / CGFloat(image.width), slot.size.height / CGFloat(image.height)), size = (x: Double(CGFloat(image.width) * fit), y: Double(CGFloat(image.height) * fit))
        guard size.x > 0, size.y > 0, size.x.isFinite, size.y.isFinite else { return }
        let start = slot.origin.placed(place), end = CGPoint(x: slot.maxX, y: slot.maxY).placed(place)
        let left = min(start.x, end.x), right = max(start.x, end.x), top = min(start.y, end.y), bottom = max(start.y, end.y)
        guard left < Double(width), right > 0, top < Double(height), bottom > 0 else { return }
        let sampler = SvgSampler(image, step: 1 / (abs(place.across) * Double(fit))), middle = (x: Double(slot.midX), y: Double(slot.midY)), sine = sin(Double(angle)), cosine = cos(Double(angle))
        let rows = Int(max(0, top)) ..< Int(min(Double(height), bottom).rounded(.up)), columns = Int(max(0, left)) ..< Int(min(Double(width), right).rounded(.up))
        guard allows(1 + rows.count * columns.count * sampler.samples * sampler.samples / Self.pixelsPerWork) else { return }
        for row in rows {
            let high = min(bottom, Double(row + 1)) - max(top, Double(row))
            for column in columns {
                let cover = high * (min(right, Double(column + 1)) - max(left, Double(column)))
                let x = (Double(column) + 0.5 - place.x) / place.across - middle.x, y = (Double(row) + 0.5 - place.y) / place.down - middle.y
                let u = (cosine * x + sine * y) / size.x + 0.5, v = (cosine * y - sine * x) / size.y + 0.5
                var color = sampler.color(u, v) * Float(cover)
                if isPattern { color = SIMD4(0, 0, 0, color.w) }
                if color.w > 0 { Self.blend(color, &pixels, at: (row * width + column) * 4) }
            }
        }
    }
}

struct SvgPlace {
    let x: Double, y: Double, across: Double, down: Double
}

typealias SvgPoint = PathPoint

private extension CGPoint {
    func placed(_ place: SvgPlace) -> SvgPoint { SvgPoint(place.x + Double(x) * place.across, place.y + Double(y) * place.down) }
}

struct SvgSampler {
    private let image: SvgRasterImage
    let samples: Int
    private let step: Double

    init(_ image: SvgRasterImage, step: Double) {
        self.image = image
        self.step = step.isFinite ? step : 1
        samples = Int(max(1, min(16, self.step.rounded(.up))))
    }

    func color(_ u: Double, _ v: Double) -> SIMD4<Float> {
        var sum = SIMD4<Float>.zero
        for row in 0 ..< samples {
            for column in 0 ..< samples {
                let x = u * Double(image.width) + (Double(column) + 0.5 - Double(samples) / 2) * step / Double(samples), y = v * Double(image.height) + (Double(row) + 0.5 - Double(samples) / 2) * step / Double(samples)
                sum += smooth(x - 0.5, y - 0.5)
            }
        }
        return sum / Float(samples * samples)
    }

    private func smooth(_ x: Double, _ y: Double) -> SIMD4<Float> {
        guard x > -1, y > -1, x < Double(image.width), y < Double(image.height) else { return .zero }
        let left = x.rounded(.down), top = y.rounded(.down), fx = Float(x - left), fy = Float(y - top), column = Int(left), row = Int(top)
        let upper = pixel(column, row) * (1 - fx) + pixel(column + 1, row) * fx, lower = pixel(column, row + 1) * (1 - fx) + pixel(column + 1, row + 1) * fx
        return upper * (1 - fy) + lower * fy
    }

    private func pixel(_ x: Int, _ y: Int) -> SIMD4<Float> {
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return .zero }
        let start = y * image.bytesPerRow + x * 4
        return SIMD4(Float(image.pixels[start]), Float(image.pixels[start + 1]), Float(image.pixels[start + 2]), Float(image.pixels[start + 3])) / 255
    }
}
