import Foundation

private extension SIMD3 where Scalar: BinaryFloatingPoint {
    var lengthSquared: Scalar { dot(self) }
    var normalized: Self { self * (1 / lengthSquared.squareRoot()) }

    func dot(_ other: Self) -> Scalar {
        x * other.x + y * other.y + z * other.z
    }

    func cross(_ other: Self) -> Self {
        Self(y * other.z - z * other.y, z * other.x - x * other.z, x * other.y - y * other.x)
    }
}

private extension SIMD4 where Scalar == Float {
    func dot(_ other: Self) -> Float {
        (x * other.x + z * other.z) + (y * other.y + w * other.w)
    }
}

public struct DiamondMatrix {
    public var columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    public init(columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)) { self.columns = columns }

    public var transpose: DiamondMatrix {
        let (a, b, c, d) = columns
        return DiamondMatrix(columns: (SIMD4(a.x, b.x, c.x, d.x), SIMD4(a.y, b.y, c.y, d.y),
                                       SIMD4(a.z, b.z, c.z, d.z), SIMD4(a.w, b.w, c.w, d.w)))
    }

    public static func * (lhs: DiamondMatrix, rhs: DiamondMatrix) -> DiamondMatrix {
        let (a, b, c, d) = rhs.columns
        return DiamondMatrix(columns: (lhs * a, lhs * b, lhs * c, lhs * d))
    }

    public static func * (matrix: DiamondMatrix, vector: SIMD4<Float>) -> SIMD4<Float> {
        let start = matrix.columns.0 * vector.x + matrix.columns.1 * vector.y
        return start + matrix.columns.2 * vector.z + matrix.columns.3 * vector.w
    }
}

public extension SIMD2 where Scalar == Float {
    var diamondLength: Float { (self * self).sum().squareRoot() }
}

public struct DiamondLensHull {
    public let center: SIMD2<Float>, radius: Float, edges: [SIMD4<Float>]

    public init?(vertices: [SIMD4<Float>], transform: DiamondMatrix, halfSize: SIMD2<Float>) {
        func project(_ vertex: SIMD4<Float>) -> SIMD2<Float> {
            let p = transform * vertex
            return SIMD2(p.x, -p.y) / p.w * halfSize
        }
        let center = project(SIMD4(0, 0, 0, 1))
        var points = vertices.map { center + (project($0) - center) * 0.96 }
        let radius = points.reduce(Float(0)) { max($0, ($1 - center).diamondLength) }
        points.sort { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        func cross(_ origin: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
            return (a.x - origin.x) * (b.y - origin.y) - (a.y - origin.y) * (b.x - origin.x)
        }
        func half<S: Sequence>(_ ordered: S) -> [SIMD2<Float>] where S.Element == SIMD2<Float> {
            var chain: [SIMD2<Float>] = []
            for point in ordered {
                while chain.count >= 2 && cross(chain[chain.count - 2], chain[chain.count - 1], point) <= 0 { chain.removeLast() }
                chain.append(point)
            }
            return Array(chain.dropLast())
        }
        var hull = half(points) + half(points.reversed())
        guard hull.count >= 3 else { return nil }
        if hull.count > 128 {
            hull = (0 ..< 128).map { hull[$0 * hull.count / 128] }
        }
        var edges: [SIMD4<Float>] = []
        edges.reserveCapacity(hull.count)
        for i in hull.indices {
            let a = hull[i], b = hull[(i + 1) % hull.count]
            let d = b - a
            let normal = SIMD2(-d.y, d.x) / max(d.diamondLength, 0.0001)
            edges.append(SIMD4(normal.x, normal.y, -(normal * a).sum(), 0))
        }
        (self.center, self.radius, self.edges) = (center, radius, edges)
    }
}

public struct DiamondGeometry {
    public static let roundingRadius: Float = 0.055
    public static let crownRoundingRadius: Float = 0.32865
    public static let girdleRoundingRadius: Float = 0.073114
    public static let outlineBow: Float = 0.106987
    public struct Vertex {
        public var position: SIMD4<Float>
        public var normal: SIMD4<Float>
        public var surface: SIMD4<Float>
    }

    public private(set) var vertices: [Vertex] = []
    public private(set) var planes: [SIMD4<Float>] = []

    fileprivate init(vertices: [Vertex], planes: [SIMD4<Float>]) {
        self.vertices = vertices
        self.planes = planes
    }

    public init() {
        let girdle: [SIMD2<Float>] = [SIMD2(0.70024, 1), SIMD2(1, 0.70024),
            SIMD2(1, -0.70024), SIMD2(0.70024, -1), SIMD2(-0.70024, -1),
            SIMD2(-1, -0.70024), SIMD2(-1, 0.70024), SIMD2(-0.70024, 1)]
        let table: [SIMD2<Float>] = [SIMD2(0.498552, 0.631807), SIMD2(0.631807, 0.498552),
            SIMD2(0.631807, -0.498552), SIMD2(0.498552, -0.631807), SIMD2(-0.498552, -0.631807),
            SIMD2(-0.631807, -0.498552), SIMD2(-0.631807, 0.498552), SIMD2(-0.498552, 0.631807)]
        func ring(_ outline: [SIMD2<Float>], scale: Float, y: Float) -> [SIMD3<Float>] {
            outline.map { SIMD3($0.x * scale, y, $0.y * scale) }
        }

        func appendPlane(_ points: [SIMD3<Float>]) {
            var p = points
            var n = (p[1] - p[0]).cross(p[2] - p[0]).normalized
            let center = p.reduce(.zero, +) / Float(p.count)
            if n.dot(center - SIMD3(0, -0.12, 0)) < 0 {
                p.reverse()
                n = -n
            }
            planes.append(SIMD4(n, -n.dot(p[0])))
        }

        func appendBand(_ upper: [SIMD3<Float>], _ lower: [SIMD3<Float>]) {
            for i in upper.indices {
                let next = (i + 1) % upper.count
                appendPlane([upper[i], lower[i], lower[next], upper[next]])
            }
        }

        appendPlane(ring(table, scale: 0.965, y: 0.583526))
        appendBand(ring(table, scale: 1, y: 0.571526), ring(girdle, scale: 0.990, y: -0.081806))
        appendBand(ring(girdle, scale: 0.978, y: -0.151806), ring(girdle, scale: 0.025, y: -1.07157))
        vertices = DiamondRounding.mesh(planes: planes, radius: Self.roundingRadius)
    }
}

enum DiamondRounding {
    static let segments = 3
    static let edgeStep: Float = 0.40
    static let radialSteps = 2

