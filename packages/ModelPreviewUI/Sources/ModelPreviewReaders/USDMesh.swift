#if canImport(LoomSIMD)
import LoomSIMD
#endif

struct USDFaces {
    var counts: [Int]
    var indices: [Int]
    var starts: [Int]
}

struct USDPrimvar {
    enum Interpolation {
        case constant, uniform, vertex, faceVarying, absent
    }

    var values: [Float]
    var indices: [Int]?
    var interpolation: Interpolation

    static let none = USDPrimvar(values: [], interpolation: .absent)

    @inline(__always)
    func index(position: Int, face: Int, corner: Int) -> UInt32 {
        var element: Int
        switch interpolation {
        case .constant: element = 0
        case .uniform: element = face
        case .vertex: element = position
        case .faceVarying: element = corner
        case .absent: return ModelCorner.absent
        }
        if let indices {
            guard element >= 0, element < indices.count else { return ModelCorner.absent }
            element = indices[element]
        }
        return UInt32(exactly: element) ?? ModelCorner.absent
    }
}

extension USDStage {
    func floats(_ node: USDNode, _ name: String, width: Int) -> [Float]? {
        guard case let .numbers(values, found)? = value(node, name), found == width || values.isEmpty else { return nil }
        return values.map { Float($0) }
    }

    func integers(_ node: USDNode, _ name: String) -> [Int]? {
        value(node, name)?.values?.map { Int(exactly: $0) ?? -1 }
    }

    func faces(_ node: USDNode, maxTriangles: Int) throws -> USDFaces? {
        guard let counts = integers(node, "faceVertexCounts"), let indices = integers(node, "faceVertexIndices") else { return nil }
        var starts: [Int] = []
        starts.reserveCapacity(counts.count)
        var start = 0
        var triangles = 0
        for count in counts {
            guard count >= 0, count <= indices.count - start else { return nil }
            starts.append(start)
            start += count
            triangles += max(0, count - 2)
            guard triangles <= maxTriangles else { throw ModelReaderError.tooComplex }
        }
        return USDFaces(counts: counts, indices: indices, starts: starts)
    }

    func primvar(_ node: USDNode, _ name: String, width: Int, fallback: USDPrimvar.Interpolation) -> USDPrimvar? {
        guard let attribute = attribute(node, name), let values = floats(node, name, width: width), !values.isEmpty else { return nil }
        let interpolation: USDPrimvar.Interpolation
        switch attribute.interpolation {
        case "constant": interpolation = .constant
        case "uniform": interpolation = .uniform
        case "vertex", "varying": interpolation = .vertex
        case "faceVarying": interpolation = .faceVarying
        default: interpolation = fallback
        }
        return USDPrimvar(values: values, indices: integers(node, name + ":indices"), interpolation: interpolation)
    }

    func textureCoordinates(_ node: USDNode) -> USDPrimvar? {
        var names = ["primvars:st", "primvars:st0", "primvars:UVMap"]
        names += propertyNames(node).filter {
            $0.hasPrefix("primvars:") && attribute(node, $0)?.typeName.hasPrefix("texCoord2") == true
        }
        for name in names {
            if let primvar = primvar(node, name, width: 2, fallback: .vertex) {
                return primvar
            }
        }
        return nil
    }
}
