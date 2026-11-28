import Foundation
import simd

public enum ModelPreviewPayloadError: Error, Equatable {
    case malformed
    case limitExceeded
    case empty
}

public struct ModelPreviewPayload: Equatable {
    public enum Lighting: UInt32 {
        case blinn = 0
        case physicallyBased = 1
        case lambert = 2
        case phong = 3
        case constant = 4
    }

    public struct Mesh: Equatable {
        public var positions: [Float]
        public var normals: [Float]
        public var texcoords: [Float]
        public var indices: [UInt32]
        public var material: Int32

        public init(positions: [Float], normals: [Float], texcoords: [Float], indices: [UInt32], material: Int32) {
            self.positions = positions
            self.normals = normals
            self.texcoords = texcoords
            self.indices = indices
            self.material = material
        }

        public var vertexCount: Int {
            return positions.count / 3
        }

        public var triangleCount: Int {
            return indices.count / 3
        }
    }

    public struct Material: Equatable {
        public var color: SIMD4<Float>
        public var metalness: Float
        public var roughness: Float
        public var texture: Int32
        public var lighting: Lighting
        public var isDoubleSided: Bool

        public init(color: SIMD4<Float>, metalness: Float, roughness: Float, texture: Int32, lighting: Lighting, isDoubleSided: Bool) {
            self.color = color
            self.metalness = metalness
            self.roughness = roughness
            self.texture = texture
            self.lighting = lighting
            self.isDoubleSided = isDoubleSided
        }
    }

    public struct Texture: Equatable {
        public var width: Int
        public var height: Int
        public var pixels: Data

        public init(width: Int, height: Int, pixels: Data) {
            self.width = width
            self.height = height
            self.pixels = pixels
        }
    }

    public var meshes: [Mesh]
    public var materials: [Material]
    public var textures: [Texture]

    public init(meshes: [Mesh], materials: [Material], textures: [Texture]) {
        self.meshes = meshes
        self.materials = materials
        self.textures = textures
    }

    static let magic: UInt32 = 0x334D_4754
    static let version: UInt32 = 1
    private static let doubleSidedFlag: UInt32 = 1
    private static let normalsFlag: UInt32 = 1
    private static let texcoordsFlag: UInt32 = 2

    public func validate(limits: ModelPreviewLimits) throws {
        guard materials.count <= limits.maxMaterials, textures.count <= limits.maxTextures, meshes.count <= limits.maxMeshes else {
            throw ModelPreviewPayloadError.limitExceeded
        }
        guard !meshes.isEmpty else {
            throw ModelPreviewPayloadError.empty
        }
        var textureBytes = 0
        for texture in textures {
            guard texture.width >= 1, texture.height >= 1, texture.width <= limits.maxTextureDimension, texture.height <= limits.maxTextureDimension else {
                throw ModelPreviewPayloadError.limitExceeded
            }
            guard texture.pixels.count == texture.width * texture.height * 4 else {
                throw ModelPreviewPayloadError.malformed
            }
            textureBytes += texture.pixels.count
            guard textureBytes <= limits.maxTextureBytes else {
                throw ModelPreviewPayloadError.limitExceeded
            }
        }
        for material in materials {
            let values = [material.color.x, material.color.y, material.color.z, material.color.w, material.metalness, material.roughness]
            guard values.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else {
                throw ModelPreviewPayloadError.malformed
            }
            guard material.texture >= -1, Int(material.texture) < textures.count else {
                throw ModelPreviewPayloadError.malformed
            }
        }
        var vertices = 0
        var triangles = 0
        for mesh in meshes {
            let vertexCount = mesh.vertexCount
            guard vertexCount >= 1, mesh.positions.count == vertexCount * 3, !mesh.indices.isEmpty, mesh.indices.count % 3 == 0 else {
                throw ModelPreviewPayloadError.malformed
            }
            guard mesh.normals.isEmpty || mesh.normals.count == vertexCount * 3, mesh.texcoords.isEmpty || mesh.texcoords.count == vertexCount * 2 else {
                throw ModelPreviewPayloadError.malformed
            }
            guard mesh.material >= -1, Int(mesh.material) < materials.count else {
                throw ModelPreviewPayloadError.malformed
            }
            vertices += vertexCount
            triangles += mesh.triangleCount
            guard vertices <= limits.maxVertices, triangles <= limits.maxTriangles else {
                throw ModelPreviewPayloadError.limitExceeded
            }
            guard mesh.positions.allSatisfy({ $0.isFinite }), mesh.normals.allSatisfy({ $0.isFinite }), mesh.texcoords.allSatisfy({ $0.isFinite }) else {
                throw ModelPreviewPayloadError.malformed
            }
            let bound = UInt32(vertexCount)
            guard mesh.indices.allSatisfy({ $0 < bound }) else {
                throw ModelPreviewPayloadError.malformed
            }
        }
    }

