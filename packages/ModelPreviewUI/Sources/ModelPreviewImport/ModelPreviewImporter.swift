import Foundation
import SceneKit
import SceneKit.ModelIO
import ModelIO
import ModelPreviewCore
import LoomGLTF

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
        let ext = url.pathExtension.lowercased()
        guard ModelPreviewFormat.importExtensions.contains(ext) else {
            throw ModelPreviewImportError.unsupportedFormat
        }
        if ModelPreviewFormat.gltfExtensions.contains(ext) {
            return try importGLTF(url: url, limits: limits)
        }
        if ModelPreviewFormat.sceneKitExtensions.contains(ext) {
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
                let payload = try ModelPreviewExtractor.extract(content, limits: limits)
                if payload.skeleton != nil || !MDLAsset.canImportFileExtension(ext) {
                    return payload
                }
                let asset = MDLAsset(url: url, vertexDescriptor: nil, bufferAllocator: nil)
                if asset.count > 0 {
                    asset.loadTextures()
                    if let mdlPayload = try? ModelPreviewExtractor.extract(asset, limits: limits), mdlPayload.skeleton != nil {
                        return mdlPayload
                    }
                }
                return payload
            }
            if MDLAsset.canImportFileExtension(ext) {
                let asset = MDLAsset(url: url, vertexDescriptor: nil, bufferAllocator: nil)
                if asset.count > 0 {
                    asset.loadTextures()
                    return try ModelPreviewExtractor.extract(asset, limits: limits)
                }
            }
        }
        let content = try importScene(url: url)
        return try ModelPreviewExtractor.extract(content, limits: limits)
    }

    public static func importGLTF(url: URL, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw ModelPreviewImportError.failed
        }
        defer { handle.closeFile() }
        let data = handle.readData(ofLength: Int(clamping: limits.maxFileSize) + 1)
        guard Int64(data.count) <= limits.maxFileSize else {
            throw ModelPreviewImportError.tooLarge
        }
        return try importGLTF(data: data, limits: limits)
    }

    public static func importGLTF(data: Data, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        do {
            return try GLTFImporter.payload(from: data, options: GLTFImportOptions(limits: limits))
        } catch let error as GLTFError {
            switch error {
            case .notGLTF, .unsupported:
                throw ModelPreviewImportError.unsupportedFormat
            case .limitExceeded:
                throw ModelPreviewImportError.tooComplex
            case .malformed:
                throw ModelPreviewImportError.failed
            }
        }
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