    private struct Sample {
        let normal: SIMD3<Float>
        let material: SIMD3<Float>
    }

    private struct Edge: Hashable {
        let a: Int
        let b: Int
        init(_ a: Int, _ b: Int) { self.a = min(a, b); self.b = max(a, b) }
    }

    static func mesh(planes: [SIMD4<Float>], radius: Float, segments: Int = DiamondRounding.segments) -> [DiamondGeometry.Vertex] {
        precondition(radius > 0 && radius <= 0.08 && segments >= 3)
        let normals = planes.map { SIMD3($0.x, $0.y, $0.z) }
        let materials: [SIMD3<Float>] = planes.indices.map {
            $0 == 0 ? SIMD3(1, 0, 0) : ($0 <= 8 ? SIMD3(0, 1, 0) : SIMD3(0, 0, 1))
        }
        let doubleNormals = normals.map { SIMD3<Double>($0) }
        let offsets = planes.map { Double($0.w) + Double(radius) }
        let incidenceTolerance = 2e-6
        var corners: [SIMD3<Double>] = []

        for a in 0..<(planes.count - 2) {
            for b in (a + 1)..<(planes.count - 1) {
                for c in (b + 1)..<planes.count {
                    let na = doubleNormals[a], nb = doubleNormals[b], nc = doubleNormals[c]
                    let determinant = na.dot(nb.cross(nc))
                    if abs(determinant) < 1e-8 { continue }
                    let point = (-offsets[a] * nb.cross(nc)
                                 - offsets[b] * nc.cross(na)
                                 - offsets[c] * na.cross(nb)) / determinant
                    guard planes.indices.allSatisfy({ doubleNormals[$0].dot(point) + offsets[$0] < 2e-7 })
                    else { continue }
                    if !corners.contains(where: { ($0 - point).lengthSquared < 1e-10 }) {
                        corners.append(point)
                    }
                }
            }
        }
        var sharpPoints: [SIMD3<Float>] = []
        var insetDirections: [SIMD3<Float>] = []
        for corner in corners {
            let incident = planes.indices.filter { abs(doubleNormals[$0].dot(corner) + offsets[$0]) < incidenceTolerance }
            var inset = SIMD3<Double>.zero
            outer: for a in 0..<(incident.count - 2) {
                for b in (a + 1)..<(incident.count - 1) {
                    for c in (b + 1)..<incident.count {
                        let na = doubleNormals[incident[a]], nb = doubleNormals[incident[b]], nc = doubleNormals[incident[c]]
                        let determinant = na.dot(nb.cross(nc))
                        if abs(determinant) < 1e-8 { continue }
                        inset = (nb.cross(nc) + nc.cross(na) + na.cross(nb)) / determinant
                        break outer
                    }
                }
            }
            sharpPoints.append(SIMD3(corner + Double(radius) * inset))
            insetDirections.append(SIMD3(inset))
        }
        let radiusScale = radius / DiamondGeometry.roundingRadius
        let radii = sharpPoints.map { point -> Float in
            if point.y > 0.4 { return min(DiamondGeometry.crownRoundingRadius * radiusScale, 0.34) }
            if point.y > -0.5 { return DiamondGeometry.girdleRoundingRadius * radiusScale }
            return radius
        }
        let referencePoints = corners.map { SIMD3<Float>($0) }
        let points = sharpPoints.indices.map { sharpPoints[$0] - radii[$0] * insetDirections[$0] }

        func cyclicOrder(_ indices: [Int], values: [SIMD3<Float>], normal: SIMD3<Float>) -> [Int] {
            let center = indices.reduce(SIMD3<Float>.zero) { $0 + values[$1] } / Float(indices.count)
            let axis = abs(normal.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
            let u = axis.cross(normal).normalized, v = normal.cross(u)
            return indices.sorted {
                let a = values[$0] - center, b = values[$1] - center
                return atan2(a.dot(v), a.dot(u)) < atan2(b.dot(v), b.dot(u))
            }
        }

        var faces = [[Int]](repeating: [], count: planes.count)
        var incidentFaces = [[Int]](repeating: [], count: corners.count)
        var edgeFaces: [Edge: [Int]] = [:]
        for face in planes.indices {
            let indices = corners.indices.filter { abs(doubleNormals[face].dot(corners[$0]) + offsets[face]) < incidenceTolerance }
            guard indices.count >= 3 else { continue }
            faces[face] = cyclicOrder(Array(indices), values: referencePoints, normal: normals[face])
            for i in faces[face].indices {
                let a = faces[face][i], b = faces[face][(i + 1) % indices.count]
                incidentFaces[a].append(face)
                edgeFaces[Edge(a, b), default: []].append(face)
            }
        }
        precondition(!points.isEmpty && edgeFaces.values.allSatisfy { $0.count == 2 }, "Inset must remain a closed convex solid")

        func blendNormal(_ a: SIMD3<Float>, _ b: SIMD3<Float>, step: Int, count: Int) -> SIMD3<Float> {
            if step == 0 { return a }
            if step == count { return b }
            let t = Float(step) / Float(count)
            return (a * (1 - t) + b * t).normalized
        }

        func blend(_ a: Sample, _ b: Sample, step: Int, count: Int) -> Sample {
            let t = Float(step) / Float(count)
            return Sample(normal: blendNormal(a.normal, b.normal, step: step, count: count),
                          material: a.material * (1 - t) + b.material * t)
        }
        var arcs: [Edge: [Sample]] = [:]
        for adjacent in edgeFaces.values {
            let key = Edge(adjacent[0], adjacent[1])
            let a = Sample(normal: normals[key.a], material: materials[key.a])
            let b = Sample(normal: normals[key.b], material: materials[key.b])
            arcs[key] = (0...segments).map { blend(a, b, step: $0, count: segments) }
        }

        var result: [DiamondGeometry.Vertex] = []
        result.reserveCapacity(60000)
        func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, kind: Float, sector: Float = 0) -> DiamondGeometry.Vertex {
            DiamondGeometry.Vertex(position: SIMD4(p, 1), normal: SIMD4(n, 0), surface: SIMD4(0, 0, kind, sector))
        }
        func roundedVertex(_ index: Int, _ sample: Sample) -> DiamondGeometry.Vertex {
            var v = vertex(points[index] + radii[index] * sample.normal, sample.normal, kind: 3)
            v.surface.x = sample.material.x
            v.surface.y = sample.material.y
            return v
        }
        func triangle(_ a: DiamondGeometry.Vertex, _ b: DiamondGeometry.Vertex, _ c: DiamondGeometry.Vertex) {
            let pa = SIMD3(a.position.x, a.position.y, a.position.z)
            let pb = SIMD3(b.position.x, b.position.y, b.position.z)
            let pc = SIMD3(c.position.x, c.position.y, c.position.z)
            let cross = (pb-pa).cross(pc-pa)
            let outward = (pa + pb + pc) / 3 - SIMD3<Float>(0, -0.12, 0)
            if cross.dot(outward) > 0 { result.append(contentsOf: [a, b, c]) }
            else { result.append(contentsOf: [a, c, b]) }
        }
        func quad(_ a: DiamondGeometry.Vertex, _ b: DiamondGeometry.Vertex,
                  _ c: DiamondGeometry.Vertex, _ d: DiamondGeometry.Vertex) {
            triangle(a, b, c)
            triangle(a, c, d)
        }

        var edgeRows: [Edge: [[DiamondGeometry.Vertex]]] = [:]
        for edge in edgeFaces.keys.sorted(by: { $0.a == $1.a ? $0.b < $1.b : $0.a < $1.a }) {
            let adjacent = edgeFaces[edge]!
            let arc = arcs[Edge(adjacent[0], adjacent[1])]!
            let steps = max(1, Int(ceil((sharpPoints[edge.a] - sharpPoints[edge.b]).lengthSquared.squareRoot() / Self.edgeStep)))
            var rows: [[DiamondGeometry.Vertex]] = []
            for row in 0...steps {
                if row == 0 { rows.append(arc.map { roundedVertex(edge.a, $0) }); continue }
                if row == steps { rows.append(arc.map { roundedVertex(edge.b, $0) }); continue }
                let t = Float(row) / Float(steps)
                let smooth = t * t * (3 - 2 * t)
                let r = radii[edge.a] + (radii[edge.b] - radii[edge.a]) * smooth
                let dr = (radii[edge.b] - radii[edge.a]) * 6 * t * (1 - t)
                let inset = insetDirections[edge.a] + t * (insetDirections[edge.b] - insetDirections[edge.a])
                let center = sharpPoints[edge.a] + t * (sharpPoints[edge.b] - sharpPoints[edge.a]) - r * inset
                let tangent = sharpPoints[edge.b] - sharpPoints[edge.a]
                    - r * (insetDirections[edge.b] - insetDirections[edge.a]) - dr * inset
                let axis = arc.first!.normal.cross(arc.last!.normal).normalized
                rows.append(arc.enumerated().map { index, sample in
                    let along = tangent + dr * sample.normal
                    let across = axis.cross(sample.normal)
                    var normal = along.cross(across).normalized
                    if normal.dot(sample.normal) < 0 { normal = -normal }
                    if index == 0 || index == segments { normal = sample.normal }
                    var v = vertex(center + r * sample.normal, normal, kind: 3)
                    v.surface.x = sample.material.x
                    v.surface.y = sample.material.y
                    return v
                })
            }
            edgeRows[edge] = rows
            for row in 0..<steps {
                for i in 0..<segments {
                    quad(rows[row][i], rows[row+1][i], rows[row+1][i+1], rows[row][i+1])
                }
            }
        }

        for face in faces.indices where faces[face].count >= 3 {
            let n = normals[face]
            let kind: Float = face == 0 ? 0 : (face <= 8 ? 1 : 2)
            var rim: [DiamondGeometry.Vertex] = []
            for i in faces[face].indices {
                let a = faces[face][i], b = faces[face][(i+1) % faces[face].count]
                let edge = Edge(a, b)
                let adjacent = edgeFaces[edge]!
                let arcIndex = face == min(adjacent[0], adjacent[1]) ? 0 : segments
                let rows = edgeRows[edge]!
                let orderedRows = a < b ? rows : Array(rows.reversed())
                rim += orderedRows.dropLast().map { row in
                    let p = row[arcIndex].position
                    return vertex(SIMD3(p.x, p.y, p.z), n, kind: kind, sector: Float((face-1) % 8))
                }
            }
            let center = rim.reduce(SIMD4<Float>.zero) { $0 + $1.position } / Float(rim.count)
            let middle = vertex(SIMD3(center.x, center.y, center.z), n, kind: kind)
            for i in rim.indices { triangle(middle, rim[i], rim[(i+1) % rim.count]) }
        }

        let radialSteps = Self.radialSteps
        for corner in points.indices {
            let incident = incidentFaces[corner]
            guard incident.count >= 3 else { continue }
            let centerNormal = incident.reduce(SIMD3<Float>.zero) { $0 + normals[$1] }.normalized
            let centerMaterial = incident.reduce(SIMD3<Float>.zero) { $0 + materials[$1] } / Float(incident.count)
            let centerSample = Sample(normal: centerNormal, material: centerMaterial)
            let ordered = cyclicOrder(incident, values: normals, normal: centerNormal)
            let middle = roundedVertex(corner, centerSample)
            for i in ordered.indices {
                let a = ordered[i], b = ordered[(i+1) % ordered.count]
                let samples = arcs[Edge(a, b)]!
                let arc = a < b ? samples : Array(samples.reversed())
                for j in 0..<segments {
                    func sample(_ side: Int, _ row: Int) -> DiamondGeometry.Vertex {
                        roundedVertex(corner, blend(centerSample, arc[j+side], step: row, count: radialSteps))
                    }
                    triangle(middle, sample(0, 1), sample(1, 1))
                    for row in 1..<radialSteps {
                        quad(sample(0, row), sample(1, row), sample(1, row+1), sample(0, row+1))
                    }
                }
            }
        }
        return result.map { v in
            var v = v
            let x = v.position.x, z = v.position.z, bow = DiamondGeometry.outlineBow
            let a = 1 - bow * z * z, b = 1 - bow * x * x, c = -2 * bow * x * z
            v.position.x = x * a
            v.position.z = z * b
            let determinant = a * b - c * c
            let n = SIMD3((b * v.normal.x - c * v.normal.z) / determinant,
                          v.normal.y, (a * v.normal.z - c * v.normal.x) / determinant).normalized
            v.normal = SIMD4(n, 0)
            return v
        }
    }
}


public struct DiamondSparkleGeometry {
    public struct Anchor {
        public var position: SIMD4<Float>
        public var normal: SIMD4<Float>
    }

