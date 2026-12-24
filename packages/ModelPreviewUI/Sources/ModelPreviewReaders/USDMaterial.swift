import Foundation
import LoomModelPayload

struct USDMaterialReader {
    private static let maxConnections = 8

    let stage: USDStage
    let open: (_ path: String) -> Data?

    func material(at path: String, doubleSided: Bool, assembly: inout ModelAssembly) throws -> Int32 {
        guard let node = stage.node(at: path), node.typeName == "Material", let surface = surface(of: node) else {
            return try USDMaterialReader.unbound(doubleSided: doubleSided, assembly: &assembly)
        }
        return try assembly.material(doubleSided ? path + "\0" : path) { assembly in
            var result = ModelPreviewPayload.Material(color: SIMD4(1, 1, 1, 1), metalness: 0, roughness: 0.5, texture: -1,
                                                      lighting: .physicallyBased, isDoubleSided: doubleSided)
            var diffuse = SIMD3<Float>(repeating: 0.18)
            switch input(surface, "diffuseColor") {
            case let .value(value):
                if let color = value.values, color.count == 3 {
                    diffuse = SIMD3(unit(color[0], 1), unit(color[1], 1), unit(color[2], 1))
                }
            case let .texture(texture, file):
                result.texture = image(file, of: texture, assembly: &assembly)
            case .none:
                break
            }
            if result.texture < 0 {
                let color = ModelColor.fromLinearDisplayP3(diffuse)
                result.color = SIMD4(color.x, color.y, color.z, 1)
            }
            if case let .value(value) = input(surface, "metallic"), let number = value.double {
                result.metalness = unit(number, 0)
            }
            if case let .value(value) = input(surface, "roughness"), let number = value.double {
                result.roughness = unit(number, 0.5)
            }
            return result
        }
    }

    static func unbound(doubleSided: Bool, assembly: inout ModelAssembly) throws -> Int32 {
        try assembly.material(doubleSided ? "\0\0" : "\0") { _ in
            ModelPreviewPayload.Material(color: SIMD4(1, 1, 1, 1), metalness: 0, roughness: 0.4845292, texture: -1,
                                         lighting: .blinn, isDoubleSided: doubleSided)
        }
    }

    private func unit(_ value: Double, _ fallback: Float) -> Float {
        let value = Float(value)
        return value.isFinite ? min(max(value, 0), 1) : fallback
    }

    private func image(_ file: String, of texture: USDNode, assembly: inout ModelAssembly) -> Int32 {
        for opinion in texture.opinions {
            guard let layer = stage.name(of: opinion.layer), let path = USDZArchive.resolve(file, from: layer) else { continue }
            let index = assembly.texture(path) { open(path) }
            if index >= 0 {
                return index
            }
        }
        return -1
    }

    private func split(_ target: String) -> (node: USDNode, property: String)? {
        guard let dot = target.lastIndex(of: "."), let node = stage.node(at: String(target[..<dot])) else { return nil }
        return (node, String(target[target.index(after: dot)...]))
    }

    private func surface(of material: USDNode) -> USDNode? {
        if let target = stage.targets(material, "outputs:surface").first, let found = split(target),
           stage.value(found.node, "info:id")?.text == "UsdPreviewSurface" {
            return found.node
        }
        return material.children.first { stage.value($0, "info:id")?.text == "UsdPreviewSurface" }
    }

    private enum Input {
        case none
        case value(USDValue)
        case texture(USDNode, String)
    }

    private func input(_ shader: USDNode, _ name: String) -> Input {
        var node = shader
        var property = "inputs:" + name
        for _ in 0 ..< USDMaterialReader.maxConnections {
            guard let target = stage.targets(node, property).first, let found = split(target) else { break }
            if stage.value(found.node, "info:id")?.text == "UsdUVTexture" {
                if let file = stage.value(found.node, "inputs:file")?.text {
                    return .texture(found.node, file)
                }
                return .none
            }
            node = found.node
            property = found.property
        }
        return stage.value(node, property).map(Input.value) ?? .none
    }
}