    public func encoded() -> Data {
        var writer = ModelPreviewWriter()
        writer.u32(ModelPreviewPayload.magic)
        writer.u32(ModelPreviewPayload.version)
        writer.u32(UInt32(materials.count))
        writer.u32(UInt32(textures.count))
        writer.u32(UInt32(meshes.count))
        for material in materials {
            writer.floats([material.color.x, material.color.y, material.color.z, material.color.w, material.metalness, material.roughness])
            writer.u32(UInt32(bitPattern: material.texture))
            writer.u32(material.lighting.rawValue)
            writer.u32(material.isDoubleSided ? ModelPreviewPayload.doubleSidedFlag : 0)
        }
        for texture in textures {
            writer.u32(UInt32(texture.width))
            writer.u32(UInt32(texture.height))
            writer.bytes(texture.pixels)
        }
        for mesh in meshes {
            var flags: UInt32 = 0
            if !mesh.normals.isEmpty {
                flags |= ModelPreviewPayload.normalsFlag
            }
            if !mesh.texcoords.isEmpty {
                flags |= ModelPreviewPayload.texcoordsFlag
            }
            writer.u32(UInt32(mesh.vertexCount))
            writer.u32(UInt32(mesh.triangleCount))
            writer.u32(flags)
            writer.u32(UInt32(bitPattern: mesh.material))
            writer.floats(mesh.positions)
            if !mesh.normals.isEmpty {
                writer.floats(mesh.normals)
            }
            if !mesh.texcoords.isEmpty {
                writer.floats(mesh.texcoords)
            }
            writer.indices(mesh.indices)
        }
        return writer.data
    }

    public static func decode(_ data: Data, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        var reader = ModelPreviewReader(data: data)
        guard try reader.u32() == magic, try reader.u32() == version else {
            throw ModelPreviewPayloadError.malformed
        }
        let materialCount = Int(try reader.u32())
        let textureCount = Int(try reader.u32())
        let meshCount = Int(try reader.u32())
        guard materialCount <= limits.maxMaterials, textureCount <= limits.maxTextures, meshCount <= limits.maxMeshes else {
            throw ModelPreviewPayloadError.limitExceeded
        }

        var materials: [Material] = []
        materials.reserveCapacity(materialCount)
        for _ in 0 ..< materialCount {
            let values = try reader.floats(count: 6)
            let texture = Int32(bitPattern: try reader.u32())
            guard let lighting = Lighting(rawValue: try reader.u32()) else {
                throw ModelPreviewPayloadError.malformed
            }
            let flags = try reader.u32()
            guard flags & ~doubleSidedFlag == 0 else {
                throw ModelPreviewPayloadError.malformed
            }
            materials.append(Material(color: SIMD4(values[0], values[1], values[2], values[3]), metalness: values[4], roughness: values[5], texture: texture, lighting: lighting, isDoubleSided: flags & doubleSidedFlag != 0))
        }

        var textures: [Texture] = []
        textures.reserveCapacity(textureCount)
        var textureBytes = 0
        for _ in 0 ..< textureCount {
            let width = Int(try reader.u32())
            let height = Int(try reader.u32())
            guard width >= 1, height >= 1, width <= limits.maxTextureDimension, height <= limits.maxTextureDimension else {
                throw ModelPreviewPayloadError.limitExceeded
            }
            let count = width * height * 4
            textureBytes += count
            guard textureBytes <= limits.maxTextureBytes else {
                throw ModelPreviewPayloadError.limitExceeded
            }
            textures.append(Texture(width: width, height: height, pixels: try reader.bytes(count: count)))
        }

        var meshes: [Mesh] = []
        meshes.reserveCapacity(meshCount)
        var vertices = 0
        var triangles = 0
        for _ in 0 ..< meshCount {
            let vertexCount = Int(try reader.u32())
            let triangleCount = Int(try reader.u32())
            let flags = try reader.u32()
            let material = Int32(bitPattern: try reader.u32())
            guard flags & ~(normalsFlag | texcoordsFlag) == 0 else {
                throw ModelPreviewPayloadError.malformed
            }
            vertices += vertexCount
            triangles += triangleCount
            guard vertices <= limits.maxVertices, triangles <= limits.maxTriangles else {
                throw ModelPreviewPayloadError.limitExceeded
            }
            let positions = try reader.floats(count: vertexCount * 3)
            let normals = flags & normalsFlag != 0 ? try reader.floats(count: vertexCount * 3) : []
            let texcoords = flags & texcoordsFlag != 0 ? try reader.floats(count: vertexCount * 2) : []
            let indices = try reader.indices(count: triangleCount * 3)
            meshes.append(Mesh(positions: positions, normals: normals, texcoords: texcoords, indices: indices, material: material))
        }
        guard reader.isAtEnd else {
            throw ModelPreviewPayloadError.malformed
        }
        let payload = ModelPreviewPayload(meshes: meshes, materials: materials, textures: textures)
        try payload.validate(limits: limits)
        return payload
    }
}