    static func anchors(on geometry: DiamondGeometry) -> [Anchor] {
        let reference = DiamondMath.rotation(x: DiamondMotion.referencePitch, y: 0)
        let projected = geometry.vertices.map { DiamondMath.cameraPoint(reference * $0.position) }
        let halfWidth = projected.reduce(Float(0)) { max($0, abs($1.x)) }
        let top = projected.reduce(-Float.infinity) { max($0, $1.y) }
        return (0..<8).map { instance in
            if instance == 0 {
                let scale = halfWidth / (447.9 * 0.75 / 2)
                let ray = DiamondMath.cameraRay(at: SIMD2(42.375 * scale, top - 105.075 * scale))
                let p = reference.transpose * ray.origin
                let d = reference.transpose * ray.direction
                guard let hit = intersect(geometry: geometry, origin: SIMD3(p.x, p.y, p.z),
                                         direction: SIMD3(d.x, d.y, d.z)) else {
                    preconditionFailure("The branded sparkle must lie on the front facet")
                }
                return hit
            }
            let angle = Float(instance) * .pi / 4 + .pi / 8
            let height: Float = instance % 3 == 0 ? 0.56 : (instance % 3 == 1 ? -0.02 : -0.54)
            let origin = SIMD3<Float>(0, height, 0)
            let direction = SIMD3<Float>(sin(angle), 0, cos(angle))
            let result = intersect(geometry: geometry, origin: origin, direction: direction)
            precondition(result != nil, "Sparkle anchor must intersect the diamond")
            return result!
        }
    }

