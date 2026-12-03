import Foundation
import AppKit
import SceneKit
import simd

public struct ModelPreviewStatistics: Equatable {
    public var meshCount: Int
    public var vertexCount: Int
    public var triangleCount: Int
    public var boundsMin: SIMD3<Float>
    public var boundsMax: SIMD3<Float>

    public init(meshCount: Int, vertexCount: Int, triangleCount: Int, boundsMin: SIMD3<Float>, boundsMax: SIMD3<Float>) {
        self.meshCount = meshCount
        self.vertexCount = vertexCount
        self.triangleCount = triangleCount
        self.boundsMin = boundsMin
        self.boundsMax = boundsMax
    }

    public var dimensions: SIMD3<Float> {
        return boundsMax - boundsMin
    }

    public var center: SIMD3<Float> {
        return (boundsMin + boundsMax) / 2
    }

    public var radius: Float {
        return simd_length(dimensions) / 2
    }

    public init?(payload: ModelPreviewPayload) {
        var minValue = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maxValue = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var vertexCount = 0
        var triangleCount = 0
        for mesh in payload.meshes {
            vertexCount += mesh.vertexCount
            triangleCount += mesh.triangleCount
            mesh.positions.withUnsafeBufferPointer { buffer in
                var index = 0
                while index + 2 < buffer.count {
                    let value = SIMD3<Float>(buffer[index], buffer[index + 1], buffer[index + 2])
                    minValue = simd_min(minValue, value)
                    maxValue = simd_max(maxValue, value)
                    index += 3
                }
            }
        }
        guard vertexCount > 0, minValue.x <= maxValue.x, minValue.y <= maxValue.y, minValue.z <= maxValue.z else {
            return nil
        }
        self.init(meshCount: payload.meshes.count, vertexCount: vertexCount, triangleCount: triangleCount, boundsMin: minValue, boundsMax: maxValue)
    }

    public static func measure(_ root: SCNNode) -> ModelPreviewStatistics? {
        var meshCount = 0
        var vertexCount = 0
        var triangleCount = 0
        var minValue = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maxValue = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)

        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else {
                return
            }
            meshCount += 1
            vertexCount += geometry.sources(for: .vertex).first?.vectorCount ?? 0
            for element in geometry.elements where element.primitiveType == .triangles {
                triangleCount += element.primitiveCount
            }
            let (localMin, localMax) = geometry.boundingBox
            let corners = [
                SCNVector3(localMin.x, localMin.y, localMin.z), SCNVector3(localMax.x, localMin.y, localMin.z),
                SCNVector3(localMin.x, localMax.y, localMin.z), SCNVector3(localMax.x, localMax.y, localMin.z),
                SCNVector3(localMin.x, localMin.y, localMax.z), SCNVector3(localMax.x, localMin.y, localMax.z),
                SCNVector3(localMin.x, localMax.y, localMax.z), SCNVector3(localMax.x, localMax.y, localMax.z),
            ]
            for corner in corners {
                let point = node.convertPosition(corner, to: root)
                let value = SIMD3<Float>(Float(point.x), Float(point.y), Float(point.z))
                minValue = simd_min(minValue, value)
                maxValue = simd_max(maxValue, value)
            }
        }

        guard meshCount > 0, minValue.x <= maxValue.x, minValue.y <= maxValue.y, minValue.z <= maxValue.z else {
            return nil
        }
        return ModelPreviewStatistics(meshCount: meshCount, vertexCount: vertexCount, triangleCount: triangleCount, boundsMin: minValue, boundsMax: maxValue)
    }
}

public final class ModelPreviewModel {
    public let statistics: ModelPreviewStatistics
    public let byteCost: Int
    private let content: SCNNode

    public convenience init(payload: ModelPreviewPayload, limits: ModelPreviewLimits = .standard) throws {
        try payload.validate(limits: limits)
        try self.init(validatedPayload: payload)
    }

    public convenience init(data: Data, limits: ModelPreviewLimits = .standard) throws {
        try self.init(validatedPayload: ModelPreviewPayload.decode(data, limits: limits))
    }

    private init(validatedPayload payload: ModelPreviewPayload) throws {
        guard let statistics = ModelPreviewStatistics(payload: payload) else {
            throw ModelPreviewPayloadError.empty
        }
        self.statistics = statistics
        self.byteCost = ModelPreviewModel.byteCost(payload)

        let images = payload.textures.map(ModelPreviewModel.image(from:))
        let materials = payload.materials.map { ModelPreviewModel.material(from: $0, images: images) }

        let body = SCNNode()
        for mesh in payload.meshes {
            let geometry = ModelPreviewModel.geometry(from: mesh)
            if mesh.material >= 0 {
                geometry.materials = [materials[Int(mesh.material)]]
            }
            body.addChildNode(SCNNode(geometry: geometry))
        }
        let center = statistics.center
        body.position = SCNVector3(-center.x, -center.y, -center.z)

        let container = SCNNode()
        container.addChildNode(body)
        self.content = container
    }

