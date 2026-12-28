import Foundation
import PathRaster
import TelegramRust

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
        var input = Data(), points = 0, maskBytes = 0
        guard shapes.count <= 1 << 20, letters.count <= 65_536 else { return nil }
        func append<T: FixedWidthInteger>(_ value: T) { var word = value.littleEndian; Swift.withUnsafeBytes(of: &word) { input.append(contentsOf: $0) } }
        for word in [width, height, remainingWork, shapes.count, letters.count] { guard let number = UInt32(exactly: word) else { return nil }; append(number) }
        for value in color.components { append(Float(value).bitPattern) }
        for contour in shapes {
            points += contour.count; guard points <= 1 << 20 else { return nil }
            append(UInt32(contour.count))
            for point in contour { append(point.x.bitPattern); append(point.y.bitPattern) }
        }
        for mask in letters {
            maskBytes += mask.bytes.count
            guard maskBytes <= 64 * 1024 * 1024, let w = UInt32(exactly: mask.width), let h = UInt32(exactly: mask.height) else { return nil }
            append(Int64(mask.x)); append(Int64(mask.y)); append(w); append(h); append(UInt32(mask.isRGBA ? 1 : 0))
            input.append(contentsOf: mask.bytes)
        }
        var bytes = Data(count: width * height * 4)
        let result = input.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            bytes.withUnsafeMutableBytes { (target: UnsafeMutableRawBufferPointer) in
                guard let src = source.bindMemory(to: UInt8.self).baseAddress, let dst = target.bindMemory(to: UInt8.self).baseAddress else { return UInt32.max }
                return telegram_formula_raster(0, src, source.count, dst, target.count)
            }
        }
        return result == TELEGRAM_RUST_DONE ? PlatformPixels(premultipliedRGBA: bytes, colorSpace: color.space) : nil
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
