import Foundation
import LoomModelPayload
#if canImport(LoomSIMD)
import LoomSIMD
#endif

public struct ModelReaderResources {
    public var file: (_ relativePath: String, _ maximumBytes: Int) -> Data?
    public var texture: (_ data: Data, _ maximumDimension: Int) -> ModelPreviewPayload.Texture?

    public init(file: @escaping (_ relativePath: String, _ maximumBytes: Int) -> Data? = { _, _ in nil },
                texture: @escaping (_ data: Data, _ maximumDimension: Int) -> ModelPreviewPayload.Texture? = { _, _ in nil }) {
        self.file = file
        self.texture = texture
    }
}

struct ModelSkinWeights {
    var indices: [UInt16]
    var weights: [Float]

    static func packed(vertexCount: Int, components: Int, influence: (Int, Int) -> (UInt16, Float)?) -> ModelSkinWeights {
        var result = ModelSkinWeights(indices: [UInt16](repeating: 0, count: vertexCount * 4),
                                      weights: [Float](repeating: 0, count: vertexCount * 4))
        var pairs: [(UInt16, Float)] = []
        pairs.reserveCapacity(components)
        for vertex in 0 ..< vertexCount {
            pairs.removeAll(keepingCapacity: true)
            for component in 0 ..< components {
                if let (joint, weight) = influence(vertex, component) { merge(joint, weight, into: &pairs) }
            }
            let (indices, weights) = strongest(&pairs)
            for slot in 0 ..< 4 {
                result.indices[vertex * 4 + slot] = indices[slot]
                result.weights[vertex * 4 + slot] = weights[slot]
            }
        }
        return result
    }

    static func normalize(_ pairs: [(UInt16, Float)]) -> ([UInt16], [Float]) {
        var merged: [(UInt16, Float)] = []
        for (joint, weight) in pairs { merge(joint, weight, into: &merged) }
        let (indices, weights) = strongest(&merged)
        return (indices.indices.map { indices[$0] }, weights.indices.map { weights[$0] })
    }

    @inline(__always)
    private static func merge(_ joint: UInt16, _ weight: Float, into pairs: inout [(UInt16, Float)]) {
        guard weight.isFinite, weight > 0 else { return }
        for index in pairs.indices where pairs[index].0 == joint {
            pairs[index].1 += weight
            return
        }
        pairs.append((joint, weight))
    }

    @inline(__always)
    private static func strongest(_ pairs: inout [(UInt16, Float)]) -> (SIMD4<UInt16>, SIMD4<Float>) {
        if pairs.count > 4 {
            pairs.sort { $0.1 > $1.1 }
            pairs.removeLast(pairs.count - 4)
        }
        var indices = SIMD4<UInt16>.zero, weights = SIMD4<Float>.zero, sum: Float = 0
        for (slot, pair) in pairs.enumerated() {
            (indices[slot], weights[slot]) = pair
            sum += pair.1
        }
        guard sum.isFinite, sum > 1e-6 else { return (.zero, SIMD4(1, 0, 0, 0)) }
        return (indices, weights / sum)
    }
}

struct ModelMeshSource {
    var positions: [Float] = []
    var normals: [Float] = []
    var texcoords: [Float] = []
    var skin: ModelSkinWeights?

    var vertexCount: Int { positions.count / 3 }

    @inline(__always)
    func point(_ index: Int) -> SIMD3<Float> {
        SIMD3(positions[index * 3], positions[index * 3 + 1], positions[index * 3 + 2])
    }
}

struct ModelCorner: Hashable {
    static let absent = UInt32.max

    var position: UInt32
    var normal: UInt32 = ModelCorner.absent
    var texcoord: UInt32 = ModelCorner.absent
}

struct ModelAssembly {
    private struct VertexKey: Equatable {
        var place = SIMD4<UInt32>.zero
        var texcoord = SIMD2<UInt32>.zero

