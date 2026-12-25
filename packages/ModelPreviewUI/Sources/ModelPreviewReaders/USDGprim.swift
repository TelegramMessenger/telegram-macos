import Foundation

struct USDGprim {
    var points: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var triangles: [Int] = []

    private static let segments = 10

    static func shape(_ stage: USDStage, _ node: USDNode) -> USDGprim? {
        func number(_ name: String, _ fallback: Float) -> Float {
            let value = stage.value(node, name)?.double.map { Float($0) } ?? fallback
            return value.isFinite ? abs(value) : fallback
        }
        let axisName = stage.value(node, "axis")?.text ?? "Z"
        let axis = axisName == "X" ? 0 : axisName == "Y" ? 1 : 2
        var shape = USDGprim()
        switch node.typeName {
        case "Cube":
            shape.cube(number("size", 2) / 2)
        case "Sphere":
            let radius = number("radius", 1)
            shape.lathe(axis: 2, profile: (1 ..< 10).map { step in
                let angle = Float(step) * .pi / 10
                return (-radius * cos(angle), radius * sin(angle), -cos(angle), sin(angle))
            }, poles: (-radius, radius))
        case "Cylinder":
            let radius = number("radius", 1), half = number("height", 2) / 2
            shape.lathe(axis: axis, profile: [(-half, 0, -1, 0), (-half, radius, -1, 0)], poles: (-half, nil))
            shape.lathe(axis: axis, profile: [(-half, radius, 0, 1), (half, radius, 0, 1)], poles: (nil, nil))
            shape.lathe(axis: axis, profile: [(half, radius, 1, 0), (half, 0, 1, 0)], poles: (nil, half))
        case "Cone":
            let radius = number("radius", 1), half = number("height", 2) / 2
            shape.lathe(axis: axis, profile: [(-half, radius, 0, 0)], poles: (-half, half))
            shape.normals = []
        case "Capsule":
            let radius = number("radius", 0.5), half = number("height", 1) / 2
            let lower = (1 ... 4).map { step -> (Float, Float, Float, Float) in
                let angle = -Float.pi / 2 + Float(step) * .pi / 8
                return (-half + radius * sin(angle), radius * cos(angle), sin(angle), cos(angle))
            }
            let upper = lower.reversed().map { (-$0.0, $0.1, -$0.2, $0.3) }
            shape.lathe(axis: axis, profile: lower + upper, poles: (-half - radius, half + radius))
        default:
            return nil
        }
        return shape
    }

    private mutating func cube(_ half: Float) {
        let signs: [(Float, Float, Float)] = [(1, 1, 1), (-1, 1, 1), (-1, -1, 1), (1, -1, 1), (-1, -1, -1), (-1, 1, -1), (1, 1, -1), (1, -1, -1)]
        points = signs.map { SIMD3($0.0 * half, $0.1 * half, $0.2 * half) }
        for face in [[0, 1, 2, 3], [4, 5, 6, 7], [0, 6, 5, 1], [4, 7, 3, 2], [0, 3, 7, 6], [4, 2, 1, 5]] {
            triangles += [face[0], face[1], face[2], face[0], face[2], face[3]]
        }
    }

    private mutating func lathe(axis: Int, profile: [(height: Float, radius: Float, along: Float, out: Float)], poles: (Float?, Float?)) {
        func placed(_ height: Float, _ x: Float, _ y: Float) -> SIMD3<Float> {
            switch axis {
            case 0: return SIMD3(height, x, y)
            case 1: return SIMD3(y, height, x)
            default: return SIMD3(x, y, height)
            }
        }
        let segments = USDGprim.segments
        let first = points.count
        for ring in profile {
            for segment in 0 ..< segments {
                let angle = Float(segment) * 2 * .pi / Float(segments)
                points.append(placed(ring.height, ring.radius * cos(angle), ring.radius * sin(angle)))
                normals.append(placed(ring.along, ring.out * cos(angle), ring.out * sin(angle)))
            }
        }
        for ring in 0 ..< max(0, profile.count - 1) {
            for segment in 0 ..< segments {
                let a = first + ring * segments + segment, b = first + ring * segments + (segment + 1) % segments
                if profile[ring].radius > 0 {
                    triangles += [a, b, b + segments]
                }
                if profile[ring + 1].radius > 0 {
                    triangles += [a, b + segments, a + segments]
                }
            }
        }
        if let low = poles.0, profile[0].radius > 0 {
            let pole = points.count
            points.append(placed(low, 0, 0))
            normals.append(placed(-1, 0, 0))
            for segment in 0 ..< segments {
                triangles += [pole, first + (segment + 1) % segments, first + segment]
            }
        }
        let last = first + (profile.count - 1) * segments
        if let high = poles.1, profile[profile.count - 1].radius > 0 {
            let pole = points.count
            points.append(placed(high, 0, 0))
            normals.append(placed(1, 0, 0))
            for segment in 0 ..< segments {
                triangles += [pole, last + segment, last + (segment + 1) % segments]
            }
        }
    }
}