    private static func intersect(geometry: DiamondGeometry, origin: SIMD3<Float>, direction: SIMD3<Float>) -> Anchor? {
        var nearest = Float.infinity
        var result: Anchor?
        for i in stride(from: 0, to: geometry.vertices.count, by: 3) {
            let a = geometry.vertices[i], b = geometry.vertices[i+1], c = geometry.vertices[i+2]
            func xyz(_ p: SIMD4<Float>) -> SIMD3<Float> { SIMD3(p.x, p.y, p.z) }
            let edge1 = xyz(b.position-a.position), edge2 = xyz(c.position-a.position)
            let cross = direction.cross(edge2)
            let determinant = edge1.dot(cross)
            if abs(determinant) < 1e-10 { continue }
            let offset = origin - xyz(a.position)
            let u = offset.dot(cross) / determinant
            let q = offset.cross(edge1)
            let v = direction.dot(q) / determinant
            let distance = edge2.dot(q) / determinant
            guard u >= -1e-5, v >= -1e-5, u+v <= 1.00001, distance > 0, distance < nearest else { continue }
            nearest = distance
            let normal = (xyz(a.normal)*(1-u-v) + xyz(b.normal)*u + xyz(c.normal)*v).normalized
            result = Anchor(position: SIMD4(origin + direction*distance, 1), normal: SIMD4(normal, 0))
        }
        return result
    }

    public struct HighlightInstance {
        public var position: SIMD4<Float>
        public var facing: SIMD4<Float>
        public var axisX: SIMD4<Float>
        public var axisY: SIMD4<Float>
    }

    public struct Reference {
        let anchors: [Anchor]
        private let appearance: DiamondStyle.Appearance
        private let events: [DiamondReferenceHighlights.Event]
        private let planes: [SIMD4<Float>]
        private let sourceScale: Float
        private let top: Float

        public init(geometry: DiamondGeometry, appearance: DiamondStyle.Appearance = .blue) {
            self.appearance = appearance
            let events = DiamondReferenceHighlights.events(for: appearance)
            self.events = events
            let model = DiamondMath.rotation(x: DiamondMotion.referencePitch, y: 0)
            let projected = geometry.vertices.map { DiamondMath.cameraPoint(model * $0.position) }
            let scale = projected.reduce(Float(0)) { max($0, abs($1.x)) } / (447.9 * 0.75 / 2)
            let top = projected.reduce(-Float.infinity) { max($0, $1.y) }
            self.sourceScale = scale
            self.top = top
            planes = geometry.planes
            anchors = events.map { event in
                let inverse = DiamondMath.rotation(x: DiamondMotion.referencePitch,
                    y: DiamondMotion.referenceYaw(time: (event.frame + 2) * (appearance == .white ? 3/121 : 1/60), appearance: appearance)).transpose
                let x = (event.position.x - 256) * scale
                let y = top + (141.85 - event.position.y) * scale
                let ray = DiamondMath.cameraRay(at: SIMD2(x, y))
                let p = inverse * ray.origin
                let d = inverse * ray.direction
                let direction = SIMD3(d.x, d.y, d.z)
                guard let hit = DiamondSparkleGeometry.intersect(geometry: geometry,
                    origin: SIMD3(p.x, p.y, p.z), direction: direction) else {
                    preconditionFailure("Reference flare must lie on the diamond: \(event.frame)")
                }
                return Anchor(position: hit.position - SIMD4(direction * 0.003, 0), normal: -d)
            }
        }

