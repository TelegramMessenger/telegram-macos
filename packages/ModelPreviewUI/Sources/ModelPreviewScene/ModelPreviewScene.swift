import Foundation
import Loom3D
import LoomCore
import LoomModelPayload
import LoomUI
import PlatformServices

public final class ModelPreviewAssets: LoomModelAssetSource {
    public let modelAssetScope = "model.preview"
    public private(set) var scene: ModelPreviewScene?
    private var shown: (name: String, wireLevel: Int?, payload: Data?)?

    public init() {}

    deinit { shown.map { ModelLibrary.unregister(name: $0.name) } }

    public func modelPayloadData(named name: String) -> Data? { shown.flatMap { $0.name == name ? $0.payload : nil } }

    public func show(_ next: ModelPreviewScene?, isWireframe: Bool, orbit: PlatformModelCameraState?, pixelsHigh: CGFloat) -> Value {
        let level = isWireframe ? next.flatMap { scene in orbit.map { scene.wireLevel($0, pixelsHigh: pixelsHigh) } } : nil
        if shown == nil || next !== scene || level != shown?.wireLevel {
            shown.map { ModelLibrary.unregister(name: $0.name) }
            (scene, shown) = (next, next.map { (UUID().uuidString, level, $0.payload(wireLevel: level)) })
        }
        guard let next, let shown else { return .null }
        return ["name": .string(shown.name), "clear": .bool(next.isClear), "physical": .bool(next.isPhysical)]
    }
}

public final class ModelPreviewScene {
    private let unit: Float
    private let solid: Data
    fileprivate let isPhysical: Bool, isClear: Bool

    public init(_ data: PlatformModelSceneData) {
        let limits = ModelPreviewLimits.standard
        var reach: Float = 0
        for mesh in data.meshes {
            for (offset, value) in mesh.positions.enumerated() { reach = max(reach, abs(value - data.center[offset % 3])) }
        }
        let unit = reach.isNormal && (1 / reach).isFinite ? 1 / reach : 1
        self.unit = unit
        let clear = data.textures.map { texture in stride(from: 3, to: texture.pixels.count, by: 4).contains { texture.pixels[texture.pixels.startIndex + $0] < 250 } }
        var materials = data.materials.map { material in
            let hasTexture = data.textures.indices.contains(Int(material.texture)), isPhysical = material.lighting == .physicallyBased
            let isClear = material.color.w < 1 || hasTexture && clear[Int(material.texture)]
            return ModelPreviewPayload.Material(color: hasTexture ? SIMD4(1, 1, 1, material.color.w) : material.color, metalness: isPhysical ? material.metalness : 0,
                                                roughness: isPhysical ? material.roughness : 1, texture: material.texture, lighting: .init(rawValue: material.lighting.rawValue) ?? .blinn,
                                                isDoubleSided: material.isDoubleSided, coverage: isClear ? .blend : .opaque)
        }
        let isClear = materials.contains { $0.coverage == .blend }
        (self.isClear, isPhysical) = (isClear, materials.contains { $0.lighting == .physicallyBased })
        if isClear { for index in materials.indices where materials[index].lighting == .physicallyBased { materials[index].lighting = .lambert } }
        let plain = materials.count < limits.maxMaterials ? Int32(materials.count) : -1
        if plain >= 0 { materials.append(.init(color: .one, metalness: 0, roughness: 1, texture: -1, lighting: .blinn, isDoubleSided: false)) }
        solid = ModelPreviewPayload(meshes: data.meshes.map { mesh in
            .init(positions: mesh.positions.enumerated().map { ($0.element - data.center[$0.offset % 3]) * unit }, normals: mesh.normals,
                  texcoords: isClear ? mesh.texcoords.enumerated().map { $0.offset % 2 == 0 ? $0.element : 1 - $0.element } : mesh.texcoords,
                  indices: mesh.indices, material: mesh.material < 0 ? plain : mesh.material)
        }, materials: materials, textures: data.textures.map { .init(width: $0.width, height: $0.height, pixels: $0.pixels) }).encoded()
    }

    fileprivate func wireLevel(_ orbit: PlatformModelCameraState, pixelsHigh: CGFloat) -> Int {
        let halfPixel = Double(orbit.distance * unit) * tan(Double(orbit.fieldOfView) * .pi / 360) / Double(max(1, pixelsHigh))
        return halfPixel.isNormal ? min(0, max(-20, halfPixel.exponent + 2)) : -10
    }

    fileprivate func payload(wireLevel: Int?) -> Data? {
        guard let wireLevel else { return solid }
        return (try? ModelPreviewPayload.decode(solid, limits: .standard))?.wireframe(halfWidth: Float(sign: .plus, exponent: wireLevel, significand: 1)).encoded()
    }

    public func camera(_ orbit: PlatformModelCameraState) -> Value {
        func list(_ v: SIMD3<Float>) -> Value { .list([v.x, v.y, v.z].map { .double(Double($0)) }) }
        return ["eye": list(orbit.position * unit), "target": list(orbit.target * unit), "right": list(orbit.right), "up": list(orbit.up),
                "back": list(orbit.direction), "fov": .double(Double(orbit.fieldOfView))]
    }

    public func picture(_ document: Document, isWireframe: Bool = false, orbit: PlatformModelCameraState, lighting: PlatformModelLighting = .studio, isDark: Bool, angle: Value = 0,
                        size: CGSize, scale: CGFloat) -> PlatformModelSnapshot? {
        guard let (width, height, pixels) = pixels(document, isWireframe: isWireframe, orbit: orbit, lighting: lighting, isDark: isDark, angle: angle, size: size, scale: scale) else { return nil }
        var swapped = pixels
        for at in stride(from: 0, to: swapped.count - 3, by: 4) { swapped.swapAt(at, at + 2) }
        return LoomBitmap.image(swapped, width: width, height: height, bytesPerRow: width * 4, space: LoomRasterSpace.sRGB).map {
            PlatformModelSnapshot(image: $0, size: size, pixelsWide: width, pixelsHigh: height, bytesPerRow: width * 4)
        }
    }

    func pixels(_ document: Document, isWireframe: Bool, orbit: PlatformModelCameraState, lighting: PlatformModelLighting, isDark: Bool, angle: Value,
                size: CGSize, scale: CGFloat) -> (width: Int, height: Int, pixels: [UInt8])? {
        let width = (size.width * scale).rounded(), height = (size.height * scale).rounded()
        guard width >= 1, height >= 1, width * height <= 67_108_864 else { return nil }
        let assets = ModelPreviewAssets(), model = assets.show(self, isWireframe: isWireframe, orbit: orbit, pixelsHigh: height)
        let runtime = LoomRuntime(document: document, initialState: [
            "width": .double(Double(size.width)), "height": .double(Double(size.height)), "model": model, "camera": camera(orbit),
            "look": .string("\(lighting)"), "dark": .bool(isDark), "angle": angle,
        ], trust: .app)
        guard let scene = runtime.root else { return nil }
        LayoutEngine(measurer: TextSystem(theme: .light)).place(scene, CGRect(origin: .zero, size: size))
        let driver = SceneDriver3D(trust: .app, models: assets)
        driver.sync(scene)
        return driver.draw(width: Int(width), height: Int(height)) ? (Int(width), Int(height), driver.pixels) : nil
    }
}