    static func byteCost(_ payload: ModelPreviewPayload) -> Int {
        var bytes = 0
        for mesh in payload.meshes {
            let vertexCount = mesh.positions.count / 3
            bytes += mesh.positions.count * MemoryLayout<Float>.size * 2
            if mesh.texcoords.count == vertexCount * 2 {
                bytes += mesh.texcoords.count * MemoryLayout<Float>.size
            }
            bytes += mesh.indices.count * MemoryLayout<UInt32>.size
        }
        for texture in payload.textures {
            bytes += texture.pixels.count
        }
        return max(1, bytes)
    }

    public var radius: Float {
        let radius = statistics.radius
        return radius.isFinite && radius > 0 ? radius : 1
    }

    public func makeContentNode() -> SCNNode {
        return content.clone()
    }

    private static func geometry(from mesh: ModelPreviewPayload.Mesh) -> SCNGeometry {
        let vertexCount = mesh.positions.count / 3
        let triangleCount = mesh.indices.count / 3
        var sources: [SCNGeometrySource] = []
        sources.append(source(mesh.positions, semantic: .vertex, components: 3, count: vertexCount))
        let normals = mesh.normals.count == vertexCount * 3 ? mesh.normals : computeNormals(positions: mesh.positions, indices: mesh.indices)
        sources.append(source(normals, semantic: .normal, components: 3, count: vertexCount))
        if mesh.texcoords.count == vertexCount * 2 {
            sources.append(source(mesh.texcoords, semantic: .texcoord, components: 2, count: vertexCount))
        }
        let indexData = mesh.indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let element = SCNGeometryElement(data: indexData, primitiveType: .triangles, primitiveCount: triangleCount, bytesPerIndex: 4)
        return SCNGeometry(sources: sources, elements: [element])
    }

    private static func source(_ values: [Float], semantic: SCNGeometrySource.Semantic, components: Int, count: Int) -> SCNGeometrySource {
        let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
        let stride = components * MemoryLayout<Float>.size
        return SCNGeometrySource(data: data, semantic: semantic, vectorCount: count, usesFloatComponents: true, componentsPerVector: components, bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0, dataStride: stride)
    }

    static func computeNormals(positions: [Float], indices: [UInt32]) -> [Float] {
        let vertexCount = positions.count / 3
        var accumulated = [SIMD3<Float>](repeating: .zero, count: vertexCount)
        let point = { (index: Int) -> SIMD3<Float> in
            SIMD3(positions[index * 3], positions[index * 3 + 1], positions[index * 3 + 2])
        }
        var triangle = 0
        while triangle + 2 < indices.count {
            let a = Int(indices[triangle]), b = Int(indices[triangle + 1]), c = Int(indices[triangle + 2])
            if a < vertexCount, b < vertexCount, c < vertexCount {
                let normal = simd_cross(point(b) - point(a), point(c) - point(a))
                if normal.x.isFinite, normal.y.isFinite, normal.z.isFinite {
                    accumulated[a] += normal
                    accumulated[b] += normal
                    accumulated[c] += normal
                }
            }
            triangle += 3
        }
        var result = [Float](repeating: 0, count: vertexCount * 3)
        for index in 0 ..< vertexCount {
            let length = simd_length(accumulated[index])
            let normal = length > 0 && length.isFinite ? accumulated[index] / length : SIMD3<Float>(0, 1, 0)
            result[index * 3] = normal.x
            result[index * 3 + 1] = normal.y
            result[index * 3 + 2] = normal.z
        }
        return result
    }

    private static func image(from texture: ModelPreviewPayload.Texture) -> CGImage? {
        guard let provider = CGDataProvider(data: texture.pixels as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        return CGImage(width: texture.width, height: texture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: texture.width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func material(from value: ModelPreviewPayload.Material, images: [CGImage?]) -> SCNMaterial {
        let material = SCNMaterial()
        switch value.lighting {
        case .blinn:
            material.lightingModel = .blinn
        case .physicallyBased:
            material.lightingModel = .physicallyBased
        case .lambert:
            material.lightingModel = .lambert
        case .phong:
            material.lightingModel = .phong
        case .constant:
            material.lightingModel = .constant
        }
        if value.texture >= 0, let image = images[Int(value.texture)] {
            material.diffuse.contents = image
        } else {
            material.diffuse.contents = NSColor(srgbRed: CGFloat(value.color.x), green: CGFloat(value.color.y), blue: CGFloat(value.color.z), alpha: 1)
        }
        if value.color.w < 1 {
            material.transparency = CGFloat(value.color.w)
        }
        material.metalness.contents = NSNumber(value: value.metalness)
        material.roughness.contents = NSNumber(value: value.roughness)
        material.isDoubleSided = value.isDoubleSided
        return material
    }
}