        public func smallInstances(at time: Float) -> [HighlightInstance] {
            var result: [HighlightInstance] = []
            result.reserveCapacity(3)
            for (i, event) in events.enumerated() {
                let scale = event.scale(at: time, appearance: appearance)
                guard scale > 0 else { continue }
                let anchor = anchors[i]
                result.append(HighlightInstance(position: anchor.position,
                    facing: SIMD4(anchor.normal.x, anchor.normal.y, anchor.normal.z, 1),
                    axisX: SIMD4(scale, 0, 0, 0), axisY: .zero))
            }
            return result
        }

        public func streakInstances(at time: Float) -> [HighlightInstance] {
            let inverse = DiamondMath.rotation(x: DiamondMotion.referencePitch,
                                               y: DiamondMotion.referenceYaw(time: time, appearance: appearance)).transpose
            let view = inverse * SIMD4<Float>(0, 0, 1, 0)
            return DiamondReferenceHighlights.streaks(at: time, appearance: appearance).map { streak in
                let cameraPoint = SIMD2((streak.center.x-256)*sourceScale, top+(141.85-streak.center.y)*sourceScale)
                let ray = DiamondMath.cameraRay(at: cameraPoint)
                let origin = inverse * ray.origin
                let direction = inverse * ray.direction
                var near: Float = 0, far: Float = 12
                for plane in planes {
                    let n = SIMD4(plane.x, plane.y, plane.z, 0)
                    let distance = n.dot(origin) + plane.w
                    let denominator = n.dot(direction)
                    if abs(denominator) < 0.000001 {
                        if distance > 0 { far = -1 }
                    } else if denominator < 0 { near = max(near, -distance / denominator) }
                    else { far = min(far, -distance / denominator) }
                }
                let distance = near <= far ? max(0, near - 0.003)
                    : (0.5 - ray.origin.z) / ray.direction.z
                let position = origin + direction * distance
                let depthScale = DiamondMath.cameraW(z: (inverse.transpose * position).z)
                func axis(_ a: SIMD2<Float>) -> SIMD4<Float> {
                    inverse * SIMD4(a.x*sourceScale*depthScale, -a.y*sourceScale*depthScale, 0, 0)
                }
                return HighlightInstance(position: position,
                    facing: SIMD4(view.x, view.y, view.z, streak.opacity),
                    axisX: axis(streak.axisX), axisY: axis(streak.axisY))
            }
        }
    }

    public struct Vertex {
        public var contours: SIMD4<Float>
        public var material: SIMD4<Float>
    }
    private struct Outline {
        var vertices: [SIMD2<Float>]
        var incoming: [SIMD2<Float>]
        var outgoing: [SIMD2<Float>]
        func sample(segment i: Int, t: Float) -> SIMD2<Float> {
            let j = (i + 1) % vertices.count
            let a = vertices[i], b = a + outgoing[i]
            let d = vertices[j], c = d + incoming[j]
            let s = 1 - t
            return a * (s*s*s) + b * (3*s*s*t) + c * (3*s*t*t) + d * (t*t*t)
        }
    }

    public let main: [Vertex]
    public let small: [Vertex]
    public let streakVertices: [Vertex]

    fileprivate init(main: [Vertex], small: [Vertex], streakVertices: [Vertex]) {
        self.main = main
        self.small = small
        self.streakVertices = streakVertices
    }

