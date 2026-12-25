import Foundation

extension PlatformFormulaDrawing {
    public func raster(scale: CGFloat, color: PlatformColor) -> PlatformImage? {
        let maximumDimension = 16_384, maximumPixels = 16 * 1024 * 1024, maximumMarks = 65_536
        guard let font = font as? OpenTypeFormulaFont, scale.isFinite, scale > 0,
              color.components.count == 4, color.components.allSatisfy({ (0...1).contains($0) }),
              let width = Int(exactly: ceil(size.width * scale)), let height = Int(exactly: ceil(size.height * scale)),
              (1...maximumDimension).contains(width), (1...maximumDimension).contains(height),
              width * height <= maximumPixels, marks.count <= maximumMarks else { return nil }
        var canvas = FormulaCanvas(width: width, height: height, scale: scale)
        do {
            for mark in marks { try canvas.draw(mark, font: font) }
        } catch { return nil }
        return PlatformImage(width: width, height: height, scale: scale, pixels: canvas.pixels(color))
    }
}

private struct FormulaCanvas {
    private enum Failure: Error { case invalid, tooComplex }
    private static let samplesPerAxis = 4
    private static let flatness: CGFloat = 0.125
    private static let maximumDepth = 14
    private let width: Int
    private let height: Int
    private let scale: CGFloat
    private var mask: [UInt16]
    private var crossings: [(x: Int, winding: Int, next: Int)] = []
    private var firsts: [Int]
    private var rows = (first: Int.max, end: 0)
    private var fontSteps = 0
    private var remainingSteps = 1 << 20
    private var remainingPixels = 1 << 26

    init(width: Int, height: Int, scale: CGFloat) {
        self.width = width
        self.height = height
        self.scale = scale
        mask = .init(repeating: 0, count: width * height)
        firsts = .init(repeating: -1, count: height * Self.samplesPerAxis)
    }

    func pixels(_ color: PlatformColor) -> PlatformPixels {
        let c = color.components
        let samples = Self.samplesPerAxis * Self.samplesPerAxis
        let rgba = (0...samples).flatMap { count -> [UInt8] in
            let alpha = CGFloat(count) * c[3] * 255 / CGFloat(samples)
            return [c[0], c[1], c[2], 1].map { UInt8(($0 * alpha).rounded()) }
        }
        var bytes = [UInt8](repeating: 0, count: mask.count * 4)
        for index in mask.indices where mask[index] != 0 {
            let pixel = mask[index].nonzeroBitCount * 4
            for channel in 0..<4 { bytes[index * 4 + channel] = rgba[pixel + channel] }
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
            let unit = size / CGFloat(font.unitsPerEm)
            var advance = 0
            for scalar in text.unicodeScalars {
                let glyph = font.glyphIndex(for: scalar)
                guard let step = font.advance(of: glyph) else { throw Failure.invalid }
                let point = CGPoint(x: origin.x + at.x + CGFloat(advance) * unit, y: origin.y + at.y)
                try paint(glyph, font: font, origin: point, unit: unit, stretch: 1)
                advance += step
            }
        case let .line(from, to, thickness, round):
            try stroke(device(from), device(to), radius: thickness * scale / 2, round: round)
        }
    }

    private func device(_ point: CGPoint) throws -> CGPoint {
        let x = point.x * scale, y = CGFloat(height) - point.y * scale
        guard x.isFinite, y.isFinite else { throw Failure.invalid }
        return CGPoint(x: x, y: y)
    }

    private mutating func paint(_ glyph: UInt16, font: OpenTypeFormulaFont, origin: CGPoint, unit: CGFloat, stretch: CGFloat) throws {
        guard unit.isFinite, unit > 0, origin.x.isFinite, origin.y.isFinite,
              let path = font.outline(of: glyph, steps: &fontSteps) else { throw Failure.invalid }
        func point(_ p: CGPoint) throws -> CGPoint {
            try device(CGPoint(x: origin.x + unit * stretch * p.x, y: origin.y + unit * p.y))
        }
        var first = CGPoint(), current = CGPoint()
        for element in path {
            switch element {
            case let .move(p):
                try edge(current, first)
                first = try point(p)
                current = first
            case let .line(p):
                let end = try point(p)
                try edge(current, end)
                current = end
            case let .curve(a, b, p):
                let end = try point(p)
                try curve(current, point(a), point(b), end, depth: 0)
                current = end
            }
        }
        try edge(current, first)
        try fill()
    }

