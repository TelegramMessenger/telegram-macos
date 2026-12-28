import Foundation
import PathRaster

extension PlatformFormulaDrawing {
    public func raster(scale: CGFloat, color: PlatformColor) -> PlatformImage? {
        let maximumDimension = 16_384, maximumPixels = 16 * 1024 * 1024, maximumMarks = 65_536
        guard scale.isFinite, scale > 0,
              color.components.count == 4, color.components.allSatisfy({ (0...1).contains($0) }),
              let width = Int(exactly: ceil(size.width * scale)), let height = Int(exactly: ceil(size.height * scale)),
              (1...maximumDimension).contains(width), (1...maximumDimension).contains(height),
              width * height <= maximumPixels, marks.count <= maximumMarks else { return nil }
        return font.raster(self, width: width, height: height, scale: scale, color: color)
    }
}

extension OpenTypeFormulaFont {
    func raster(_ drawing: PlatformFormulaDrawing, width: Int, height: Int, scale: CGFloat, color: PlatformColor) -> PlatformImage? {
        var canvas = FormulaCanvas(width: width, height: height, scale: scale, color: color)
        do {
            for mark in drawing.marks { try canvas.draw(mark, font: self) }
        } catch { return nil }
        guard let pixels = canvas.pixels() else { return nil }
        return PlatformImage(width: width, height: height, scale: scale, pixels: pixels)
    }
}

private struct FormulaCanvas {
    private enum Failure: Error { case invalid, tooComplex }
    private static let tolerance = 0.1
    private let height: Int, width: Int
    private let scale: CGFloat
    private let color: PlatformColor
    private var shapes: [[PathPoint]] = [], letters: [PlatformTextMask] = []
    private var fontSteps = 0, remainingWork = 1 << 23

    init(width: Int, height: Int, scale: CGFloat, color: PlatformColor) { (self.width, self.height, self.scale, self.color) = (width, height, scale, color) }

    func pixels() -> PlatformPixels? {
        let c = color.components.map(Float.init), ink = SIMD4(c[0], c[1], c[2], 1) * c[3] * 255
        var coverage = PathCoverage(width: width, height: height, lines: 4)
        guard coverage.take(shapes, isEvenOdd: false) <= remainingWork / 16 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        coverage.forEachRow { row, columns, values in
            for column in columns where values[column] > 0 {
                let pixel = ink * min(1, values[column]) + 0.5, place = (row * width + column) * 4
                for channel in 0..<4 { bytes[place + channel] = UInt8(pixel[channel]) }
            }
        }
        for mask in letters {
            for row in max(0, mask.y)..<max(0, mask.y, min(height, mask.y + mask.height)) {
                for column in max(0, mask.x)..<max(0, mask.x, min(width, mask.x + mask.width)) {
                    let index = (row - mask.y) * mask.width + column - mask.x, place = (row * width + column) * 4
                    let cover = Float(mask.bytes[mask.isRGBA ? index * 4 + 3 : index]) / 255
                    guard cover > 0 else { continue }
                    let remaining = 1 - (mask.isRGBA ? cover : c[3] * cover)
                    for channel in 0..<4 {
                        let source = mask.isRGBA ? Float(mask.bytes[index * 4 + channel]) : ink[channel] * cover
                        bytes[place + channel] = UInt8(min(255, source + Float(bytes[place + channel]) * remaining + 0.5))
                    }
                }
            }
        }
        return PlatformPixels(premultipliedRGBA: Data(bytes), colorSpace: color.space)
    }