    public init() {
        func tessellate(_ wide: Outline, _ narrow: Outline, layer: Float) -> [Vertex] {
            var result: [Vertex] = []
            for segment in wide.vertices.indices {
                for step in 0..<16 {
                    let t0 = Float(step) / 16, t1 = Float(step + 1) / 16
                    for t in [Float(-1), t0, t1] {
                        let a = t < 0 ? SIMD2<Float>.zero : wide.sample(segment: segment, t: t)
                        let b = t < 0 ? SIMD2<Float>.zero : narrow.sample(segment: segment, t: t)
                        result.append(Vertex(contours: SIMD4(a.x, a.y, b.x, b.y),
                                             material: SIMD4(layer, 0, 0, 0)))
                    }
                }
            }
            return result
        }
        let centeredStreak = Outline(vertices: Self.streak.vertices.map { $0 - SIMD2(-3.2, -84.1) },
                                     incoming: Self.streak.incoming, outgoing: Self.streak.outgoing)
        streakVertices = tessellate(centeredStreak, centeredStreak, layer: 5)
        main = tessellate(Self.circle, Self.circle, layer: 0)
             + tessellate(Self.haloWide, Self.haloNarrow, layer: 1)
             + tessellate(Self.coreWide, Self.coreNarrow, layer: 2)
        let smallCircle = Outline(vertices: Self.circle.vertices.map { $0 * (256 / 108.5) },
                                  incoming: Self.circle.incoming.map { $0 * (256 / 108.5) },
                                  outgoing: Self.circle.outgoing.map { $0 * (256 / 108.5) })
        small = tessellate(smallCircle, smallCircle, layer: 3)
              + tessellate(Self.smallCore, Self.smallCore, layer: 4)
    }
    private static let coreWide = Outline(
        vertices: [SIMD2(1.3, -80.9), SIMD2(17.6, -39.5), SIMD2(38.9, -20.7), SIMD2(80.3, -3.1), SIMD2(38.9, 15.7), SIMD2(17.6, 37), SIMD2(0, 80.9), SIMD2(-17.6, 37), SIMD2(-38.9, 15.7), SIMD2(-80.3, -3.1), SIMD2(-38.9, -20.7), SIMD2(-16.3, -40.8)],
        incoming: [SIMD2(-6.3, 0), SIMD2(-6.3, -15.1), SIMD2(-11.3, -3.8), SIMD2(0, -6.3), SIMD2(13.8, -5), SIMD2(5, -11.3), SIMD2(6.3, 0), SIMD2(6.3, 16.3), SIMD2(11.3, 3.8), SIMD2(0, 7.5), SIMD2(-15.1, 5), SIMD2(-5, 11.3)],
        outgoing: [SIMD2(5, 0), SIMD2(3.8, 10), SIMD2(13.8, 5), SIMD2(0, 7.5), SIMD2(-11.3, 3.8), SIMD2(-6.3, 16.3), SIMD2(-6.3, 0), SIMD2(-3.8, -11.3), SIMD2(-16.3, -6.3), SIMD2(0, -6.3), SIMD2(11.3, -3.8), SIMD2(6.3, -16.3)])
    private static let coreNarrow = Outline(
        vertices: [SIMD2(1.3, -80.9), SIMD2(9, -23), SIMD2(20.8, -12.6), SIMD2(80.3, -3.1), SIMD2(20.8, 7.6), SIMD2(9, 19.4), SIMD2(0, 80.9), SIMD2(-10.5, 19.4), SIMD2(-22.3, 7.6), SIMD2(-80.3, -3.1), SIMD2(-22.3, -12.6), SIMD2(-9.8, -23.7)],
        incoming: [SIMD2(-6.3, 0), SIMD2(-3.5, -8.4), SIMD2(-6.3, -2.1), SIMD2(0, -6.3), SIMD2(7.7, -2.8), SIMD2(2.8, -6.3), SIMD2(6.3, 0), SIMD2(3.5, 9.1), SIMD2(6.3, 2.1), SIMD2(0, 7.5), SIMD2(-8.4, 2.8), SIMD2(-2.8, 6.3)],
        outgoing: [SIMD2(5, 0), SIMD2(2.1, 5.6), SIMD2(7.7, 2.8), SIMD2(0, 7.5), SIMD2(-6.3, 2.1), SIMD2(-3.5, 9.1), SIMD2(-6.3, 0), SIMD2(-2.1, -6.3), SIMD2(-9.1, -3.5), SIMD2(0, -6.3), SIMD2(6.3, -2.1), SIMD2(3.5, -9.1)])
    private static let haloWide = Outline(
        vertices: [SIMD2(1.8, -113.5), SIMD2(24.6, -55.4), SIMD2(54.6, -29), SIMD2(112.7, -4.4), SIMD2(54.6, 22), SIMD2(24.6, 51.9), SIMD2(0, 113.5), SIMD2(-24.6, 51.9), SIMD2(-54.6, 22), SIMD2(-112.7, -4.4), SIMD2(-54.6, -29), SIMD2(-22.9, -57.2)],
        incoming: [SIMD2(-8.8, 0), SIMD2(-8.8, -21.1), SIMD2(-15.8, -5.3), SIMD2(0, -8.8), SIMD2(19.4, -7), SIMD2(7, -15.8), SIMD2(8.8, 0), SIMD2(8.8, 22.9), SIMD2(15.8, 5.3), SIMD2(0, 10.6), SIMD2(-21.1, 7), SIMD2(-7, 15.8)],
        outgoing: [SIMD2(7, 0), SIMD2(5.3, 14.1), SIMD2(19.4, 7), SIMD2(0, 10.6), SIMD2(-15.8, 5.3), SIMD2(-8.8, 22.9), SIMD2(-8.8, 0), SIMD2(-5.3, -15.8), SIMD2(-22.9, -8.8), SIMD2(0, -8.8), SIMD2(15.8, -5.3), SIMD2(8.8, -22.9)])
    private static let haloNarrow = Outline(
        vertices: [SIMD2(1.8, -113.5), SIMD2(12.9, -32), SIMD2(29.5, -17.3), SIMD2(112.7, -4.4), SIMD2(29.5, 11), SIMD2(12.9, 27.7), SIMD2(0, 113.5), SIMD2(-14.5, 27.7), SIMD2(-31.1, 11), SIMD2(-112.7, -4.4), SIMD2(-31.1, -17.3), SIMD2(-13.5, -32.9)],
        incoming: [SIMD2(-8.8, 0), SIMD2(-4.9, -11.7), SIMD2(-8.8, -2.9), SIMD2(0, -8.8), SIMD2(10.7, -3.9), SIMD2(3.9, -8.8), SIMD2(8.8, 0), SIMD2(4.9, 12.7), SIMD2(8.8, 2.9), SIMD2(0, 10.6), SIMD2(-11.7, 3.9), SIMD2(-3.9, 8.8)],
        outgoing: [SIMD2(7, 0), SIMD2(2.9, 7.8), SIMD2(10.7, 3.9), SIMD2(0, 10.6), SIMD2(-8.8, 2.9), SIMD2(-4.9, 12.7), SIMD2(-8.8, 0), SIMD2(-2.9, -8.8), SIMD2(-12.7, -4.9), SIMD2(0, -8.8), SIMD2(8.8, -2.9), SIMD2(4.9, -12.7)])
    private static let circle = Outline(
        vertices: [SIMD2(108.5, 0), SIMD2(0, 108.5), SIMD2(-108.5, 0), SIMD2(0, -108.5)],
        incoming: [SIMD2(0, -59.9), SIMD2(59.9, 0), SIMD2(0, 59.9), SIMD2(-59.9, 0)],
        outgoing: [SIMD2(0, 59.9), SIMD2(-59.9, 0), SIMD2(0, -59.9), SIMD2(59.9, 0)])
    private static let smallCore = Outline(
        vertices: [SIMD2(0, -53.2), SIMD2(53.2, 0), SIMD2(0, 53.2), SIMD2(-53.2, 0)],
        incoming: [SIMD2(-3.1, 50.4), SIMD2(-50.8, -2.9), SIMD2(2.1, -49.7), SIMD2(50.1, 3.5)],
        outgoing: [SIMD2(2.5, 50.2), SIMD2(-50.8, 3.5), SIMD2(-3.1, -49.7), SIMD2(50.1, -2.7)])
    private static let streak = Outline(
        vertices: [SIMD2(-7.2, -261), SIMD2(349.5, -86.1), SIMD2(2.5, 89.6), SIMD2(-354.2, -85.3)],
        incoming: [SIMD2(-194.3, 0.2), SIMD2(-2.7, -96.8), SIMD2(194.3, -0.2), SIMD2(2.7, 96.8)],
        outgoing: [SIMD2(194.3, -0.2), SIMD2(2.7, 96.8), SIMD2(-194.3, 0.2), SIMD2(-2.7, -96.8)])
}

public struct DiamondSilhouette {
    fileprivate let widths: [Float]