    private mutating func curve(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, depth: Int) throws {
        func bend(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
            max(abs(a.x - 2 * b.x + c.x), abs(a.y - 2 * b.y + c.y))
        }
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
        if max(bend(a, b, c), bend(b, c, d)) <= Self.flatness { return try edge(a, d) }
        guard depth < Self.maximumDepth else { throw Failure.tooComplex }
        let ab = mid(a, b), bc = mid(b, c), cd = mid(c, d)
        let left = mid(ab, bc), right = mid(bc, cd), center = mid(left, right)
        try curve(a, ab, left, center, depth: depth + 1)
        try curve(center, right, cd, d, depth: depth + 1)
    }

    private mutating func stroke(_ a: CGPoint, _ b: CGPoint, radius: CGFloat, round: Bool) throws {
        let dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
        guard radius.isFinite, radius >= 0, length.isFinite else { throw Failure.invalid }
        guard radius > 0 else { return }
        if length > 0 {
            let x = -dy / length * radius, y = dx / length * radius
            let p = CGPoint(x: a.x + x, y: a.y + y), q = CGPoint(x: b.x + x, y: b.y + y)
            let r = CGPoint(x: b.x - x, y: b.y - y), s = CGPoint(x: a.x - x, y: a.y - y)
            try edge(p, q)
            try edge(q, r)
            try edge(r, s)
            try edge(s, p)
            try fill()
        }
        if round {
            try cap(a, radius: radius)
            if !NSEqualPoints(a, b) { try cap(b, radius: radius) }
        }
    }

    private mutating func cap(_ center: CGPoint, radius: CGFloat) throws {
        let start = sample(center.y - radius, limit: height), end = sample(center.y + radius, limit: height)
        remainingSteps -= end - start
        guard remainingSteps >= 0 else { throw Failure.tooComplex }
        for row in start..<end {
            let y = ((CGFloat(row) + 0.5) / CGFloat(Self.samplesPerAxis) - center.y) / radius
            let dx = radius * sqrt(max(0, 1 - y * y))
            try span(row, sample(center.x - dx, limit: width), sample(center.x + dx, limit: width))
        }
    }

    private func sample(_ coordinate: CGFloat, limit: Int) -> Int {
        Int(ceil(min(CGFloat(limit), max(0, coordinate)) * CGFloat(Self.samplesPerAxis) - 0.5))
    }

    private mutating func edge(_ a: CGPoint, _ b: CGPoint) throws {
        let (low, high) = a.y < b.y ? (a, b) : (b, a)
        let start = sample(low.y, limit: height), end = sample(high.y, limit: height)
        remainingSteps -= 1 + end - start
        guard remainingSteps >= 0 else { throw Failure.tooComplex }
        guard start < end else { return }
        let dx = high.x - low.x, dy = high.y - low.y
        guard dx.isFinite, dy.isFinite else { throw Failure.invalid }
        rows = (min(rows.first, start), max(rows.end, end))
        for row in start..<end {
            let t = ((CGFloat(row) + 0.5) / CGFloat(Self.samplesPerAxis) - low.y) / dy
            let x = sample(low.x + t * dx, limit: width)
            var next = firsts[row], last = -1
            while next >= 0, crossings[next].x <= x { (last, next) = (next, crossings[next].next) }
            if last < 0 { firsts[row] = crossings.count } else { crossings[last].next = crossings.count }
            crossings.append((x, a.y < b.y ? 1 : -1, next))
        }
    }

    private mutating func fill() throws {
        for row in min(rows.first, rows.end)..<rows.end {
            var winding = 0, start = 0, next = firsts[row]
            firsts[row] = -1
            while next >= 0 {
                let edge = crossings[next]
                next = edge.next
                if winding == 0 { start = edge.x }
                winding += edge.winding
                if winding == 0 { try span(row, start, edge.x) }
            }
        }
        rows = (.max, 0)
        crossings.removeAll(keepingCapacity: true)
    }

    private mutating func span(_ row: Int, _ start: Int, _ end: Int) throws {
        guard start < end else { return }
        let n = Self.samplesPerAxis
        let first = start / n, last = (end - 1) / n, base = row / n * width
        remainingPixels -= last - first + 1
        guard remainingPixels >= 0 else { throw Failure.tooComplex }
        for x in first...last {
            let lo = max(start - n * x, 0), hi = min(end - n * x, n)
            let bits = (1 << hi) - (1 << lo)
            mask[base + x] |= UInt16(bits) << (row % n * n)
        }
    }
}
