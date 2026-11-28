import Foundation
import SceneKit
import SceneKit.ModelIO
import ModelIO
import ModelPreviewCore

public enum ModelPreviewImportError: Error {
    case unsupportedFormat
    case tooLarge
    case emptyModel
    case tooComplex
    case notSandboxed
    case failed
}

public enum ModelPreviewImporter {

    public static func importScene(url: URL) throws -> SCNNode {
        let ext = url.pathExtension.lowercased()
        guard ModelPreviewFormat.supportedExtensions.contains(ext) else {
            throw ModelPreviewImportError.unsupportedFormat
        }

        let scene: SCNScene
        if ModelPreviewFormat.sceneKitExtensions.contains(ext), let value = try? SCNScene(url: url, options: nil) {
            scene = value
        } else {
            guard MDLAsset.canImportFileExtension(ext) else {
                throw ModelPreviewImportError.unsupportedFormat
            }
            let asset = MDLAsset(url: url, vertexDescriptor: nil, bufferAllocator: nil)
            guard asset.count > 0 else {
                throw ModelPreviewImportError.emptyModel
            }
            asset.loadTextures()
            for index in 0 ..< asset.count {
                prepare(asset.object(at: index))
            }
            scene = SCNScene(mdlAsset: asset)
        }

        let content = SCNNode()
        for child in scene.rootNode.childNodes {
            child.removeFromParentNode()
            content.addChildNode(child)
        }
        content.enumerateHierarchy { node, _ in
            node.camera = nil
            node.light = nil
        }
        return content
    }

    public static func importPayload(url: URL, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        let content = try importScene(url: url)
        return try ModelPreviewExtractor.extract(content, limits: limits)
    }

    private static func prepare(_ object: MDLObject) {
        if let mesh = object as? MDLMesh {
            let hasNormals = mesh.vertexDescriptor.attributeNamed(MDLVertexAttributeNormal) != nil
            if !hasNormals {
                mesh.addNormals(withAttributeNamed: MDLVertexAttributeNormal, creaseThreshold: 0.6)
            }
        }
        for child in object.children.objects {
            prepare(child)
        }
    }
}
