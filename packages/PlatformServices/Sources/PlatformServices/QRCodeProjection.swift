struct QRCodeLine {
    let place: QRCodePoint
    let isAcross: Bool
    let position: Double
}

struct QRCodeProjection {
    let x: SIMD3<Double>
    let y: SIMD3<Double>
    let w: SIMD3<Double>

    var inverse: QRCodeProjection {
        @inline(__always)
        func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
            SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
        }
        let a = cross(y, w), b = cross(w, x), c = cross(x, y)
        return QRCodeProjection(x: SIMD3(a.x, b.x, c.x), y: SIMD3(a.y, b.y, c.y), w: SIMD3(a.z, b.z, c.z))
    }

    @inline(__always)
    func callAsFunction(_ point: QRCodePoint) -> QRCodePoint {
        let d = w.x * point.x + w.y * point.y + w.z
        return QRCodePoint(x.x * point.x + x.y * point.y + x.z, y.x * point.x + y.y * point.y + y.z) / d
    }

    @inline(__always)
    func depth(_ point: QRCodePoint) -> Double { w.x * point.x + w.y * point.y + w.z }
}

extension QRCodeProjection {
    private static let unknowns = 8

    init?(modulesFrom lines: [QRCodeLine], size: Int) {
        let count = lines.count
        guard count >= Self.unknowns else { return nil }
        let half = Double(size) / 2
        var ox = 0.0, oy = 0.0
        var li = 0
        while li < count {
            ox += lines[li].place.x
            oy += lines[li].place.y
            li &+= 1
        }
        ox /= Double(count)
        oy /= Double(count)
        var spread = 1e-9
        li = 0
        while li < count {
            let p = lines[li].place
            let dx = abs(p.x - ox), dy = abs(p.y - oy)
            if dx > spread { spread = dx }
            if dy > spread { spread = dy }
            li &+= 1
        }
        var matrix = [Double](repeating: 0, count: 72)
        li = 0
        while li < count {
            let line = lines[li]
            let px = (line.place.x - ox) / spread
            let py = (line.place.y - oy) / spread
            let pos = line.position / half - 1
            let s = line.isAcross ? 0 : 3
            let f3 = -pos * px, f4 = -pos * py
            let r0 = s * 9, r1 = (s &+ 1) * 9, r2 = (s &+ 2) * 9
            matrix[r0 &+ s] += px * px
            matrix[r0 &+ s &+ 1] += px * py
            matrix[r0 &+ s &+ 2] += px
            matrix[r0 &+ 6] += px * f3
            matrix[r0 &+ 7] += px * f4
            matrix[r0 &+ 8] += px * pos

            matrix[r1 &+ s] += py * px
            matrix[r1 &+ s &+ 1] += py * py
            matrix[r1 &+ s &+ 2] += py
            matrix[r1 &+ 6] += py * f3
            matrix[r1 &+ 7] += py * f4
            matrix[r1 &+ 8] += py * pos

            matrix[r2 &+ s] += px
            matrix[r2 &+ s &+ 1] += py
            matrix[r2 &+ s &+ 2] += 1
            matrix[r2 &+ 6] += f3
            matrix[r2 &+ 7] += f4
            matrix[r2 &+ 8] += pos

            matrix[54 &+ s] += f3 * px
            matrix[54 &+ s &+ 1] += f3 * py
            matrix[54 &+ s &+ 2] += f3
            matrix[54 &+ 6] += f3 * f3
            matrix[54 &+ 7] += f3 * f4
            matrix[54 &+ 8] += f3 * pos

            matrix[63 &+ s] += f4 * px
            matrix[63 &+ s &+ 1] += f4 * py
            matrix[63 &+ s &+ 2] += f4
            matrix[63 &+ 6] += f4 * f3
            matrix[63 &+ 7] += f4 * f4
            matrix[63 &+ 8] += f4 * pos
            li &+= 1
        }
        var col = 0
        while col < 8 {
            var pivot = col, best = abs(matrix[col * 9 &+ col])
            var r = col &+ 1
            while r < 8 {
                let v = abs(matrix[r * 9 &+ col])
                if v > best { best = v; pivot = r }
                r &+= 1
            }
            guard best > 1e-7 else { return nil }
            if pivot != col {
                let aBase = col * 9, bBase = pivot * 9
                var k = col
                while k < 9 {
                    let tmp = matrix[aBase &+ k]
                    matrix[aBase &+ k] = matrix[bBase &+ k]
                    matrix[bBase &+ k] = tmp
                    k &+= 1
                }
            }
            let pBase = col * 9, diag = matrix[pBase &+ col]
            r = 0
            while r < 8 {
                if r != col {
                    let rBase = r * 9
                    let factor = matrix[rBase &+ col] / diag
                    if factor != 0 {
                        var k = col
                        while k < 9 {
                            matrix[rBase &+ k] -= factor * matrix[pBase &+ k]
                            k &+= 1
                        }
                    }
                }
                r &+= 1
            }
            col &+= 1
        }
        let s0 = matrix[8] / matrix[0]
        let s1 = matrix[17] / matrix[10]
        let s2 = matrix[26] / matrix[20]
        let s3 = matrix[35] / matrix[30]
        let s4 = matrix[44] / matrix[40]
        let s5 = matrix[53] / matrix[50]
        let s6 = matrix[62] / matrix[60]
        let s7 = matrix[71] / matrix[70]
        @inline(__always)
        func unscaled(_ a: Double, _ b: Double, _ c: Double) -> SIMD3<Double> {
            SIMD3(a / spread, b / spread, c - (a * ox + b * oy) / spread)
        }
        let depth = unscaled(s6, s7, 1)
        self.init(x: (unscaled(s0, s1, s2) + depth) * half, y: (unscaled(s3, s4, s5) + depth) * half, w: depth)
    }
}