        func hash(_ seed: UInt64) -> UInt32 {
            IndexTable.hash(seed, UInt64(place.x) << 32 | UInt64(place.y), UInt64(place.z) << 32 | UInt64(place.w), UInt64(texcoord.x) << 32 | UInt64(texcoord.y))
        }
    }

    let limits: ModelPreviewLimits
    let resources: ModelReaderResources
    private(set) var meshes: [ModelPreviewPayload.Mesh] = []
    private(set) var materials: [ModelPreviewPayload.Material] = []
    private(set) var textures: [ModelPreviewPayload.Texture] = []
    private var materialIndices: [String: Int32] = [:]
    private var textureIndices: [String: Int32] = [:]
    private var textureBytes = 0
    private var vertices = 0
    private var triangles = 0

    init(limits: ModelPreviewLimits, resources: ModelReaderResources) {
        self.limits = limits
        self.resources = resources
    }

    mutating func material(_ key: String, _ build: (inout ModelAssembly) throws -> ModelPreviewPayload.Material) throws -> Int32 {
        if let index = materialIndices[key] {
            return index
        }
        guard materials.count < limits.maxMaterials else { throw ModelReaderError.tooComplex }
        let material = try build(&self)
        let index = Int32(materials.count)
        materials.append(material)
        materialIndices[key] = index
        return index
    }

    mutating func defaultMaterial() throws -> Int32 {
        try material("") { _ in
            ModelPreviewPayload.Material(color: SIMD4(1, 1, 1, 1), metalness: 0, roughness: 0.9, texture: -1,
                                         lighting: .physicallyBased, isDoubleSided: false)
        }
    }

    mutating func texture(_ key: String, _ data: () -> Data?) -> Int32 {
        if let index = textureIndices[key] {
            return index
        }
        guard textureIndices.count < limits.maxTextures * 4 else { return -1 }
        textureIndices[key] = -1
        guard textures.count < limits.maxTextures, let data = data(),
              let texture = resources.texture(data, limits.maxTextureDimension),
              texture.width >= 1, texture.height >= 1,
              texture.width <= limits.maxTextureDimension, texture.height <= limits.maxTextureDimension,
              texture.pixels.count == texture.width * texture.height * 4,
              textureBytes + texture.pixels.count <= limits.maxTextureBytes else {
            return -1
        }
        let index = Int32(textures.count)
        textures.append(texture)
        textureBytes += texture.pixels.count
        textureIndices[key] = index
        return index
    }