private let hostIsLittleEndian = UInt32(1).littleEndian == 1

struct ModelPreviewWriter {
    private(set) var data = Data()

    mutating func u32(_ value: UInt32) {
        var value = value.littleEndian
        withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
    }

    mutating func bytes(_ value: Data) {
        data.append(value)
    }

    mutating func floats(_ values: [Float]) {
        if hostIsLittleEndian {
            values.withUnsafeBufferPointer { data.append($0) }
        } else {
            for value in values {
                u32(value.bitPattern)
            }
        }
    }

    mutating func indices(_ values: [UInt32]) {
        if hostIsLittleEndian {
            values.withUnsafeBufferPointer { data.append($0) }
        } else {
            for value in values {
                u32(value)
            }
        }
    }
}

struct ModelPreviewReader {
    private let data: Data
    private var offset: Int = 0

    init(data: Data) {
        self.data = data
    }

    var isAtEnd: Bool {
        return offset == data.count
    }

    private mutating func take(_ count: Int) throws -> Range<Int> {
        guard count >= 0, count <= data.count - offset else {
            throw ModelPreviewPayloadError.malformed
        }
        let start = data.startIndex + offset
        offset += count
        return start ..< start + count
    }

    private func byteCount(_ count: Int, _ size: Int) throws -> Int {
        let (result, overflow) = count.multipliedReportingOverflow(by: size)
        guard !overflow, result >= 0 else {
            throw ModelPreviewPayloadError.malformed
        }
        return result
    }

    mutating func u32() throws -> UInt32 {
        let range = try take(4)
        var value: UInt32 = 0
        _ = withUnsafeMutableBytes(of: &value) { data.copyBytes(to: $0, from: range) }
        return UInt32(littleEndian: value)
    }

    mutating func bytes(count: Int) throws -> Data {
        let range = try take(count)
        return Data(data[range])
    }

    mutating func floats(count: Int) throws -> [Float] {
        let range = try take(try byteCount(count, 4))
        let values = [Float](unsafeUninitializedCapacity: count) { buffer, initialized in
            data.copyBytes(to: UnsafeMutableRawBufferPointer(buffer), from: range)
            initialized = count
        }
        if hostIsLittleEndian {
            return values
        }
        return values.map { Float(bitPattern: UInt32(littleEndian: $0.bitPattern)) }
    }

    mutating func indices(count: Int) throws -> [UInt32] {
        let range = try take(try byteCount(count, 4))
        let values = [UInt32](unsafeUninitializedCapacity: count) { buffer, initialized in
            data.copyBytes(to: UnsafeMutableRawBufferPointer(buffer), from: range)
            initialized = count
        }
        if hostIsLittleEndian {
            return values
        }
        return values.map { UInt32(littleEndian: $0) }
    }
}
