import Foundation
import SceneKit
import SceneKit.ModelIO
import LoomModelPayload

public enum MacModelImportError: Error {
    case unsupportedFormat
    case emptyModel
    case tooComplex
    case failed
}

public enum MacModelImporter {
    public static func importPayload(
        url: URL,
        limits: ModelPreviewLimits,
        sceneKitExtensions: Set<String>,
        supportedExtensions: Set<String>
    ) throws -> ModelPreviewPayload {
        let ext = url.pathExtension.lowercased()
        if sceneKitExtensions.contains(ext) {
            if let scene = try? SCNScene(url: url, options: nil) {
                let content = SCNNode()
                for child in scene.rootNode.childNodes {
                    child.removeFromParentNode()
                    content.addChildNode(child)
                }
                content.enumerateHierarchy { node, _ in
                    node.camera = nil
                    node.light = nil
                }
                let payload = try MacModelExtractor.extract(content, limits: limits)
                if payload.skeleton != nil || !MDLAsset.canImportFileExtension(ext) {
                    return payload
                }
                let asset = MDLAsset(url: url, vertexDescriptor: nil, bufferAllocator: nil)
                if asset.count > 0 {
                    asset.loadTextures()
                    if let mdlPayload = try? MacModelExtractor.extract(asset, limits: limits), mdlPayload.skeleton != nil {
                        return mdlPayload
                    }
                }
                return payload
            }
            if MDLAsset.canImportFileExtension(ext) {
                let asset = MDLAsset(url: url, vertexDescriptor: nil, bufferAllocator: nil)
                if asset.count > 0 {
                    asset.loadTextures()
                    return try MacModelExtractor.extract(asset, limits: limits)
                }
            }
        }
        let content = try importScene(url: url, sceneKitExtensions: sceneKitExtensions, supportedExtensions: supportedExtensions)
        return try MacModelExtractor.extract(content, limits: limits)
    }

    private static func importScene(
        url: URL,
        sceneKitExtensions: Set<String>,
        supportedExtensions: Set<String>
    ) throws -> SCNNode {
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else {
            throw MacModelImportError.unsupportedFormat
        }

        let scene: SCNScene
        if sceneKitExtensions.contains(ext), let value = try? SCNScene(url: url, options: nil) {
            scene = value
        } else {
            guard MDLAsset.canImportFileExtension(ext) else {
                throw MacModelImportError.unsupportedFormat
            }
            let asset = MDLAsset(url: url, vertexDescriptor: nil, bufferAllocator: nil)
            guard asset.count > 0 else {
                throw MacModelImportError.emptyModel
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
