import Foundation
import PlatformServices

public final class ModelPreviewModel {
    public let statistics: ModelPreviewStatistics
    public let byteCost: Int
    let preview: PlatformModelPreview?
    public let content: AnyObject?

    convenience init(payload: ModelPreviewPayload, preview: PlatformModelPreview? = Platform.current.modelPreview, limits: ModelPreviewLimits = .standard) throws {
        try payload.validate(limits: limits)
        try self.init(validatedPayload: payload, preview: preview)
    }

    public convenience init(data: Data, limits: ModelPreviewLimits = .standard) throws {
        try self.init(validatedPayload: ModelPreviewPayload.decode(data, limits: limits))
    }

    private init(validatedPayload payload: ModelPreviewPayload, preview: PlatformModelPreview? = Platform.current.modelPreview) throws {
        guard let statistics = ModelPreviewStatistics(payload: payload) else {
            throw ModelPreviewPayloadError.empty
        }
        self.statistics = statistics
        self.byteCost = ModelPreviewModel.byteCost(payload)

        self.preview = preview
        content = preview?.makeModel((payload.meshes.map {
            let normals = $0.normals.count == $0.positions.count ? $0.normals : ModelPreviewGeometry.computeNormals(positions: $0.positions, indices: $0.indices)
            return ($0.positions, normals, $0.texcoords, $0.indices, $0.material)
        }, payload.materials.map { material in
            let lighting: PlatformModelLightingModel
            switch material.lighting {
            case .blinn: lighting = .blinn
            case .physicallyBased: lighting = .physicallyBased
            case .lambert: lighting = .lambert
            case .phong: lighting = .phong
            case .constant: lighting = .constant
            }
            return (material.color, material.metalness, material.roughness, material.texture, lighting, material.isDoubleSided)
        }, payload.textures.map { ($0.width, $0.height, $0.pixels) }, statistics.center))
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
}