    mutating func add(_ source: ModelMeshSource, corners: [ModelCorner], transform: simd_float4x4 = matrix_identity_float4x4, material: Int32) throws {
        let vertexCount = source.vertexCount
        guard vertexCount > 0, corners.count >= 3 else { return }
        guard corners.count / 3 <= limits.maxTriangles - triangles else { throw ModelReaderError.tooComplex }
        let positionBound = UInt32(clamping: vertexCount)
        let normalBound = UInt32(clamping: source.normals.count / 3)
        let texcoordBound = UInt32(clamping: source.texcoords.count / 2)
        var withNormals = normalBound > 0
        var withTexcoords = texcoordBound > 0
        var shared = true
        var triangle = 0
        while triangle + 3 <= corners.count {
            for index in triangle ..< triangle + 3 {
                withNormals = withNormals && corners[index].normal < normalBound
                withTexcoords = withTexcoords && corners[index].texcoord < texcoordBound
            }
            triangle += 3
        }
        for corner in corners {
            if (withNormals && corner.normal != corner.position) || (withTexcoords && corner.texcoord != corner.position) {
                shared = false
                break
            }
        }

        let (normalMatrix, mirrored) = ModelMath.normalTransform(transform)
        let skin = source.skin.flatMap { $0.indices.count == vertexCount * 4 && $0.weights.count == vertexCount * 4 ? $0 : nil }
        var mesh = ModelPreviewPayload.Mesh(positions: [], normals: [], texcoords: [], indices: [], material: material)
        mesh.indices.reserveCapacity(corners.count)
        let dense = shared && vertexCount <= corners.count * 4
        var remap = [Int32](repeating: -1, count: dense ? vertexCount : 0)
        var table = IndexTable()
        var keys: [VertexKey] = []
        var used: Int32 = 0

        triangle = 0
        while triangle + 3 <= corners.count {
            let first = triangle
            triangle += 3
            let a = corners[first].position, b = corners[first + 1].position, c = corners[first + 2].position
            guard a < positionBound, b < positionBound, c < positionBound, a != b, b != c, a != c else { continue }
            for step in 0 ..< 3 {
                let corner = corners[first + (mirrored ? (3 - step) % 3 : step)]
                let index: Int32
                if dense {
                    let position = Int(corner.position)
                    if remap[position] < 0 {
                        remap[position] = used
                    }
                    index = remap[position]
                } else {
                    var key = VertexKey()
                    key.place.x = corner.position
                    if withNormals {
                        let at = Int(corner.normal) * 3
                        key.place.y = source.normals[at].bitPattern
                        key.place.z = source.normals[at + 1].bitPattern
                        key.place.w = source.normals[at + 2].bitPattern
                    }
                    if withTexcoords {
                        let at = Int(corner.texcoord) * 2
                        key.texcoord = SIMD2(source.texcoords[at].bitPattern, source.texcoords[at + 1].bitPattern)
                    }
                    let found = table.index(key.hash(table.seed), next: keys.count) { keys[$0] == key }
                    if found == keys.count { keys.append(key) }
                    index = Int32(found)
                }
                if index == used {
                    used += 1
                    guard Int(used) <= limits.maxVertices - vertices else { throw ModelReaderError.tooComplex }
                    let position = Int(corner.position)
                    let point = transform * SIMD4<Float>(source.positions[position * 3], source.positions[position * 3 + 1], source.positions[position * 3 + 2], 1)
                    guard point.x.isFinite, point.y.isFinite, point.z.isFinite else { throw ModelReaderError.malformed }
                    mesh.positions.append(point.x)
                    mesh.positions.append(point.y)
                    mesh.positions.append(point.z)
                    if withNormals {
                        let at = Int(corner.normal) * 3
                        let normal = ModelMath.direction(normalMatrix * SIMD3<Float>(source.normals[at], source.normals[at + 1], source.normals[at + 2]))
                        mesh.normals.append(normal.x)
                        mesh.normals.append(normal.y)
                        mesh.normals.append(normal.z)
                    }
                    if withTexcoords {
                        let at = Int(corner.texcoord) * 2
                        let u = source.texcoords[at], v = source.texcoords[at + 1]
                        mesh.texcoords.append(u.isFinite ? u : 0)
                        mesh.texcoords.append(v.isFinite ? v : 0)
                    }
                    if let skin {
                        let range = position * 4 ..< position * 4 + 4
                        mesh.jointIndices.append(contentsOf: skin.indices[range])
                        mesh.jointWeights.append(contentsOf: skin.weights[range])
                    }
                }
                mesh.indices.append(UInt32(index))
            }
        }
        guard !mesh.indices.isEmpty else { return }
        guard meshes.count < limits.maxMeshes else { throw ModelReaderError.tooComplex }
        vertices += Int(used)
        triangles += mesh.indices.count / 3
        meshes.append(mesh)
    }

    func payload(skeleton: ModelPreviewPayload.Skeleton? = nil, animations: [ModelPreviewPayload.AnimationClip] = []) throws -> ModelPreviewPayload {
        guard !meshes.isEmpty else { throw ModelReaderError.emptyModel }
        let payload = ModelPreviewPayload(meshes: meshes, materials: materials, textures: textures, skeleton: skeleton, animations: animations)
        do {
            try payload.validate(limits: limits)
        } catch ModelPreviewPayloadError.limitExceeded {
            throw ModelReaderError.tooComplex
        } catch {
            throw ModelReaderError.malformed
        }
        return payload
    }
}
