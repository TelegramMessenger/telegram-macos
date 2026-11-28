import Foundation

public struct ModelPreviewLimits: Equatable {
    public var maxFileSize: Int64
    public var maxMeshes: Int
    public var maxMaterials: Int
    public var maxTextures: Int
    public var maxVertices: Int
    public var maxTriangles: Int
    public var maxTextureDimension: Int
    public var maxTextureBytes: Int

    public init(maxFileSize: Int64, maxMeshes: Int, maxMaterials: Int, maxTextures: Int, maxVertices: Int, maxTriangles: Int, maxTextureDimension: Int, maxTextureBytes: Int) {
        self.maxFileSize = maxFileSize
        self.maxMeshes = maxMeshes
        self.maxMaterials = maxMaterials
        self.maxTextures = maxTextures
        self.maxVertices = maxVertices
        self.maxTriangles = maxTriangles
        self.maxTextureDimension = maxTextureDimension
        self.maxTextureBytes = maxTextureBytes
    }

    public static let standard = ModelPreviewLimits(
        maxFileSize: 64 * 1024 * 1024,
        maxMeshes: 4096,
        maxMaterials: 1024,
        maxTextures: 32,
        maxVertices: 1_500_000,
        maxTriangles: 2_000_000,
        maxTextureDimension: 1024,
        maxTextureBytes: 48 * 1024 * 1024
    )
}