    mutating func draw(_ mark: PlatformFormulaMark, font: OpenTypeFormulaFont) throws {
        switch mark {
        case let .glyphs(glyphs, offsets, size, stretch, at):
            guard glyphs.count == offsets.count, stretch.isFinite, stretch > 0 else { throw Failure.invalid }
            let unit = size / CGFloat(font.unitsPerEm)
            for (glyph, offset) in zip(glyphs, offsets) {
                let origin = CGPoint(x: at.x + stretch * offset.x, y: at.y + offset.y)
                try paint(glyph, font: font, origin: origin, unit: unit, stretch: stretch)
            }
        case let .text(text, size, at, origin):
            var point = CGPoint(x: origin.x + at.x, y: origin.y + at.y)
            guard let system = Platform.formulaText else { return _ = try paint(text, font: font, origin: point, size: size) }
            for piece in font.pieces(of: text, with: system) {
                point.x += piece.isForeign ? try paint(piece.text, with: system, origin: point, size: size) : try paint(piece.text, font: font, origin: point, size: size)
            }
        case let .line(from, to, thickness, round):
            var line = PathLine(try device(from)), pieces: [[PathPoint]] = []
            line.add(try device(to))
            let stroke = PathStroke(width: Double(thickness * scale), miterLimit: 10, cap: round ? 1 : 0, join: 0)
            guard stroke.width.isFinite, stroke.width >= 0 else { throw Failure.invalid }
            _ = stroke.outline(line, tolerance: Self.tolerance, room: remainingWork / 16, into: &pieces)
            try add(pieces.map { $0.reversed() })
        }
    }

    private mutating func paint(_ text: String, font: OpenTypeFormulaFont, origin: CGPoint, size: CGFloat) throws -> CGFloat {
        let unit = size / CGFloat(font.unitsPerEm)
        var advance = 0
        for scalar in text.unicodeScalars {
            let glyph = font.glyphIndex(for: scalar)
            guard let step = font.advance(of: glyph) else { throw Failure.invalid }
            try paint(glyph, font: font, origin: CGPoint(x: origin.x + CGFloat(advance) * unit, y: origin.y), unit: unit, stretch: 1)
            advance += step
        }
        return CGFloat(advance) * unit
    }

    private mutating func paint(_ text: String, with system: PlatformFormulaText, origin: CGPoint, size: CGFloat) throws -> CGFloat {
        guard let baseline = Int32(exactly: try device(origin).y.rounded()).map(Int.init) else { throw Failure.invalid }
        if let mask = system.mask(of: text, size: size, scale: scale, x: origin.x, color: color) {
            guard mask.bytes.count == mask.width * mask.height * (mask.isRGBA ? 4 : 1) else { throw Failure.invalid }
            remainingWork -= mask.bytes.count / 8
            guard remainingWork >= 0 else { throw Failure.tooComplex }
            letters.append(PlatformTextMask(x: mask.x, y: baseline + mask.y, width: mask.width, height: mask.height, bytes: mask.bytes, isRGBA: mask.isRGBA))
        }
        return system.width(of: text, size: size)
    }

    private func device(_ point: CGPoint) throws -> PathPoint {
        let point = PathPoint(Double(point.x * scale), Double(height) - Double(point.y * scale))
        guard point.x.isFinite, point.y.isFinite else { throw Failure.invalid }
        return point
    }

    private mutating func paint(_ glyph: UInt16, font: OpenTypeFormulaFont, origin: CGPoint, unit: CGFloat, stretch: CGFloat) throws {
        guard unit.isFinite, unit > 0, origin.x.isFinite, origin.y.isFinite,
              let path = font.outline(of: glyph, steps: &fontSteps) else { throw Failure.invalid }
        func point(_ p: CGPoint) throws -> PathPoint {
            try device(CGPoint(x: origin.x + unit * stretch * p.x, y: origin.y + unit * p.y))
        }
        var lines: [PathLine] = []
        for element in path {
            switch element {
            case let .move(p): lines.append(PathLine(try point(p)))
            case let .line(p):
                guard !lines.isEmpty else { throw Failure.invalid }
                lines[lines.count - 1].add(try point(p))
            case let .curve(a, b, p):
                guard let start = lines.last?.points.last else { throw Failure.invalid }
                lines[lines.count - 1].add(PathBend(start, try point(a), try point(b), try point(p), tolerance: Self.tolerance))
            }
        }
        let contours = lines.map(\.points)
        try add(contours.reduce(0) { $0 + PathStroke.area($1) } > 0 ? contours.map { $0.reversed() } : contours)
    }

    private mutating func add(_ contours: [[PathPoint]]) throws {
        remainingWork -= 8 * contours.reduce(0) { $0 + $1.count }
        guard remainingWork >= 0 else { throw Failure.tooComplex }
        shapes += contours
    }
}
