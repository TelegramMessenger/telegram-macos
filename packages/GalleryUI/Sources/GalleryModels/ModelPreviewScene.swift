import Foundation
import InputDataUI
import Loom3D
import LoomCore
import LoomUI
import PlatformServices
import TelegramRust

final class LoomModelPreview: PlatformModelPreview {
    func makeModel(_ payload: Data) -> AnyObject? { ModelPreviewScene(payload) }

    func renderSnapshot(model: AnyObject, radius: Float, size: CGSize, scale: CGFloat, isDark: Bool) -> PlatformModelSnapshot? {
        (model as? ModelPreviewScene)?.picture(radius: radius, ["dark": .bool(isDark)], size: size, scale: scale)
    }
}

public final class ModelPreviewScene {
    private static let document = try? LoomScreenSource.bundled(id: "model.scene", bundle: .module).bundledDocument()
    private static let open = NSMapTable<NSString, ModelPreviewScene>.strongToWeakObjects()
    private let name = UUID().uuidString, unit: Float, solid: Data, isPhysical: Bool, isClear: Bool

    public init?(_ payload: Data) {
        let input = [UInt8](payload)
        guard let answer = telegram_model_shown(0, input, input.count).bytes, answer.count > 6 else { return nil }
        solid = Data(answer.dropLast(6))
        unit = Float(bitPattern: answer.suffix(6).prefix(4).reversed().reduce(0) { $0 << 8 | UInt32($1) })
        (isPhysical, isClear) = (answer[answer.count - 2] != 0, answer[answer.count - 1] != 0)
    }

    public static func payload(named name: String) -> Data? {
        let parts = name.split(separator: "/")
        return parts.first.flatMap { open.object(forKey: String($0) as NSString) }?.payload(wireLevel: parts.count > 1 ? Int(parts[1]) : nil)
    }

    func payload(wireLevel: Int?) -> Data? {
        guard let wireLevel else { return solid }
        let input = [UInt8](solid), halfWidth = Float(sign: .plus, exponent: wireLevel, significand: 1)
        return telegram_model_wireframe(UInt64(halfWidth.bitPattern), input, input.count).bytes.map { Data($0) }
    }

    func opened(radius: Float) -> Value {
        Self.open.setObject(self, forKey: name as NSString)
        return value(radius: radius)
    }

    private func value(radius: Float) -> Value {
        ["name": .string(name), "clear": .bool(isClear), "physical": .bool(isPhysical), "span": .double(Double(radius * unit))]
    }

    func picture(radius: Float, _ state: [String: Value], size: CGSize, scale: CGFloat) -> PlatformModelSnapshot? {
        guard let (width, height, pixels) = pixels(radius: radius, state, size: size, scale: scale) else { return nil }
        var swapped = pixels
        for at in stride(from: 0, to: swapped.count - 3, by: 4) { swapped.swapAt(at, at + 2) }
        return LoomBitmap.image(swapped, width: width, height: height, bytesPerRow: width * 4, space: LoomRasterSpace.sRGB).map {
            PlatformModelSnapshot(image: $0, size: size, pixelsWide: width, pixelsHigh: height, bytesPerRow: width * 4)
        }
    }

    func pixels(radius: Float, _ state: [String: Value], size: CGSize, scale: CGFloat, wireLevel: Int? = nil) -> (width: Int, height: Int, pixels: [UInt8])? {
        let width = (size.width * scale).rounded(), height = (size.height * scale).rounded()
        guard width >= 1, height >= 1, width * height <= 67_108_864, let document = Self.document else { return nil }
        let shown: [String: Value] = ["model": value(radius: radius), "box": ["width": .double(Double(size.width)), "height": .double(Double(size.height))]]
        guard let page = LoomHeadlessPage.open(document: document, initialState: state.merging(shown) { $1 }, trust: .app),
              let pixels = Loom3D.modelPixels(in: page, viewport: size, width: Int(width), height: Int(height), payload: payload(wireLevel: wireLevel) ?? Data()) else { return nil }
        return (Int(width), Int(height), pixels)
    }
}
