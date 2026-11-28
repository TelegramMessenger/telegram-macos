import Foundation
import SceneKit
import SwiftSignalKit
import TelegramMediaResources

public enum BundledScene {
    public static func scene(at url: URL, assets: URL? = Bundle.main.resourceURL) -> SCNScene? {
        guard let scene = try? SCNScene(url: url, options: nil) else {
            return nil
        }
        if let assets, url.deletingLastPathComponent().standardizedFileURL != assets.standardizedFileURL {
            resolveTextures(in: scene, assets: assets)
        }
        return scene
    }

    private static func resolve(_ value: Any?, assets: URL) -> URL? {
        guard let name = value as? String, !name.isEmpty else {
            return nil
        }
        let url = assets.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static func resolveTextures(in scene: SCNScene, assets: URL) {
        scene.rootNode.enumerateHierarchy { node, _ in
            for material in node.geometry?.materials ?? [] {
                let properties: [SCNMaterialProperty] = [material.diffuse, material.ambient, material.specular, material.emission, material.transparent, material.reflective, material.multiply, material.normal, material.displacement, material.ambientOcclusion, material.selfIllumination, material.metalness, material.roughness]
                for property in properties {
                    if let url = resolve(property.contents, assets: assets) {
                        property.contents = url
                    }
                }
            }
            for system in node.particleSystems ?? [] {
                if let url = resolve(system.particleImage, assets: assets) {
                    system.particleImage = url
                }
            }
        }
        for system in scene.particleSystems ?? [] {
            if let url = resolve(system.particleImage, assets: assets) {
                system.particleImage = url
            }
        }
    }

    public static func load(_ name: String, apply: @escaping (SCNScene) -> Void) -> Disposable {
        if let path = LocalBundleResources.path(name: name, ext: "scn") {
            if let scene = scene(at: URL(fileURLWithPath: path)) {
                apply(scene)
            }
            return EmptyDisposable
        }
        return (LocalBundleResources.url(name: name, ext: "scn")
        |> map { url -> SCNScene? in
            return scene(at: url)
        }
        |> deliverOnMainQueue).start(next: { scene in
            if let scene {
                apply(scene)
            }
        })
    }
}