    fileprivate init(widths: [Float]) {
        self.widths = widths
    }

    public init(geometry: DiamondGeometry) {
        let points = Array(Set(geometry.vertices.map(\.position)))
        widths = (0...90).map { i in
            let model = DiamondMath.rotation(x: DiamondMotion.referencePitch, y: Float(i) * .pi / 360)
            var left: Float = .infinity, right: Float = -.infinity
            for p in points {
                let x = DiamondMath.cameraPoint(model * p).x
                left = min(left, x)
                right = max(right, x)
            }
            return (right-left)/2
        }
    }

    public func horizontalScale(yaw: Float, pitch: Float) -> Float {
        let quadrant = abs(yaw.remainder(dividingBy: .pi / 2))
        let sample = min(90, quadrant * 360 / .pi)
        let i = min(89, Int(sample)), t = sample - Float(i)
        let a = widths[i], b = widths[i+1]
        let da = i == 0 ? 0 : (b - widths[i-1]) / 2
        let db = i == 89 ? 0 : (widths[i+2] - a) / 2
        let width = a + t * (da + t * (3*(b-a) - 2*da - db + t*(2*(a-b) + da + db)))
        let turn = sin(2 * quadrant)
        let targetWidth = widths[0] * (1 - 0.035 * turn * turn)
        let tilt = min(1, max(0, (abs(sin(pitch)) - sin(Float(0.25)))
            / (sin(Float(0.96)) - sin(Float(0.25)))))
        let reveal = tilt * tilt * (3 - 2 * tilt)
        return 1 + (targetWidth / width - 1) * (1 - reveal)
    }
}

public struct DiamondRenderData {
    public let geometry: DiamondGeometry
    public let sparkles: DiamondSparkleGeometry
    public let anchors: [DiamondSparkleGeometry.Anchor]
    public let silhouette: DiamondSilhouette
    public let facetProjection: SIMD4<Float>
    public let lensVertices: [SIMD4<Float>]

    public init() {
        let geometry = DiamondGeometry()
        self.geometry = geometry
        self.sparkles = DiamondSparkleGeometry()
        self.anchors = DiamondSparkleGeometry.anchors(on: geometry)
        self.silhouette = DiamondSilhouette(geometry: geometry)
        self.facetProjection = {
            let model = DiamondMath.rotation(x: DiamondMotion.referencePitch, y: 0)
            let points = geometry.vertices.map { DiamondMath.cameraPoint(model * $0.position) }
            let width = points.reduce(Float(0)) { max($0, abs($1.x)) }
            let top = points.reduce(-Float.infinity) { max($0, $1.y) }
            return SIMD4(cos(DiamondMotion.referencePitch), sin(DiamondMotion.referencePitch), 223.95 / width, top)
        }()
        self.lensVertices = {
            var seen = Set<SIMD3<Int32>>()
            return geometry.vertices.compactMap { vertex in
                let p = vertex.position
                let key = SIMD3<Int32>(Int32((p.x * 40).rounded()), Int32((p.y * 40).rounded()), Int32((p.z * 40).rounded()))
                return seen.insert(key).inserted ? p : nil
            }
        }()
    }

    private static let cacheVersion = 1
    private static var cacheURL: URL {
        return URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("GramDiamond_v\(self.cacheVersion)")
    }
    private static var cacheParameters: [Float] {
        return [
            Float(DiamondRounding.segments), DiamondRounding.edgeStep, Float(DiamondRounding.radialSteps),
            DiamondGeometry.roundingRadius, DiamondGeometry.crownRoundingRadius,
            DiamondGeometry.girdleRoundingRadius, DiamondGeometry.outlineBow,
            DiamondMotion.referencePitch, DiamondMath.cameraDistance, DiamondMath.cameraScale,
            Float(MemoryLayout<DiamondGeometry.Vertex>.stride), Float(MemoryLayout<DiamondSparkleGeometry.Vertex>.stride),
            Float(MemoryLayout<DiamondSparkleGeometry.Anchor>.stride), Float(MemoryLayout<SIMD4<Float>>.stride)
        ]
    }

    private struct Archive: Codable {
        let version: Int
        let parameters: [Float]
        let vertices: Data
        let planes: Data
        let mainSparkles: Data
        let smallSparkles: Data
        let streaks: Data
        let anchors: Data
        let widths: Data
        let facetProjection: Data
        let lensVertices: Data
    }

    private init(geometry: DiamondGeometry, sparkles: DiamondSparkleGeometry,
                 anchors: [DiamondSparkleGeometry.Anchor], silhouette: DiamondSilhouette,
                 facetProjection: SIMD4<Float>, lensVertices: [SIMD4<Float>]) {
        self.geometry = geometry
        self.sparkles = sparkles
        self.anchors = anchors
        self.silhouette = silhouette
        self.facetProjection = facetProjection
        self.lensVertices = lensVertices
    }

    public static func load() -> DiamondRenderData? {
        (try? Data(contentsOf: cacheURL, options: .mappedIfSafe)).flatMap(DiamondRenderData.init(archive:))
    }

