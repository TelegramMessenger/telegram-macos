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
        func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
            SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
        }
        let a = cross(y, w), b = cross(w, x), c = cross(x, y)
        return QRCodeProjection(x: SIMD3(a.x, b.x, c.x), y: SIMD3(a.y, b.y, c.y), w: SIMD3(a.z, b.z, c.z))
    }

    func callAsFunction(_ point: QRCodePoint) -> QRCodePoint {
        QRCodePoint(x.x * point.x + x.y * point.y + x.z, y.x * point.x + y.y * point.y + y.z) / depth(point)
    }

    func depth(_ point: QRCodePoint) -> Double { w.x * point.x + w.y * point.y + w.z }
}

extension QRCodeProjection {
    private static let unknowns = 8

    init?(modulesFrom lines: [QRCodeLine], size: Int) {
        guard lines.count >= Self.unknowns else { return nil }
        let unknowns = Self.unknowns, half = Double(size) / 2, origin = lines.reduce(QRCodePoint.zero) { $0 + $1.place } / Double(lines.count)
        let spread = lines.reduce(1e-9) { max($0, abs($1.place.x - origin.x), abs($1.place.y - origin.y)) }
        var rows = [[Double]](repeating: [Double](repeating: 0, count: unknowns + 1), count: unknowns)
        for line in lines {
            let place = (line.place - origin) / spread, position = line.position / half - 1, start = line.isAcross ? 0 : 3
            let factors = [(start, place.x), (start + 1, place.y), (start + 2, 1), (6, -position * place.x), (7, -position * place.y), (8, position)]
            for (row, factor) in factors.dropLast() {
                for (column, other) in factors { rows[row][column] += factor * other }
            }
        }
        for column in 0 ..< unknowns {
            guard let pivot = (column ..< unknowns).max(by: { abs(rows[$0][column]) < abs(rows[$1][column]) }), abs(rows[pivot][column]) > 1e-7 else { return nil }
            rows.swapAt(column, pivot)
            for row in 0 ..< unknowns where row != column {
                let factor = rows[row][column] / rows[column][column]
                for index in column ... unknowns { rows[row][index] -= factor * rows[column][index] }
            }
        }
        let solved = (0 ..< unknowns).map { rows[$0][unknowns] / rows[$0][$0] }
        func unscaled(_ a: Double, _ b: Double, _ c: Double) -> SIMD3<Double> { SIMD3(a / spread, b / spread, c - (a * origin.x + b * origin.y) / spread) }
        let depth = unscaled(solved[6], solved[7], 1)
        self.init(x: (unscaled(solved[0], solved[1], solved[2]) + depth) * half, y: (unscaled(solved[3], solved[4], solved[5]) + depth) * half, w: depth)
    }
}
