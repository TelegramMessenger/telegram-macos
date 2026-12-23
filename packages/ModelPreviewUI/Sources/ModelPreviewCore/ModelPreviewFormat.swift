import Foundation
import ModelPreviewMessages
import PlatformServices

public enum ModelPreviewFormat {
    public static let sceneKitExtensions: Set<String> = ["usdz", "usd", "usda", "usdc"]
    public static let modelIOExtensions: Set<String> = ["obj", "stl", "ply"]
    public static let gltfExtensions = ModelPreviewTrust.portableFormats

    public static var supportedExtensions: Set<String> {
        return sceneKitExtensions.union(modelIOExtensions)
    }

    public static var importExtensions: Set<String> {
        return supportedExtensions.union(gltfExtensions)
    }

    private static let mimeTypes: [String: String] = [
        "model/vnd.usdz+zip": "usdz",
        "model/vnd.pixar.usd": "usd",
        "model/usd": "usd",
        "model/obj": "obj",
        "model/stl": "stl",
        "model/x.stl-binary": "stl",
        "model/x.stl-ascii": "stl",
        "application/sla": "stl",
        "application/vnd.ms-pki.stl": "stl",
        "model/ply": "ply",
        "application/ply": "ply",
    ]

    public static func fileExtension(fileName: String?, mimeType: String?) -> String? {
        if let fileName = fileName {
            let ext = fileName.pathWithSingleSlashes.pathExtension.lowercased()
            if supportedExtensions.contains(ext) {
                return ext
            }
            if !ext.isEmpty {
                return nil
            }
        }
        if let mimeType = mimeType?.lowercased(), let ext = mimeTypes[mimeType] {
            return ext
        }
        return nil
    }

    public static func canPreview(fileName: String?, mimeType: String?) -> Bool {
        return fileExtension(fileName: fileName, mimeType: mimeType) != nil
    }
}