    init?(archive data: Data) {
        guard data.count <= 16 * 1024 * 1024,
              let archive = try? PropertyListDecoder().decode(Archive.self, from: data),
              archive.version == Self.cacheVersion, archive.parameters == Self.cacheParameters,
              let vertices = Self.records(archive.vertices, 3, { DiamondGeometry.Vertex(position: $0[$1], normal: $0[$1 + 1], surface: $0[$1 + 2]) }), vertices.count.isMultiple(of: 3),
              let planes = Self.records(archive.planes, 1, { $0[$1] }), planes.count == 17,
              let main = Self.records(archive.mainSparkles, 2, { DiamondSparkleGeometry.Vertex(contours: $0[$1], material: $0[$1 + 1]) }), main.count.isMultiple(of: 3),
              let small = Self.records(archive.smallSparkles, 2, { DiamondSparkleGeometry.Vertex(contours: $0[$1], material: $0[$1 + 1]) }), small.count.isMultiple(of: 3),
              let streaks = Self.records(archive.streaks, 2, { DiamondSparkleGeometry.Vertex(contours: $0[$1], material: $0[$1 + 1]) }), streaks.count.isMultiple(of: 3),
              let anchors = Self.records(archive.anchors, 2, { DiamondSparkleGeometry.Anchor(position: $0[$1], normal: $0[$1 + 1]) }), anchors.count == 8,
              let widths = Self.floats(archive.widths), widths.count == 91,
              widths.allSatisfy({ $0.isFinite && $0 > 0 }),
              let projection = Self.records(archive.facetProjection, 1, { $0[$1] }), projection.count == 1,
              projection[0].x.isFinite, projection[0].y.isFinite, projection[0].z.isFinite, projection[0].z > 0, projection[0].w.isFinite,
              let lensVertices = Self.records(archive.lensVertices, 1, { $0[$1] }), lensVertices.count <= vertices.count else {
            return nil
        }
        self.init(
            geometry: DiamondGeometry(vertices: vertices, planes: planes),
            sparkles: DiamondSparkleGeometry(main: main, small: small, streakVertices: streaks),
            anchors: anchors, silhouette: DiamondSilhouette(widths: widths),
            facetProjection: projection[0], lensVertices: lensVertices
        )
    }

    func archived() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(Archive(
            version: Self.cacheVersion, parameters: Self.cacheParameters,
            vertices: Self.bytes(geometry.vertices.flatMap { [$0.position, $0.normal, $0.surface] }), planes: Self.bytes(geometry.planes),
            mainSparkles: Self.bytes(sparkles.main.flatMap { [$0.contours, $0.material] }), smallSparkles: Self.bytes(sparkles.small.flatMap { [$0.contours, $0.material] }),
            streaks: Self.bytes(sparkles.streakVertices.flatMap { [$0.contours, $0.material] }), anchors: Self.bytes(anchors.flatMap { [$0.position, $0.normal] }),
            widths: Self.bytes(silhouette.widths), facetProjection: Self.bytes([facetProjection]),
            lensVertices: Self.bytes(lensVertices)
        ))
    }

    public func store() {
        DispatchQueue.global(qos: .utility).async {
            do {
                let data = try self.archived()
                let url = Self.cacheURL
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                try data.write(to: url, options: .atomic)
            } catch {
            }
        }
    }

    private static func bytes(_ vectors: [SIMD4<Float>]) -> Data {
        bytes(vectors.flatMap { [$0.x, $0.y, $0.z, $0.w] })
    }

    private static func bytes(_ floats: [Float]) -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(floats.count * 4)
        for float in floats {
            for shift in stride(from: 0, to: 32, by: 8) { bytes.append(UInt8(truncatingIfNeeded: float.bitPattern >> shift)) }
        }
        return Data(bytes)
    }

    private static func floats(_ data: Data) -> [Float]? {
        let bytes = [UInt8](data)
        guard !bytes.isEmpty, bytes.count.isMultiple(of: 4) else { return nil }
        return stride(from: 0, to: bytes.count, by: 4).map {
            Float(bitPattern: UInt32(bytes[$0]) | UInt32(bytes[$0 + 1]) << 8 | UInt32(bytes[$0 + 2]) << 16 | UInt32(bytes[$0 + 3]) << 24)
        }
    }

    private static func records<T>(_ data: Data, _ size: Int, _ record: ([SIMD4<Float>], Int) -> T) -> [T]? {
        guard let floats = floats(data), floats.count.isMultiple(of: size * 4) else { return nil }
        let vectors = stride(from: 0, to: floats.count, by: 4).map { SIMD4(floats[$0], floats[$0 + 1], floats[$0 + 2], floats[$0 + 3]) }
        return stride(from: 0, to: vectors.count, by: size).map { record(vectors, $0) }
    }
}

public enum DiamondMath {
    public static let cameraDistance: Float = 6
    public static let cameraScale: Float = 0.948985

    public static func cameraW(z: Float) -> Float {
        (1 - z / cameraDistance) / cameraScale
    }

    public static func cameraPoint(_ world: SIMD4<Float>) -> SIMD2<Float> {
        SIMD2(world.x, world.y) / cameraW(z: world.z)
    }

    public static func cameraRay(at point: SIMD2<Float>) -> (origin: SIMD4<Float>, direction: SIMD4<Float>) {
        (SIMD4(0, 0, cameraDistance, 1),
         SIMD4(SIMD3(point.x / cameraScale, point.y / cameraScale, -cameraDistance).normalized, 0))
    }

    public static func rotation(x: Float, y: Float) -> DiamondMatrix {
        let (sinX, cosX, sinY, cosY) = (sin(x), cos(x), sin(y), cos(y))
        return DiamondMatrix(columns: (
            SIMD4(cosY, sinX * sinY, -cosX * sinY, 0), SIMD4(0, cosX, sinX, 0),
            SIMD4(sinY, -sinX * cosY, cosX * cosY, 0), SIMD4(0, 0, 0, 1)
        ))
    }

    public static func projection(aspect: Float, zoom: Float, perspective: Bool = true) -> DiamondMatrix {
        let halfHeight = Float(1.52) / zoom * max(1, 1 / max(aspect, 0.01))
        let halfWidth = halfHeight * aspect
        if perspective {
            let w0 = 1 / cameraScale, wz = -w0 / cameraDistance
            let framing = 0.12 / halfHeight
            return DiamondMatrix(columns: (
                SIMD4(1 / halfWidth, 0, 0, 0), SIMD4(0, 1 / halfHeight, 0, 0),
                SIMD4(0, framing*wz, -w0/6, wz), SIMD4(0, framing*w0, 0.5*w0, w0)
            ))
        }
        return DiamondMatrix(columns: (
            SIMD4(1 / halfWidth, 0, 0, 0), SIMD4(0, 1 / halfHeight, 0, 0),
            SIMD4(0, 0, -1 / 12, 0), SIMD4(0, 0.12 / halfHeight, 0.5, 1)
        ))
    }
}
