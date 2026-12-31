import Foundation
import Loom3D
import LoomCore
import LoomUI
import PlatformServices
import TelegramRust

public final class ModelPreviewAssets: LoomModelAssetSource {
    public let modelAssetScope = "model.preview"
    public private(set) var scene: ModelPreviewScene?
    fileprivate var shown: (name: String, wireLevel: Int?, payload: Data?)?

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

    public init?(_ payload: Data) {
        let input = [UInt8](payload)
        guard let answer = telegram_model_shown(0, input, input.count).bytes, answer.count > 6 else { return nil }
        solid = Data(answer.dropLast(6))
        unit = Float(bitPattern: answer.suffix(6).prefix(4).reversed().reduce(0) { $0 << 8 | UInt32($1) })
        (isPhysical, isClear) = (answer[answer.count - 2] != 0, answer[answer.count - 1] != 0)
    }

    fileprivate func wireLevel(_ orbit: PlatformModelCameraState, pixelsHigh: CGFloat) -> Int {
        let halfPixel = Double(orbit.distance * unit) * tan(Double(orbit.fieldOfView) * .pi / 360) / Double(max(1, pixelsHigh))
        return halfPixel.isNormal ? min(0, max(-20, halfPixel.exponent + 2)) : -10
    }

    fileprivate func payload(wireLevel: Int?) -> Data? {
        guard let wireLevel else { return solid }
        let input = [UInt8](solid), halfWidth = Float(sign: .plus, exponent: wireLevel, significand: 1)
        return telegram_model_wireframe(UInt64(halfWidth.bitPattern), input, input.count).bytes.map { Data($0) }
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
        guard let page = LoomHeadlessPage.open(document: document, initialState: [
            "width": .double(Double(size.width)), "height": .double(Double(size.height)), "model": model, "camera": camera(orbit),
            "look": .string("\(lighting)"), "dark": .bool(isDark), "angle": angle,
        ], trust: .app), let pixels = Loom3D.modelPixels(in: page, viewport: size, width: Int(width), height: Int(height), payload: assets.shown?.payload ?? Data()) else { return nil }
        return (Int(width), Int(height), pixels)
    }
}
